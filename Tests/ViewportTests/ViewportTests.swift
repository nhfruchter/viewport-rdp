import Foundation
import RDPKit
@testable import Viewport
import XCTest

final class ViewportTests: XCTestCase {
    private func makeIsolatedDefaults() throws -> (UserDefaults, String) {
        let suiteName = "com.nhfruchter.viewport.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        return (defaults, suiteName)
    }

    func testHostPortParser() throws {
        let plain = try HostPortParser.parse(hostInput: "desktop.local", portInput: "")
        XCTAssertEqual(plain.host, "desktop.local")
        XCTAssertEqual(plain.port, 3389)

        let separatePort = try HostPortParser.parse(hostInput: "192.168.1.50", portInput: "3391")
        XCTAssertEqual(separatePort.host, "192.168.1.50")
        XCTAssertEqual(separatePort.port, 3391)

        let inlinePort = try HostPortParser.parse(hostInput: "server.local:3390", portInput: "3389")
        XCTAssertEqual(inlinePort.host, "server.local")
        XCTAssertEqual(inlinePort.port, 3390)

        let ipv6WithPort = try HostPortParser.parse(hostInput: "[::1]:3395", portInput: "3389")
        XCTAssertEqual(ipv6WithPort.host, "::1")
        XCTAssertEqual(ipv6WithPort.port, 3395)

        let bareIPv6 = try HostPortParser.parse(hostInput: "fe80::1", portInput: "3392")
        XCTAssertEqual(bareIPv6.host, "fe80::1")
        XCTAssertEqual(bareIPv6.port, 3392)

        XCTAssertThrowsError(try HostPortParser.parse(hostInput: "   ", portInput: "3389"))
        XCTAssertThrowsError(try HostPortParser.parse(hostInput: "host:99999", portInput: "3389"))
    }

    func testConnectionProfileStoreLifecycle() throws {
        let (defaults, suiteName) = try makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = ConnectionProfileStore(defaults: defaults)
        XCTAssertEqual(store.load(), [])

        let older = ConnectionProfile(
            name: "Work",
            host: "work.example.com",
            username: "alice",
            acceptUntrustedCertificates: false,
            updatedAt: Date(timeIntervalSince1970: 100)
        )
        let newer = ConnectionProfile(
            name: "Lab",
            host: "lab.local",
            port: 3390,
            username: "bob",
            acceptUntrustedCertificates: true,
            lastConnectedAt: Date(timeIntervalSince1970: 200),
            updatedAt: Date(timeIntervalSince1970: 150)
        )

        store.save(older)
        let saved = store.save(newer)
        XCTAssertEqual(saved.map(\.id), [newer.id, older.id])
        XCTAssertTrue(saved[0].acceptUntrustedCertificates)

        var updatedOlder = older
        updatedOlder.host = "work2.example.com"
        updatedOlder.lastConnectedAt = Date(timeIntervalSince1970: 300)
        let reordered = store.save(updatedOlder)
        XCTAssertEqual(reordered.map(\.id), [older.id, newer.id])
        XCTAssertEqual(reordered[0].host, "work2.example.com")

        let afterDelete = store.delete(id: newer.id)
        XCTAssertEqual(afterDelete.map(\.id), [older.id])
    }

