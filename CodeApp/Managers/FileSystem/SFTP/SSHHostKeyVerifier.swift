//
//  SSHHostKeyVerifier.swift
//  Code
//

import Foundation

/// The key an SSH server identified itself with.
struct SSHHostKey: Hashable {
    let host: String
    let port: Int
    /// In the format of `ssh-keygen -l -E sha1`. NMSSH doesn't offer SHA256.
    let fingerprint: String

    /// - Parameter sha1: Bytes in hexadecimal notation, separated by colons.
    init?(host: String, port: Int, sha1: String?) {
        guard let sha1 else { return nil }
        let bytes = sha1.split(separator: ":").compactMap { UInt8($0, radix: 16) }
        guard bytes.count == 20 else { return nil }
        self.host = host.lowercased()
        self.port = port
        self.fingerprint =
            "SHA1:" + Data(bytes).base64EncodedString().trimmingCharacters(in: ["="])
    }

    var address: String { "\(host):\(port)" }
}

/// Remembers the servers that the user trusts, like the `known_hosts` file of OpenSSH.
struct SSHHostKeyStore {
    enum Status {
        case trusted
        case unknown
        /// The user trusts a different key for this server, so this could be another server.
        case changed
    }

    private static let defaultsKey = "ssh.trustedHostKeys"
    var defaults: UserDefaults = .standard

    private var fingerprints: [String: String] {
        defaults.dictionary(forKey: Self.defaultsKey) as? [String: String] ?? [:]
    }

    func status(of key: SSHHostKey) -> Status {
        switch fingerprints[key.address] {
        case key.fingerprint: return .trusted
        case nil: return .unknown
        default: return .changed
        }
    }

    func trust(_ key: SSHHostKey) {
        defaults.set(
            fingerprints.merging([key.address: key.fingerprint]) { _, new in new },
            forKey: Self.defaultsKey)
    }
}

/// Decides whether to log in to a server. Create one for each time the user connects:
/// it asks only once about a key, although a connection consists of several SSH sessions.
actor SSHHostKeyVerifier {
    private let store: SSHHostKeyStore
    private let ask: (SSHHostKey, SSHHostKeyStore.Status) async -> Bool
    private var answers: [SSHHostKey: Task<Bool, Never>] = [:]

    init(
        store: SSHHostKeyStore = SSHHostKeyStore(),
        ask: @escaping (SSHHostKey, SSHHostKeyStore.Status) async -> Bool
    ) {
        self.store = store
        self.ask = ask
    }

    func isTrusted(_ key: SSHHostKey) async -> Bool {
        let status = store.status(of: key)
        if status == .trusted { return true }

        if let answer = answers[key] {
            return await answer.value
        }
        let answer = Task {
            guard await ask(key, status) else { return false }
            store.trust(key)
            return true
        }
        answers[key] = answer
        return await answer.value
    }
}
