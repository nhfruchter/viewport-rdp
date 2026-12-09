import Foundation
import RDPKit

public struct ConnectionProfile: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var host: String
    public var port: UInt16
    public var username: String
    public var domain: String
    public var acceptUntrustedCertificates: Bool
    public var clipboardEnabled: Bool
    public var audioEnabled: Bool
    public var useMacKeyboardLayout: Bool
    public var rememberPassword: Bool
    public var lastConnectedAt: Date?
    public var updatedAt: Date

    public init(
        id: UUID = UUID(),
        name: String = "",
        host: String = "",
        port: UInt16 = 3389,
        username: String = "",
        domain: String = "",
        acceptUntrustedCertificates: Bool = false,
        clipboardEnabled: Bool = true,
        audioEnabled: Bool = true,
        useMacKeyboardLayout: Bool = false,
        rememberPassword: Bool = false,
        lastConnectedAt: Date? = nil,
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.host = host
        self.port = port
        self.username = username
        self.domain = domain
        self.acceptUntrustedCertificates = acceptUntrustedCertificates
        self.clipboardEnabled = clipboardEnabled
        self.audioEnabled = audioEnabled
        self.useMacKeyboardLayout = useMacKeyboardLayout
        self.rememberPassword = rememberPassword
        self.lastConnectedAt = lastConnectedAt
        self.updatedAt = updatedAt
    }

    public var identity: RDPConnectionIdentity {
        RDPConnectionIdentity(
            host: host,
            port: port,
            username: username,
            domain: domain
        )
    }

    public var displayTitle: String {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedName.isEmpty {
            return trimmedName
        }
        let trimmedHost = host.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedHost.isEmpty {
            return port == 3389 ? trimmedHost : "\(trimmedHost):\(port)"
        }
        return String(localized: "New Connection")
    }

    public var subtitle: String {
        let trimmedHost = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedHost.isEmpty else {
            return String(localized: "Enter a server address to connect")
        }
        let endpoint = port == 3389 ? trimmedHost : "\(trimmedHost):\(port)"
        if let qualified = identity.qualifiedUsername {
            return "\(qualified)@\(endpoint)"
        }
        return endpoint
    }

    public var sortDate: Date {
        lastConnectedAt ?? updatedAt
    }
}

public enum HostPortParser {
    /// Parses `hostInput` (supporting `host`, `host:port`, and `[::1]:port`) and `portInput`
    /// into a validated `RDPConnectionTarget`.
    public static func parse(hostInput: String, portInput: String) throws -> RDPConnectionTarget {
        let trimmedHost = hostInput.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedPort = portInput.trimmingCharacters(in: .whitespacesAndNewlines)

        // Bracketed IPv6 literal with optional :port, e.g. [::1]:3390 or [::1]
        if trimmedHost.hasPrefix("[") {
            if let closeBracket = trimmedHost.firstIndex(of: "]") {
                let innerHost = String(trimmedHost[trimmedHost.index(after: trimmedHost.startIndex) ..< closeBracket])
                let afterBracket = trimmedHost[trimmedHost.index(after: closeBracket)...]
                if afterBracket.isEmpty {
                    return try RDPConnectionTarget(
                        host: innerHost,
                        portText: trimmedPort.isEmpty ? "3389" : trimmedPort
                    )
                }
                if afterBracket.hasPrefix(":") {
                    let inlinePort = String(afterBracket.dropFirst())
                    return try RDPConnectionTarget(host: innerHost, portText: inlinePort)
                }
            }
        }

        // Single colon indicates host:port (multiple colons without brackets is a bare IPv6 address)
        let firstColon = trimmedHost.firstIndex(of: ":")
        let lastColon = trimmedHost.lastIndex(of: ":")
        if let firstColon, firstColon == lastColon {
            let hostPart = String(trimmedHost[..<firstColon])
            let portPart = String(trimmedHost[trimmedHost.index(after: firstColon)...])
            return try RDPConnectionTarget(host: hostPart, portText: portPart)
        }

        return try RDPConnectionTarget(
            host: trimmedHost,
            portText: trimmedPort.isEmpty ? "3389" : trimmedPort
        )
    }
}

