import Foundation
import RDPKit

/// Stores user-trusted server certificates in `UserDefaults`, backed by RDPKit's
/// `RDPTrustedServerCertificates` trust-on-first-use and key-change evaluation.
public struct CertificateTrustStore: @unchecked Sendable {
    private let defaults: UserDefaults
    private let storageKey = "simple-rdp.trusted-certificates.v1"

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public func isTrusted(host: String, port: UInt16, sha256: String?) -> Bool {
        trusted().isTrusted(host: host, port: port, sha256: sha256)
    }

    public func refusal(
        of certificate: RDPServerCertificateInfo,
        port: UInt16,
        acceptsUntrusted: Bool,
        sessionApprovedKeys: Set<RDPServerCertificateTrustKey> = []
    ) -> RDPServerCertificateRefusal? {
        if let key = RDPServerCertificateTrustKey(host: certificate.host, port: port, sha256: certificate.sha256),
           sessionApprovedKeys.contains(key) {
            return nil
        }
        return trusted().refusal(of: certificate, port: port, acceptsUntrusted: acceptsUntrusted)
    }

    public func trust(_ key: RDPServerCertificateTrustKey) {
        var certificates = trusted()
        certificates.trust(key)
        save(certificates)
    }

    public func removeTrust(_ key: RDPServerCertificateTrustKey) {
        var certificates = trusted()
        certificates.removeTrust(key)
        save(certificates)
    }

    public static func formatFingerprint(_ sha256: String) -> String {
        let trimmed = sha256.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.contains(":") {
            return trimmed.uppercased()
        }
        let upper = trimmed.uppercased()
        var groups: [String] = []
        var index = upper.startIndex
        while index < upper.endIndex {
            let nextIndex = upper.index(index, offsetBy: 2, limitedBy: upper.endIndex) ?? upper.endIndex
            groups.append(String(upper[index ..< nextIndex]))
            index = nextIndex
        }
        return groups.joined(separator: ":")
    }

    private func trusted() -> RDPTrustedServerCertificates {
        RDPTrustedServerCertificates(storageIdentifiers: defaults.stringArray(forKey: storageKey) ?? [])
    }

    private func save(_ certificates: RDPTrustedServerCertificates) {
        defaults.set(certificates.storageIdentifiers.sorted(), forKey: storageKey)
    }
}
