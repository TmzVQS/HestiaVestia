import Foundation
#if os(iOS)
import Security
#endif

/// Range la session. iPhone et iPad : trousseau, ou fichier protégé de l'app si le trousseau refuse (app mal signée).
/// Mac : fichier privé du bac à sable, car sans compte développeur Apple le trousseau redemanderait le mot de passe à chaque mise à jour.
enum Vault {
    static var folder: URL {
        // Ancien nom de l'app, gardé pour retrouver la connexion et les réglages.
        let u = URL.applicationSupportDirectory.appending(path: "Logis", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }
    private static func file(_ key: String) -> URL { folder.appending(path: "\(key).secret") }

    static func save<T: Encodable>(_ value: T?, _ key: String) {
        let data = value.flatMap { try? JSONEncoder().encode($0) }
        try? FileManager.default.removeItem(at: file(key))
        #if os(iOS)
        SecItemDelete(query(key) as CFDictionary)
        if let data {
            var add = query(key)
            add[kSecValueData as String] = data
            // Lisible après le premier déverrouillage : les arrivées et départs se font écran éteint.
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            if SecItemAdd(add as CFDictionary, nil) == errSecSuccess { return }
        }
        #endif
        guard let data else { return }
        #if os(iOS)
        try? data.write(to: file(key), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        #else
        try? data.write(to: file(key), options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file(key).path)
        #endif
        var u = file(key), v = URLResourceValues()
        v.isExcludedFromBackup = true
        try? u.setResourceValues(v)
    }

    static func load<T: Decodable>(_ type: T.Type, _ key: String) -> T? {
        var data = try? Data(contentsOf: file(key))
        #if os(iOS)
        var q = query(key), out: CFTypeRef?
        q[kSecReturnData as String] = true
        if SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data { data = d }
        #endif
        return data.flatMap { try? JSONDecoder().decode(type, from: $0) }
    }

    #if os(iOS)
    private static func query(_ key: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "logis", kSecAttrAccount as String: key]
    }
    #endif
}
