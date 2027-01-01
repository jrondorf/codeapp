//
//  SFTPFileSystemProvider.swift
//  Code
//
//  Created by Ken Chung on 13/4/2022.
//

import Foundation
import NMSSH

enum SFTPError: String {
    case InvalidHostURL = "errors.sftp.invalid_host_url"
    case InvalidJumpHostURL = "errors.sftp.invalid_jump_host_url"
    case UnableToStartPortforwardService = "errors.sftp.unable_to_start_portforward_service"
    case AuthFailure = "errors.sftp.auth_failure"
    // TODO: Expose libssh2_sftp_last_error
    case FailedToPerformOperation = "errors.sftp.failed_to_perform_operation"
    case UnableToStartShell = "errors.sftp.unable_to_start_shell"
    case HostKeyNotTrusted = "errors.sftp.host_key_not_trusted"
}

extension SFTPError: LocalizedError {
    var errorDescription: String? {
        NSLocalizedString(self.rawValue, comment: "")
    }
}

struct SFTPSocket: PortForwardSocket {
    var socket: NMSSHSocket
    var type: PortForwardType

    func closeSocket() throws {
        close(socket.sock)
    }
}

struct SFTPJumpHost {
    var url: URL
    var username: String
    var authentication: RemoteAuthenticationMode
}

class SFTPFileSystemProvider: NSObject {
    static var registeredScheme: String = "sftp"
    var gitServiceProvider: GitServiceProvider? = nil
    var searchServiceProvider: SearchServiceProvider? = nil
    var terminalServiceProvider: TerminalServiceProvider? {
        _terminalServiceProvider
    }
    var _terminalServiceProvider: SFTPTerminalServiceProvider? = nil
    var portforwardServiceProvider: (any PortForwardServiceProvider)? { self }

    var fingerPrint: String? = nil
    var sockets: [SFTPSocket] = []

    private var didDisconnect: (Error) -> Void
    private var onSocketClosed: ((SFTPSocket) -> Void)? = nil
    private var onTerminalData: ((Data) -> Void)? = nil
    private var onRequestInteractiveKeyboard: ((String) async -> String)
    private let hostKeyVerifier: SSHHostKeyVerifier
    /// Stays the same when the sessions connect through a jump server.
    private let baseURL: URL
    private var session: NMSSHSession!
    private let queue = DispatchQueue(label: "sftp.serial.queue")
    private var jumpHostFSS: [SFTPFileSystemProvider] = []
    private let isForwardingOnly: Bool

    /// - Parameter isForwardingOnly: Only log in, without a shell or SFTP. Jump servers often permit
    ///   nothing but the forwarding of ports.
    init?(
        baseURL: URL, username: String, didDisconnect: @escaping (Error) -> Void,
        onRequestInteractiveKeyboard: @escaping ((String) async -> String),
        hostKeyVerifier: SSHHostKeyVerifier,
        onTerminalData: ((Data) -> Void)?,
        isForwardingOnly: Bool = false
    ) {
        self.isForwardingOnly = isForwardingOnly
        self.baseURL = baseURL
        self.hostKeyVerifier = hostKeyVerifier
        self.didDisconnect = didDisconnect
        self.onTerminalData = onTerminalData
        self.onRequestInteractiveKeyboard = onRequestInteractiveKeyboard
        super.init()

        do {
            try configureSession(baseURL: baseURL, username: username)
            if !isForwardingOnly {
                try configureTerminalSession(baseURL: baseURL, username: username)
            }
        } catch {
            return nil
        }
    }

    deinit {
        sockets.forEach { try? $0.closeSocket() }
        self._terminalServiceProvider?.disconnect()
        if !isForwardingOnly {
            self.session.sftp.disconnect()
        }
        self.session.disconnect()
    }

    private func configureTerminalSession(baseURL: URL, username: String) throws {
        self._terminalServiceProvider = SFTPTerminalServiceProvider(
            baseURL: baseURL, username: username,
            onRequestInteractiveKeyboard: onRequestInteractiveKeyboard)
        guard self._terminalServiceProvider != nil else {
            throw SFTPError.InvalidHostURL
        }
        if let onTerminalData = self.onTerminalData {
            self._terminalServiceProvider?.onStderr(callback: onTerminalData)
            self._terminalServiceProvider?.onStdout(callback: onTerminalData)
        }
    }

