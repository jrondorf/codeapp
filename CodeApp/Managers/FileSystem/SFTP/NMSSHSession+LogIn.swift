//
//  NMSSHSession+LogIn.swift
//  Code
//

import Foundation
import NMSSH

extension NMSSHSession {
    /// Connects without logging in, so that the server can be verified before it gets a password.
    ///
    /// - Parameters:
    ///   - host: The host the user wants to reach, which is not `self.host` behind a jump server.
    func connectAndReadHostKey(host: String, port: Int) throws -> SSHHostKey {
        connect()
        timeout = 10
        guard isConnected else {
            throw WorkSpaceStorage.FSError.ConnectionFailure
        }
        guard let key = SSHHostKey(host: host, port: port, sha1: fingerprint(.SHA1)) else {
            throw SFTPError.HostKeyNotTrusted
        }
        return key
    }

    func logIn(authentication: RemoteAuthenticationMode) throws {
        if isConnected {
            switch authentication {
            case .plainUsernamePassword(let credentials):
                authenticate(byPassword: credentials.password ?? "")

            case .inMemorySSHKey(let credentials, let privateKeyContent):
                authenticateBy(
                    inMemoryPublicKey: nil, privateKey: privateKeyContent,
                    andPassword: credentials.password)

            case .inFileSSHKey(let credentials, let _privateKeyURL):
                let privateKeyURL =
                    _privateKeyURL
                    ?? getRootDirectory().appendingPathComponent(".ssh/id_rsa")
                if let privateKeyContent = try? String(contentsOf: privateKeyURL) {
                    authenticateBy(
                        inMemoryPublicKey: nil, privateKey: privateKeyContent,
                        andPassword: credentials.password)
                }
            }
        }

        if !isAuthorized {
            authenticateByKeyboardInteractive()
        }

        guard isConnected && isAuthorized else {
            throw SFTPError.AuthFailure
        }
    }
}

extension DispatchQueue {
    func run<T>(_ work: @escaping () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            async {
                continuation.resume(with: Result { try work() })
            }
        }
    }
}