public struct ConnectionDraft: Equatable, Sendable {
    public var profileID: UUID?
    public var name: String
    public var host: String
    public var port: UInt16
    public var username: String
    public var domain: String
    public var password: String
    public var acceptUntrustedCertificates: Bool
    public var clipboardEnabled: Bool
    public var audioEnabled: Bool
    public var useMacKeyboardLayout: Bool
    public var rememberPassword: Bool

    public init(
        profileID: UUID? = nil,
        name: String = "",
        host: String,
        port: UInt16 = 3389,
        username: String = "",
        domain: String = "",
        password: String = "",
        acceptUntrustedCertificates: Bool = false,
        clipboardEnabled: Bool = true,
        audioEnabled: Bool = true,
        useMacKeyboardLayout: Bool = false,
        rememberPassword: Bool = false
    ) {
        self.profileID = profileID
        self.name = name
        self.host = host
        self.port = port
        self.username = username
        self.domain = domain
        self.password = password
        self.acceptUntrustedCertificates = acceptUntrustedCertificates
        self.clipboardEnabled = clipboardEnabled
        self.audioEnabled = audioEnabled
        self.useMacKeyboardLayout = useMacKeyboardLayout
        self.rememberPassword = rememberPassword
    }

    public init(profile: ConnectionProfile, password: String) {
        self.init(
            profileID: profile.id,
            name: profile.name,
            host: profile.host,
            port: profile.port,
            username: profile.username,
            domain: profile.domain,
            password: password,
            acceptUntrustedCertificates: profile.acceptUntrustedCertificates,
            clipboardEnabled: profile.clipboardEnabled,
            audioEnabled: profile.audioEnabled,
            useMacKeyboardLayout: profile.useMacKeyboardLayout,
            rememberPassword: profile.rememberPassword
        )
    }

    public var identity: RDPConnectionIdentity {
        RDPConnectionIdentity(host: host, port: port, username: username, domain: domain)
    }

    public var displayTitle: String {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedName.isEmpty {
            return trimmedName
        }
        return identity.displayName
    }
}

public struct ConnectionProfileStore: @unchecked Sendable {
    private let defaults: UserDefaults
    private let storageKey = "simple-rdp.profiles.v1"

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public func load() -> [ConnectionProfile] {
        guard let data = defaults.data(forKey: storageKey) else {
            return []
        }
        guard let decoded = try? JSONDecoder().decode([ConnectionProfile].self, from: data) else {
            return []
        }
        return sorted(decoded)
    }

    @discardableResult
    public func save(_ profile: ConnectionProfile) -> [ConnectionProfile] {
        var profiles = load()
        if let index = profiles.firstIndex(where: { $0.id == profile.id }) {
            profiles[index] = profile
        } else {
            profiles.append(profile)
        }
        let next = sorted(profiles)
        persist(next)
        return next
    }

    @discardableResult
    public func delete(id: UUID) -> [ConnectionProfile] {
        let next = load().filter { $0.id != id }
        persist(next)
        return next
    }

    private func persist(_ profiles: [ConnectionProfile]) {
        guard let data = try? JSONEncoder().encode(profiles) else {
            return
        }
        defaults.set(data, forKey: storageKey)
    }

    private func sorted(_ profiles: [ConnectionProfile]) -> [ConnectionProfile] {
        profiles.sorted { lhs, rhs in
            if lhs.sortDate == rhs.sortDate {
                return lhs.displayTitle.localizedCaseInsensitiveCompare(rhs.displayTitle) == .orderedAscending
            }
            return lhs.sortDate > rhs.sortDate
        }
    }
}