    private func configureSession(baseURL: URL, username: String) throws {
        guard baseURL.scheme == "sftp",
            let host = baseURL.host,
            let port = baseURL.port
        else {
            throw SFTPError.InvalidHostURL
        }
        queue.sync {
            self.session = NMSSHSession(host: host, port: port, andUsername: username)
            self.session.delegate = self
            self.session.channel.socketDelegate = self
        }
    }

    func connect(
        authentication: RemoteAuthenticationMode,
        jumpHost: SFTPJumpHost?
    ) async throws {
        if let jumpHost {
            let (sftpURL, terminalURL) = try await configureJumpHost(jumpHost: jumpHost)
            try configureSession(baseURL: sftpURL, username: session.username)
            try configureTerminalSession(baseURL: terminalURL, username: session.username)
        }

        guard let host = baseURL.host, let port = baseURL.port else {
            throw SFTPError.InvalidHostURL
        }
        try await self._terminalServiceProvider?.connect(
            host: host, port: port, authentication: authentication,
            hostKeyVerifier: hostKeyVerifier)

        let hostKey = try await queue.run {
            try self.session.connectAndReadHostKey(host: host, port: port)
        }
        guard await hostKeyVerifier.isTrusted(hostKey) else {
            try await queue.run { self.session.disconnect() }
            throw SFTPError.HostKeyNotTrusted
        }
        try await queue.run {
            try self.session.logIn(authentication: authentication)
            self.fingerPrint = hostKey.fingerprint
        }
        guard !isForwardingOnly else { return }
        queue.async {
            // This might blocks for 10 seconds on servers without SFTP support
            // Do not wait for it to prevent prolonged connection
            self.session.sftp.connect()
        }
    }

    private func configureJumpHost(jumpHost: SFTPJumpHost) async throws -> (URL, URL) {
        guard
            let primaryJumpServerFS = SFTPFileSystemProvider(
                baseURL: jumpHost.url,
                username: jumpHost.username,
                didDisconnect: didDisconnect,
                onRequestInteractiveKeyboard: self.onRequestInteractiveKeyboard,
                hostKeyVerifier: self.hostKeyVerifier,
                onTerminalData: nil,
                isForwardingOnly: true
            ),
            let secondaryJumpServerFS = SFTPFileSystemProvider(
                baseURL: jumpHost.url,
                username: jumpHost.username,
                didDisconnect: didDisconnect,
                onRequestInteractiveKeyboard: self.onRequestInteractiveKeyboard,
                hostKeyVerifier: self.hostKeyVerifier,
                onTerminalData: nil,
                isForwardingOnly: true
            )
        else {
            throw SFTPError.InvalidJumpHostURL
        }

        async let r1: Void = primaryJumpServerFS.connect(
            authentication: jumpHost.authentication,
            jumpHost: nil)
        async let r2: Void = secondaryJumpServerFS.connect(
            authentication: jumpHost.authentication,
            jumpHost: nil)
        _ = try await (r1, r2)

        guard
            let primaryPortForwardServiceProvider = primaryJumpServerFS
                .portforwardServiceProvider,
            let secondaryPortForwardServiceProvider = secondaryJumpServerFS
                .portforwardServiceProvider
        else {
            throw SFTPError.UnableToStartPortforwardService
        }
        let port1 = Int.random(in: 49152...65535)
        let port2 = Int.random(in: 49152...65535)
        async let r3 = primaryPortForwardServiceProvider.bindLocalPortToRemote(
            localAddress: Address(address: "127.0.0.1", port: port1),
            remoteAddress: Address(address: session.host, port: Int(truncating: session.port))
        )
        async let r4 = secondaryPortForwardServiceProvider.bindLocalPortToRemote(
            localAddress: Address(address: "127.0.0.1", port: port2),
            remoteAddress: Address(address: session.host, port: Int(truncating: session.port))
        )
        _ = try await (r3, r4)

        // Add reference jumpServerFS before its scope ends so it does not get deallocated
        self.jumpHostFSS = [primaryJumpServerFS, secondaryJumpServerFS]

        return (
            URL(string: "sftp://127.0.0.1:\(String(port1))")!,
            URL(string: "sftp://127.0.0.1:\(String(port2))")!
        )
    }
}

extension SFTPFileSystemProvider: NMSSHSessionDelegate {
    func session(_ session: NMSSHSession, didDisconnectWithError error: Error) {
        didDisconnect(error)
    }

