import Foundation
import Security

enum AuthKind: String, Codable, CaseIterable, Identifiable {
    case password
    case key
    var id: String { rawValue }
    var label: String { self == .password ? "Password" : "Private key" }
}

struct SavedHost: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String = ""
    var hostname: String = ""
    var port: Int = 22
    var username: String = "root"
    var auth: AuthKind = .password

    var displayName: String { name.isEmpty ? hostname : name }
    var subtitle: String { "\(username)@\(hostname):\(port)" }
}

/// Secrets for a host, kept in the iOS Keychain (never in UserDefaults).
struct HostSecret: Codable {
    var password: String = ""
    var privateKey: String = ""
    var passphrase: String = ""
}

final class HostStore: ObservableObject {
    @Published var hosts: [SavedHost] = [] {
        didSet { save() }
    }

    private let defaultsKey = "sshterm.hosts"

    init() {
        if let data = UserDefaults.standard.data(forKey: defaultsKey),
           let decoded = try? JSONDecoder().decode([SavedHost].self, from: data) {
            hosts = decoded
        }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(hosts) {
            UserDefaults.standard.set(data, forKey: defaultsKey)
        }
    }

    func upsert(_ host: SavedHost, secret: HostSecret) {
        if let index = hosts.firstIndex(where: { $0.id == host.id }) {
            hosts[index] = host
        } else {
            hosts.append(host)
        }
        Keychain.save(secret, for: host.id)
    }

    func delete(at offsets: IndexSet) {
        for index in offsets {
            let host = hosts[index]
            Keychain.delete(for: host.id)
            KnownHosts.forget(host)
        }
        hosts.remove(atOffsets: offsets)
    }
}

enum Keychain {
    private static let service = "com.sshterm.secrets"

    static func save(_ secret: HostSecret, for id: UUID) {
        guard let data = try? JSONEncoder().encode(secret) else { return }
        delete(for: id)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: id.uuidString,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            kSecValueData as String: data,
        ]
        SecItemAdd(query as CFDictionary, nil)
    }

    static func load(for id: UUID) -> HostSecret {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: id.uuidString,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data,
              let secret = try? JSONDecoder().decode(HostSecret.self, from: data)
        else { return HostSecret() }
        return secret
    }

    static func delete(for id: UUID) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: id.uuidString,
        ]
        SecItemDelete(query as CFDictionary)
    }
}

/// Trust-on-first-use storage of server host keys, like ~/.ssh/known_hosts.
enum KnownHosts {
    private static let defaultsKey = "sshterm.knownhosts"

    private static func key(_ hostname: String, _ port: Int) -> String { "[\(hostname.lowercased())]:\(port)" }

    static func get(_ hostname: String, _ port: Int) -> String? {
        let all = UserDefaults.standard.dictionary(forKey: defaultsKey) as? [String: String] ?? [:]
        return all[key(hostname, port)]
    }

    static func set(_ hostname: String, _ port: Int, _ value: String) {
        var all = UserDefaults.standard.dictionary(forKey: defaultsKey) as? [String: String] ?? [:]
        all[key(hostname, port)] = value
        UserDefaults.standard.set(all, forKey: defaultsKey)
    }

    static func forget(_ host: SavedHost) {
        var all = UserDefaults.standard.dictionary(forKey: defaultsKey) as? [String: String] ?? [:]
        all.removeValue(forKey: key(host.hostname, host.port))
        UserDefaults.standard.set(all, forKey: defaultsKey)
    }
}
