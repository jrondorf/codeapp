//
//  RemoteType.swift
//  Code
//
//  Created by Ken Chung on 10/11/2022.
//

import Foundation

enum RemoteType: String, CaseIterable, Identifiable {
    case sftp
    case ftp
    case ftps
    var id: String { self.rawValue }
}

/// The folder that is opened after connecting to a server with SSH.
enum RemoteWorkspacePath: String, CaseIterable {
    case serverDefault
    case home
    /// The folder that was last chosen as the workspace folder, or `serverDefault` if there is none.
    case lastOpened

    static var defaultValue: Self {
        // A toggle in earlier versions
        UserDefaults.standard.bool(forKey: "remoteShouldResolveHomePath") ? .home : .lastOpened
    }
}

struct RemoteHost: Codable {
    var url: String
    var useKeyAuth: Bool  // Legacy flag for in-file id_rsa key authentication (.ssh/id_rsa)
    var displayName: String?
    var privateKeyContentKeychainID: String?
    var privateKeyPath: String?
    /// `id` of the jump server
    var jumpServerUrl: String?
    /// Not set if the host was saved by an earlier version
    var username: String?
    var lastWorkspacePath: String?

    /// Accounts on the same server are different hosts. The keychain uses this as well, so it must
    /// not change for hosts that were saved by earlier versions.
    var id: String {
        username.map { "\($0)@\(url)" } ?? url
    }

    var rowDisplayName: String {
        if let displayName {
            return displayName
        }
        let host = URL(string: self.url)?.host ?? ""
        return username.map { "\($0)@\(host)" } ?? host
    }
}

enum RemoteAuthenticationMode {
    case plainUsernamePassword(URLCredential)
    // File path of the ssh keys, default to Documents/.ssh
    case inFileSSHKey(URLCredential, URL?)
    case inMemorySSHKey(URLCredential, String)

    var credentials: URLCredential {
        switch self {
        case .inFileSSHKey(let credentials, _), .inMemorySSHKey(let credentials, _),
            .plainUsernamePassword(let credentials):
            return credentials
        }
    }
}