    func session(_ session: NMSSHSession, keyboardInteractiveRequest request: String) -> String {
        return UnsafeTask {
            await self.onRequestInteractiveKeyboard(request)
        }.get()
    }
}

extension SFTPFileSystemProvider: NMSSHSocketDelegate {
    func socketDidClose(_ socket: NMSSHSocket) {
        let sftpSocket = sockets.first { $0.socket.sock == socket.sock }
        sockets = sockets.filter { $0.socket.sock != socket.sock }
        if let sftpSocket {
            self.onSocketClosed?(sftpSocket)
        }
    }
}

struct RemoteItem {
    let name: String
    /// `false` for a symbolic link to a folder.
    let isDirectory: Bool
}

extension RemoteItem {
    fileprivate init(_ file: NMSFTPFile) {
        // NMSSH appends a slash to the names of folders
        name = file.isDirectory ? String(file.filename.dropLast()) : file.filename
        isDirectory = file.isDirectory
    }
}

/// Deletes a file, or a folder with everything in it. SFTP itself can only delete empty folders.
/// Symbolic links are deleted, but never followed. Stops at the first item that can't be deleted.
func removeRemoteItem(
    atPath path: String, isDirectory: Bool,
    contentsOfDirectory: (String) -> [RemoteItem]?,
    removeFile: (String) -> Bool,
    removeEmptyDirectory: (String) -> Bool
) -> Bool {
    guard isDirectory else {
        return removeFile(path)
    }
    guard let items = contentsOfDirectory(path) else {
        return false
    }
    for item in items {
        // A name that is not valid UTF-8 is reported as an empty one
        guard !item.name.isEmpty,
            removeRemoteItem(
                atPath: path + "/" + item.name, isDirectory: item.isDirectory,
                contentsOfDirectory: contentsOfDirectory, removeFile: removeFile,
                removeEmptyDirectory: removeEmptyDirectory)
        else { return false }
    }
    return removeEmptyDirectory(path)
}

extension SFTPFileSystemProvider: FileSystemProvider {
    func contentsOfDirectory(at url: URL, completionHandler: @escaping ([URL]?, Error?) -> Void) {
        queue.async {
            let files = self.session.sftp.contentsOfDirectory(atPath: url.path)
            guard let files = files else {
                completionHandler(nil, SFTPError.FailedToPerformOperation)
                return
            }
            completionHandler(
                files.map {
                    // Resolve symbolic link to determine if it points to a directory
                    // TODO: Evaluate the performance penalty
                    if $0.isSymbolicLink,
                        let realPath = self.session.sftp.resolveSymbolicLink(
                            atPath: url.appendingPathComponent($0.filename).path),
                        let info = self.session.sftp.infoForFile(atPath: realPath),
                        info.isDirectory
                    {
                        return url.appendingPathComponent($0.filename + "/")
                    }
                    return url.appendingPathComponent($0.filename)
                }, nil)
        }
    }

    func fileExists(at url: URL, completionHandler: @escaping (Bool) -> Void) {
        queue.async {
            // The first one is false for folders
            completionHandler(
                self.session.sftp.fileExists(atPath: url.path)
                    || self.session.sftp.directoryExists(atPath: url.path))
        }
    }

    func createDirectory(
        at: URL, withIntermediateDirectories: Bool, completionHandler: @escaping (Error?) -> Void
    ) {
        queue.async {
            let success = self.session.sftp.createDirectory(atPath: at.path)
            if success {
                completionHandler(nil)
            } else {
                completionHandler(SFTPError.FailedToPerformOperation)
            }
        }
    }

    func copyItem(at: URL, to: URL, completionHandler: @escaping (Error?) -> Void) {

        if to.isFileURL {
            copyItemFromRemoteToLocal(at: at, to: to, completionHandler: completionHandler)
            return
        }

        queue.async {
            let success = self.session.sftp.copyContents(ofPath: at.path, toFileAtPath: to.path)
            if success {
                completionHandler(nil)
            } else {
                completionHandler(SFTPError.FailedToPerformOperation)
            }
        }
    }

    private func copyItemFromRemoteToLocal(
        at: URL, to: URL, completionHandler: @escaping (Error?) -> Void
    ) {
        queue.async {
            let data = self.session.sftp.contents(atPath: at.path)

            guard let data = data else {
                completionHandler(SFTPError.FailedToPerformOperation)
                return
            }

            do {
                try data.write(to: to)
                completionHandler(nil)
            } catch {
                completionHandler(error)
            }
        }
    }

