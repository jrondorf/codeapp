//
//  AppExtensionError.swift
//  Code
//
//  Created by Ken Chung on 02/07/2024.
//

import Foundation

extension Encodable {
    var stringRepresentation: String {
        do {
            let data = try JSONEncoder().encode(self)
            return String(data: data, encoding: .utf8) ?? "{}"
        } catch {
            return "{}"
        }
    }
}

struct ExecutionRequestFrame: Codable {
    var args: [String]
    var redirectStderr: Bool
    var workingDirectoryBookmark: Data?
    var isLanguageService: Bool
    var environment: [String: String]? = nil
}

/// What the extension service tells the app besides a command's output.
/// The language client in the editor's web view uses the same service, but ignores all of these.
enum ExtensionServiceReply {
    /// The first message to a command, sent before it starts. Without it, the command never ran.
    static let accepted = "extension service accepted"

    // Close codes 4000-4999 are application-defined.
    /// Another command is running.
    static let busyCloseCode = 4000
    /// The service is about to exit and will be relaunched, so the request can be sent again.
    static let restartingCloseCode = 4999

    static func closeCode(forExitCode exitCode: Int32) -> Int {
        // Stays clear of `restartingCloseCode`
        exitCode == 0 ? 1000 : 4000 + Int(min(max(exitCode, 1), 998))
    }

    static func exitCode(forCloseCode closeCode: Int) -> Int32 {
        (4001..<restartingCloseCode).contains(closeCode) ? Int32(closeCode - 4000) : 0
    }
}

enum AppExtensionError: String {
    case serverBusy = "extension service busy: another command is running"
    case missingServerConfiguration = "Missing server configuration"
    case serverAlreadyStarted = "Server already started"
}

extension AppExtensionError: LocalizedError {
    var errorDescription: String? {
        self.rawValue
    }
}