    func testCertificateTrustStoreUntrustedAndChangedBehavior() throws {
        let (defaults, suiteName) = try makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = CertificateTrustStore(defaults: defaults)
        let warning = RDPConnectionWarning(code: "untrusted", message: "Untrusted")
        let certA = RDPServerCertificateInfo(
            trusted: false,
            sha256: "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
            warnings: [warning],
            host: "win.local"
        )
        let certB = RDPServerCertificateInfo(
            trusted: false,
            sha256: "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb",
            warnings: [warning],
            host: "win.local"
        )

        // Untrusted certificate is refused unless acceptsUntrusted is true.
        XCTAssertEqual(store.refusal(of: certA, port: 3389, acceptsUntrusted: false), .untrusted)
        XCTAssertNil(store.refusal(of: certA, port: 3389, acceptsUntrusted: true))

        // Pinning certA allows subsequent connections even with acceptsUntrusted == false.
        let keyA = try XCTUnwrap(RDPServerCertificateTrustKey(host: "win.local", port: 3389, sha256: certA.sha256))
        store.trust(keyA)
        XCTAssertTrue(store.isTrusted(host: "win.local", port: 3389, sha256: certA.sha256))
        XCTAssertNil(store.refusal(of: certA, port: 3389, acceptsUntrusted: false))

        // A changed certificate for a pinned host is flagged even if acceptsUntrusted is true.
        XCTAssertEqual(store.refusal(of: certB, port: 3389, acceptsUntrusted: true), .changed)

        // Removing trust reverts certA to untrusted.
        store.removeTrust(keyA)
        XCTAssertFalse(store.isTrusted(host: "win.local", port: 3389, sha256: certA.sha256))
        XCTAssertEqual(store.refusal(of: certA, port: 3389, acceptsUntrusted: false), .untrusted)

        // Session-approved keys allow retries (e.g. after entering credentials) without
        // persisting trust to UserDefaults, while still refusing a different certificate.
        let sessionApproved: Set<RDPServerCertificateTrustKey> = [keyA]
        XCTAssertNil(store.refusal(of: certA, port: 3389, acceptsUntrusted: false, sessionApprovedKeys: sessionApproved))
        XCTAssertEqual(store.refusal(of: certB, port: 3389, acceptsUntrusted: false, sessionApprovedKeys: sessionApproved), .untrusted)
        XCTAssertFalse(store.isTrusted(host: "win.local", port: 3389, sha256: certA.sha256))

        // Session-approved keys also bypass .changed for that specific key across retries.
        store.trust(keyA)
        let keyB = try XCTUnwrap(RDPServerCertificateTrustKey(host: "win.local", port: 3389, sha256: certB.sha256))
        XCTAssertEqual(store.refusal(of: certB, port: 3389, acceptsUntrusted: true, sessionApprovedKeys: [keyA]), .changed)
        XCTAssertNil(store.refusal(of: certB, port: 3389, acceptsUntrusted: false, sessionApprovedKeys: [keyB]))

        XCTAssertEqual(
            CertificateTrustStore.formatFingerprint("aabbccdd"),
            "AA:BB:CC:DD"
        )
    }

    func testSessionEndSummaryMapping() {
        let logonFailureReport = RDPConnectionReport(
            status: "failure",
            stage: "credssp",
            target: "host:3389",
            targetHost: "host",
            targetPort: 3389,
            passwordConfigured: true,
            requestedProtocols: ["HYBRID"],
            requestHex: "",
            warnings: [],
            failure: .credSSP(status: .wrongPassword)
        )
        let authSummary = SessionEndSummary(report: logonFailureReport, showedDesktop: false)
        XCTAssertEqual(authSummary.kind, .failed)
        XCTAssertTrue(authSummary.offersCredentialsRetry)

        let unreachableReport = RDPConnectionReport(
            status: "failure",
            stage: "connect",
            target: "host:3389",
            targetHost: "host",
            targetPort: 3389,
            passwordConfigured: false,
            requestedProtocols: ["HYBRID"],
            requestHex: "",
            warnings: [],
            failure: .connect(error: RDPSocketError(errno: EHOSTUNREACH))
        )
        let networkSummary = SessionEndSummary(report: unreachableReport, showedDesktop: false)
        XCTAssertEqual(networkSummary.kind, .failed)
        XCTAssertFalse(networkSummary.offersCredentialsRetry)

        let cleanEndReport = RDPConnectionReport(
            status: "success",
            stage: "rdp-session-ended",
            target: "host:3389",
            targetHost: "host",
            targetPort: 3389,
            passwordConfigured: true,
            requestedProtocols: ["HYBRID"],
            requestHex: "",
            warnings: []
        )
        let cleanSummary = SessionEndSummary(report: cleanEndReport, showedDesktop: true)
        XCTAssertEqual(cleanSummary.kind, .ended)
        XCTAssertFalse(cleanSummary.offersCredentialsRetry)

        let credentialsRequiredReport = RDPConnectionReport(
            status: "failure",
            stage: "negotiation",
            target: "host:3389",
            targetHost: "host",
            targetPort: 3389,
            passwordConfigured: false,
            requestedProtocols: ["HYBRID"],
            requestHex: "",
            warnings: [],
            failure: .credentialsRequired
        )
        let signInSummary = SessionEndSummary(report: credentialsRequiredReport, showedDesktop: false)
        XCTAssertEqual(signInSummary.kind, .credentialsRequired)
        XCTAssertTrue(signInSummary.offersCredentialsRetry)
    }
}