    func moveItem(at: URL, to: URL, completionHandler: @escaping (Error?) -> Void) {
        queue.async {
            let success = self.session.sftp.moveItem(atPath: at.path, toPath: to.path)
            if success {
                completionHandler(nil)
            } else {
                completionHandler(SFTPError.FailedToPerformOperation)
            }
        }
    }

    func removeItem(at: URL, completionHandler: @escaping (Error?) -> Void) {
        queue.async {
            let sftp = self.session.sftp
            // The list of the parent folder describes a symbolic link instead of what it points to
            let siblings = sftp.contentsOfDirectory(
                atPath: at.deletingLastPathComponent().path)
            let item = siblings?.map(RemoteItem.init).first {
                $0.name.utf8.elementsEqual(at.lastPathComponent.utf8)
            }
            let success = removeRemoteItem(
                atPath: at.path, isDirectory: item?.isDirectory ?? false,
                contentsOfDirectory: { sftp.contentsOfDirectory(atPath: $0)?.map(RemoteItem.init) },
                removeFile: { sftp.removeFile(atPath: $0) },
                removeEmptyDirectory: { sftp.removeDirectory(atPath: $0) })
            if success {
                completionHandler(nil)
            } else {
                completionHandler(SFTPError.FailedToPerformOperation)
            }
        }
    }

    func contents(at: URL, completionHandler: @escaping (Data?, Error?) -> Void) {
        queue.async {
            // TODO: Support OutputStream
            let data = self.session.sftp.contents(atPath: at.path)
            if data != nil {
                completionHandler(data, nil)
            } else {
                completionHandler(data, SFTPError.FailedToPerformOperation)
            }
        }
    }

    func write(
        at: URL, content: Data, atomically: Bool, overwrite: Bool,
        completionHandler: @escaping (Error?) -> Void
    ) {
        queue.async {
            var content = content
            if content.isEmpty {
                content = "\n".data(using: .utf8)!
            }
            let success = self.session.sftp.writeContents(content, toFileAtPath: at.path)
            if success {
                completionHandler(nil)
            } else {
                completionHandler(SFTPError.FailedToPerformOperation)
            }
        }
    }

    func attributesOfItem(
        at: URL, completionHandler: @escaping ([FileAttributeKey: Any?]?, Error?) -> Void
    ) {
        queue.async {
            guard let attributes = self.session.sftp.infoForFile(atPath: at.path) else {
                completionHandler(nil, SFTPError.FailedToPerformOperation)
                return
            }

            completionHandler(
                [
                    .modificationDate: attributes.modificationDate,
                    .size: attributes.fileSize,
                ], nil)
        }
    }

    func directoryExists(atPath: String) async -> Bool {
        return await withCheckedContinuation { continuation in
            queue.async {
                continuation.resume(
                    returning: self.session.sftp.directoryExists(atPath: atPath))
            }
        }
    }

    func resolveSymbolicLink(atPath: String) async -> String? {
        return await withCheckedContinuation { continuation in
            queue.async {
                continuation.resume(
                    returning:
                        self.session.sftp.resolveSymbolicLink(atPath: atPath)
                )

            }
        }

    }
}

extension SFTPFileSystemProvider: PortForwardServiceProvider {
    func bindLocalPortToRemote(localAddress: Address, remoteAddress: Address) async throws
        -> SFTPSocket
    {
        return try await withUnsafeThrowingContinuation { continuation in
            queue.async {
                do {
                    let socket = NMSSHChannel.createSocket()
                    try self.session.channel.bindLocalPortToRemoteHost(
                        with: socket,
                        localListenIP: localAddress.address,
                        localPort: localAddress.port,
                        host: remoteAddress.address,
                        port: remoteAddress.port,
                        in: self.queue
                    )
                    let sftpSocket = SFTPSocket(
                        socket: socket, type: .forward(localAddress, remoteAddress))
                    DispatchQueue.main.async {
                        self.sockets.append(sftpSocket)
                    }
                    continuation.resume(returning: sftpSocket)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    func onSocketClosed(_ callback: @escaping (SFTPSocket) -> Void) {
        self.onSocketClosed = callback
    }
}
