import Foundation
import RDPKit
import Security

public struct KeychainStore: Sendable {
    private let credentialService = "com.nhfruchter.viewport.credentials"
    private let licenseService = "com.nhfruchter.viewport.client-licenses"

    public init() {}

    // MARK: - Passwords

    public func password(for identity: RDPConnectionIdentity) throws -> String? {
        guard let account = identity.credentialAccountName else {
            return nil
        }
        guard let data = try readData(service: credentialService, account: account) else {
            return nil
        }
        guard let password = String(data: data, encoding: .utf8) else {
            throw KeychainStoreError.invalidData
        }
        return password
    }

    public func savePassword(_ password: String, for identity: RDPConnectionIdentity) throws {
        guard let account = identity.credentialAccountName else {
            return
        }
        try writeData(Data(password.utf8), service: credentialService, account: account)
    }

    @discardableResult
    public func deletePassword(for identity: RDPConnectionIdentity) throws -> Bool {
        guard let account = identity.credentialAccountName else {
            return false
        }
        return try deleteItem(service: credentialService, account: account)
    }

    // MARK: - Client Licenses

    public func clientLicense(for identity: RDPConnectionIdentity) throws -> RDPStoredClientLicense? {
        let account = licenseAccount(for: identity)
        guard let data = try readData(service: licenseService, account: account) else {
            return nil
        }
        do {
            return try JSONDecoder().decode(RDPStoredClientLicense.self, from: data)
        } catch {
            throw KeychainStoreError.invalidData
        }
    }

    public func saveClientLicense(_ license: RDPStoredClientLicense, for identity: RDPConnectionIdentity) throws {
        let data = try JSONEncoder().encode(license)
        try writeData(data, service: licenseService, account: licenseAccount(for: identity))
    }

    // MARK: - Keychain Helpers

    private func licenseAccount(for identity: RDPConnectionIdentity) -> String {
        [
            "v1",
            identity.host.lowercased(),
            String(identity.port),
            identity.domain ?? "",
            identity.username
        ].joined(separator: "\u{1f}")
    }

    private func baseQuery(service: String, account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
    }

    private func readData(service: String, account: String) throws -> Data? {
        var query = baseQuery(service: service, account: account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound {
            return nil
        }
        guard status == errSecSuccess else {
            throw KeychainStoreError.unexpectedStatus(status)
        }
        guard let data = result as? Data else {
            throw KeychainStoreError.invalidData
        }
        return data
    }

    private func writeData(_ data: Data, service: String, account: String) throws {
        let query = baseQuery(service: service, account: account)
        let attributes: [String: Any] = [kSecValueData as String: data]
        let updateStatus = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if updateStatus == errSecSuccess {
            return
        }
        guard updateStatus == errSecItemNotFound else {
            throw KeychainStoreError.unexpectedStatus(updateStatus)
        }
        var addQuery = query
        addQuery[kSecValueData as String] = data
        let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
        guard addStatus == errSecSuccess else {
            throw KeychainStoreError.unexpectedStatus(addStatus)
        }
    }

    @discardableResult
    private func deleteItem(service: String, account: String) throws -> Bool {
        let status = SecItemDelete(baseQuery(service: service, account: account) as CFDictionary)
        if status == errSecSuccess {
            return true
        }
        if status == errSecItemNotFound {
            return false
        }
        throw KeychainStoreError.unexpectedStatus(status)
    }
}

public enum KeychainStoreError: Error, CustomStringConvertible, Sendable {
    case invalidData
    case unexpectedStatus(OSStatus)

    public var description: String {
        switch self {
        case .invalidData:
            String(localized: "Stored Keychain data is not valid.")
        case let .unexpectedStatus(status):
            String(localized: "Keychain returned status \(status).")
        }
    }
}
