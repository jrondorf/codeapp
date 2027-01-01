//
//  WorkSpaceStorage.swift
//  Code App
//
//  Created by Ken Chung on 5/12/2020.
//

import FilesProvider
import Foundation
import SwiftUI

class WorkSpaceStorage: ObservableObject {
    @AppStorage("remote.workspacePath") var remoteWorkspacePath: RemoteWorkspacePath =
        .defaultValue

    @Published var currentDirectory: FileItemRepresentable
    @Published var explorerIsBusy = false
    @Published var editorIsBusy = false
    @Published var remoteFingerprint: String? = nil

    @Published var cellState = TableViewCellState<WorkSpaceStorage.FileItemRepresentable>(
        highlightedCells: Set<String>(), cellDecorations: [:])
    @Published var expandedCells = Set<String>()

    private var directoryMonitor = DirectoryMonitor()
    private var onDirectoryChangeAction: ((String) -> Void)? = nil
    private var onTerminalDataAction: ((Data) -> Void)? = nil
    private var onRemoteDisconnectAction: ((_ isUnexpected: Bool) -> Void)? = nil
    private var directoryStorage: [String: [(FileItemRepresentable)]] = [:]
    private var fss: [String: FileSystemProvider] = [:]
    private var isConnecting = false
    /// Tells whether an event belongs to the current connection. Only accessed on the main thread.
    private var activeConnection: UUID? = nil

    enum FSError: String, LocalizedError {
        case NotImplemented = "errors.fs.not_implemented"
        case SchemeNotRegistered = "errors.fs.scheme_not_registered"
        case InvalidHost = "errors.fs.invalid_host"
        case UnsupportedEncoding = "errors.fs.unsupported_encoding"
        case Unknown = "errors.fs.unknown"
        case ConnectionFailure = "errors.fs.connection_failure"
        case AuthFailure = "errors.fs.authentication_failure"
        case AttemptingToCopyParentToChild = "errors.fs.attempting_to_copy_parent_to_child"
        case AttemptingToCopyOneself = "errors.fs.attempting_to_copy_oneself"
        case AlreadyConnectingToAHost = "errors.fs.already_connecting_to_a_host"
        case UnsupportedAuthenticationMethod = "errors.fs.unsupported_auth"
        case UnableToFindASuitableName = "errors.fs.unable_to_find_suitable_name"
        case TargetIsiCloudFile = "errors.fs.icloud.file"
        case JumpingNotSupportedForHost = "errors.fs.jumping_not_supported_for_host"
        case MissingJumpingServer = "errors.fs.missing_jumping_server"

        var errorDescription: String? {
            NSLocalizedString(self.rawValue, comment: "")
        }
    }

    var remoteConnected: Bool {
        !currentDirectory.url.starts(with: "file")
    }
    var remoteHost: String? {
        URL(string: currentDirectory.url)?.host
    }
    var currentScheme: String? {
        URL(string: currentDirectory.url)?.scheme
    }
    private var fs: FileSystemProvider? {
        currentScheme != nil ? fss[currentScheme!] : nil
    }

    init(url: URL) {
        let url = url.resolvingSymlinksInPath()
        let localFS = LocalFileSystemProvider()
        localFS.gitServiceProvider = LocalGitServiceProvider(root: url)

        self.fss["file"] = localFS
        self.currentDirectory = FileItemRepresentable(
            name: url.lastPathComponent, url: url.absoluteString, isDirectory: true)
        self.requestDirectoryUpdateAt(id: url.absoluteString)
    }

    private func fileURLWithSuffix(url: URL, suffix: String) -> URL {
        let pathExtension = url.pathExtension
        let newName = "\(url.deletingPathExtension().lastPathComponent) (\(suffix))"
        return url.deletingLastPathComponent().appendingPathComponent(newName)
            .appendingPathExtension(pathExtension)
    }

    func urlWithSuffixIfExistingFileExist(url: URL) async throws -> URL {
        if !(try await self.fileExists(at: url)) {
            return url
        }
        var num = 2
        while try await self.fileExists(at: fileURLWithSuffix(url: url, suffix: String(num))) {
            num += 1
            if num > 100 {
                throw FSError.UnableToFindASuitableName
            }
        }
        return fileURLWithSuffix(url: url, suffix: String(num))
    }

    func connectToServer(
        host: URL, authenticationModeForHost: RemoteAuthenticationMode,
        jumpServer: URL, authenticationModeForJumpServer: RemoteAuthenticationMode,
        lastWorkspacePath: String?,
        onRequestInteractiveKeyboard: @escaping ((String) async -> String),
        hostKeyVerifier: SSHHostKeyVerifier,
        completionHandler: @escaping (Error?) -> Void
    ) {
        guard host.scheme == "sftp" && jumpServer.scheme == "sftp" else {
            completionHandler(FSError.JumpingNotSupportedForHost)
            return
        }
        if isConnecting {
            completionHandler(FSError.AlreadyConnectingToAHost)
            return
        }
        isConnecting = true
        _connectToServer(
            host: host,
            authenticationMode: authenticationModeForHost,
            lastWorkspacePath: lastWorkspacePath,
            onRequestInteractiveKeyboard: onRequestInteractiveKeyboard,
            hostKeyVerifier: hostKeyVerifier,
            sftpJumpHost: SFTPJumpHost(
                url: jumpServer, username: authenticationModeForJumpServer.credentials.user!,
                authentication: authenticationModeForJumpServer),
            completionHandler: { error in
                completionHandler(error)
                self.isConnecting = false
            })
    }

    func connectToServer(
        host: URL, authenticationMode: RemoteAuthenticationMode,
        lastWorkspacePath: String?,
        onRequestInteractiveKeyboard: @escaping ((String) async -> String),
        hostKeyVerifier: SSHHostKeyVerifier,
        completionHandler: @escaping (Error?) -> Void
    ) {
        if isConnecting {
            completionHandler(FSError.AlreadyConnectingToAHost)
            return
        }
        isConnecting = true
        _connectToServer(
            host: host, authenticationMode: authenticationMode,
            lastWorkspacePath: lastWorkspacePath,
            onRequestInteractiveKeyboard: onRequestInteractiveKeyboard,
            hostKeyVerifier: hostKeyVerifier, sftpJumpHost: nil,
            completionHandler: { error in
                completionHandler(error)
                self.isConnecting = false
            })
    }

    private func _connectToServer(
        host: URL, authenticationMode: RemoteAuthenticationMode,
        lastWorkspacePath: String?,
        onRequestInteractiveKeyboard: @escaping ((String) async -> String),
        hostKeyVerifier: SSHHostKeyVerifier,
        sftpJumpHost: SFTPJumpHost?,
        completionHandler: @escaping (Error?) -> Void
    ) {
        switch host.scheme {
        case "ftp", "ftps":
            guard case .plainUsernamePassword(value: let credentials) = authenticationMode else {
                completionHandler(FSError.UnsupportedAuthenticationMethod)
                return
            }
            guard let fs = FTPFileSystemProvider(baseURL: host, cred: credentials) else {
                completionHandler(FSError.InvalidHost)
                return
            }
            fs.contentsOfDirectory(at: host) { urls, error in
                if error != nil {
                    completionHandler(error)
                    return
                }
                DispatchQueue.main.async {
                    self.didConnect(UUID(), provider: fs, name: "FTP", url: host)
                    completionHandler(nil)
                }
            }
        case "sftp":
            let connection = UUID()
            guard
                let fs = SFTPFileSystemProvider(
                    baseURL: host,
                    username: authenticationMode.credentials.user!,
                    didDisconnect: { [weak self] _ in
                        DispatchQueue.main.async {
                            self?.didLoseConnection(connection)
                        }
                    },
                    onRequestInteractiveKeyboard: onRequestInteractiveKeyboard,
                    hostKeyVerifier: hostKeyVerifier,
                    onTerminalData: self.onTerminalDataAction)
            else {
                completionHandler(FSError.Unknown)
                return
            }

            Task {
                do {
                    try await fs.connect(
                        authentication: authenticationMode,
                        jumpHost: sftpJumpHost
                    )
                } catch {
                    completionHandler(error)
                    return
                }

                await MainActor.run {
                    self.didConnect(connection, provider: fs, name: "SFTP", url: host)
                    self.remoteFingerprint = fs.fingerPrint
                }

                completionHandler(nil)

                var path: String? = ""
                if remoteWorkspacePath == .home {
                    path = await fs.resolveSymbolicLink(atPath: ".")
                } else if remoteWorkspacePath == .lastOpened, let lastWorkspacePath,
                    await fs.directoryExists(atPath: lastWorkspacePath)
                {
                    path = lastWorkspacePath
                }

                guard let path, let hostName = host.host,
                    let baseURL = URL(string: "sftp://\(hostName)/")?
                        .appendingPathComponent(path, isDirectory: true)
                else {
                    return
                }
                await MainActor.run {
                    // The user may have opened a local folder in the meantime
                    guard self.activeConnection == connection else { return }
                    self.updateDirectory(name: "SFTP", url: baseURL.absoluteString)
                }
            }
        default:
            completionHandler(FSError.SchemeNotRegistered)
            return
        }
    }

    func didConnect(_ connection: UUID, provider: FileSystemProvider, name: String, url: URL) {
        closeRemoteConnection()
        fss[url.scheme!] = provider
        activeConnection = connection
        updateDirectory(name: name, url: url.absoluteString)
    }

    /// Does nothing if the connection was closed on purpose, or replaced.
    func didLoseConnection(_ connection: UUID) {
        guard activeConnection == connection else { return }
        leaveRemote(isUnexpected: true)
    }

    func disconnect() {
        leaveRemote(isUnexpected: false)
    }

    private func leaveRemote(isUnexpected: Bool) {
        expandedCells.removeAll()
        directoryStorage.removeAll()
        closeRemoteConnection()
        onRemoteDisconnectAction?(isUnexpected)
    }

    /// Closes the connection to a remote server, if there is one. Does not call `onRemoteDisconnect`.
    func closeRemoteConnection() {
        activeConnection = nil
        remoteFingerprint = nil
        // Local files must stay available
        let remotes = fss.filter { $0.key != LocalFileSystemProvider.registeredScheme }
        guard !remotes.isEmpty else { return }
        remotes.keys.forEach { fss[$0] = nil }
        // Providers disconnect when they are released, which takes a while on a bad network
        DispatchQueue.global().async {
            withExtendedLifetime(remotes) {}
        }
    }

    /// Assign the callback that fires when a remote server has terminal data incoming
    func onTerminalData(_ action: @escaping (Data) -> Void) {
        onTerminalDataAction = action
    }

    /// Assign the callback that fires when files changes are detected in the directory
    func onDirectoryChange(_ action: @escaping ((String) -> Void)) {
        onDirectoryChangeAction = action
    }

    /// Assign the callback that fires when a remote server is being disconnected
    func onRemoteDisconnect(_ action: @escaping ((_ isUnexpected: Bool) -> Void)) {
        onRemoteDisconnectAction = action
    }

    /// Reload the whole directory and invalidate all existing cache
    func updateDirectory(name: String, url: String) {
        if url != currentDirectory.url {
            // Directory is updated
            directoryMonitor.removeAll()
            directoryStorage.removeAll()
            expandedCells.removeAll()
            currentDirectory = FileItemRepresentable(name: name, url: url, isDirectory: true)
            requestDirectoryUpdateAt(id: url)
        } else {
            // Directory is not updated
            for key in directoryStorage.keys {
                loadURL(
                    url: key,
                    completionHandler: { items, error in
                        // A server takes a while to answer
                        DispatchQueue.main.async {
                            guard self.currentDirectory.url == url else { return }
                            self.directoryStorage[key] = items
                            withAnimation(.easeInOut) {
                                self.currentDirectory = self.buildTree(at: url)
                            }
                        }
                    })
            }
        }
    }

    /// Reload a specific subdirectory
    func requestDirectoryUpdateAt(id: String, forceUpdate: Bool = false) {
        guard forceUpdate || !directoryStorage.keys.contains(id) else {
            return
        }
        if !directoryMonitor.keys.contains(id) && id.hasPrefix("file://") {
            directoryMonitor.monitorURL(url: id) { _ in
                self.onDirectoryChangeAction?(id)
                self.requestDirectoryUpdateAt(id: id, forceUpdate: true)
            }
        }

        loadURL(
            url: id,
            completionHandler: { items, error in
                guard let items = items else {
                    return
                }
                self.directoryStorage[id] = items
                DispatchQueue.main.async {
                    withAnimation(.easeInOut) {
                        self.currentDirectory = self.buildTree(at: self.currentDirectory.url)
                    }
                }
            })
    }

    private func removeFromTree(url: URL) {
        let isDirectory = url.isDirectory

        if isDirectory {
            directoryStorage.removeValue(forKey: url.absoluteString)
        } else {
            let urlToRemove = url.deletingLastPathComponent()
            directoryStorage[urlToRemove.absoluteString]?.removeAll(where: {
                $0.url == url.absoluteString
            })
        }
        DispatchQueue.main.async {
            withAnimation(.easeInOut) {
                self.currentDirectory = self.buildTree(at: self.currentDirectory.url)
            }
        }
    }

    private func insertToTree(file: FileItemRepresentable) {
        var file = file
        // Same as in the list of a folder
        if file.isFolder, !file.url.hasSuffix("/") {
            file.url += "/"
        }
        guard var urlToInsert = URL(string: file.url) else {
            return
        }
        urlToInsert.deleteLastPathComponent()
        if directoryStorage[urlToInsert.absoluteString] != nil {
            // Remove duplicated file
            var storage = directoryStorage[urlToInsert.absoluteString]!.filter {
                $0.url != file.url
            }
            storage.append(file)
            directoryStorage[urlToInsert.absoluteString] = storage
        } else {
            directoryStorage[urlToInsert.absoluteString] = [file]
        }
        DispatchQueue.main.async {
            withAnimation(.easeInOut) {
                self.currentDirectory = self.buildTree(at: self.currentDirectory.url)
            }
        }
    }

    private func buildTree(at base: String) -> FileItemRepresentable {
        let items = directoryStorage[base]
        guard items != nil else {
            return FileItemRepresentable(url: base, isDirectory: true)
        }
        let subItems =
            items!.filter { $0.subFolderItems != nil }.map { buildTree(at: $0.url) }
            + items!.filter { $0.subFolderItems == nil }
        var item = FileItemRepresentable(url: base, isDirectory: true)
        item.subFolderItems = subItems
        return item
    }

    private func loadURL(
        url: String, completionHandler: @escaping ([FileItemRepresentable]?, Error?) -> Void
    ) {
        guard let url = URL(string: url) else {
            completionHandler(nil, nil)
            return
        }

        self.contentsOfDirectory(at: url) { fileURLs, error in
            guard let fileURLs = fileURLs else {
                completionHandler(nil, error)
                return
            }
            var folders: [FileItemRepresentable] = []
            var files: [FileItemRepresentable] = []

            for i in fileURLs {
                let i = i.standardizedFileURL
                var name = i.lastPathComponent.removingPercentEncoding ?? ""
                if name.isEmpty {
                    name = i.host ?? ""
                }
                if i.hasDirectoryPath {
                    folders.append(
                        FileItemRepresentable(name: name, url: i.absoluteString, isDirectory: true))
                } else {
                    files.append(
                        FileItemRepresentable(name: name, url: i.absoluteString, isDirectory: false)
                    )
                }
            }

            files.sort {
                return $0.url.lowercased() < $1.url.lowercased()
            }
            folders.sort {
                return $0.url.lowercased() < $1.url.lowercased()
            }

            completionHandler(folders + files, nil)
        }

    }
}

extension WorkSpaceStorage {
    struct FileItemRepresentable: Identifiable, Hashable {
        var id: String {
            self.url
        }
        var name: String
        var url: String
        var subFolderItems: [FileItemRepresentable]?
        var isDownloading = false
        var isFolder: Bool {
            subFolderItems != nil
        }
        var _url: URL? {
            URL(string: url)?.resolvingSymlinksInPath()
        }

        init(name: String? = nil, url: String, isDirectory: Bool) {
            if name != nil {
                self.name = name!
            } else if let url = URL(string: url) {
                let displayName = url.lastPathComponent.removingPercentEncoding ?? ""
                if displayName.isEmpty {
                    self.name = url.host ?? ""
                } else {
                    self.name = displayName
                }
            } else {
                self.name = ""
            }
            self.url = url
            if isDirectory {
                subFolderItems = []
            } else {
                subFolderItems = nil
            }
        }
    }
}

extension WorkSpaceStorage: FileSystemProvider {
    static var registeredScheme: String {
        "nil"
    }

    var gitServiceProvider: GitServiceProvider? {
        fs?.gitServiceProvider
    }

    var searchServiceProvider: SearchServiceProvider? {
        fs?.searchServiceProvider
    }

    var terminalServiceProvider: TerminalServiceProvider? {
        fs?.terminalServiceProvider
    }

    var portforwardServiceProvider: (any PortForwardServiceProvider)? {
        fs?.portforwardServiceProvider
    }

    func write(
        at: URL, content: Data, atomically: Bool, overwrite: Bool,
        completionHandler: @escaping (Error?) -> Void
    ) {
        guard let scheme = at.scheme, let fs = fss[scheme] else {
            completionHandler(FSError.SchemeNotRegistered)
            return
        }
        if scheme != "file" {
            let fileToInsert = FileItemRepresentable(url: at.absoluteString, isDirectory: false)
            insertToTree(file: fileToInsert)
        }
        return fs.write(
            at: at, content: content, atomically: atomically, overwrite: overwrite
        ) { error in
            DispatchQueue.main.async {
                completionHandler(error)
            }
        }
    }

    func contentsOfDirectory(at url: URL, completionHandler: @escaping ([URL]?, Error?) -> Void) {
        guard let scheme = url.scheme, let fs = fss[scheme] else {
            completionHandler(nil, FSError.SchemeNotRegistered)
            return
        }
        DispatchQueue.main.async {
            self.explorerIsBusy = true
        }
        return fs.contentsOfDirectory(at: url) { urls, error in
            DispatchQueue.main.async {
                self.explorerIsBusy = false
            }
            DispatchQueue.main.async {
                completionHandler(urls, error)
            }
        }
    }

    func fileExists(at url: URL, completionHandler: @escaping (Bool) -> Void) {
        guard let scheme = url.scheme, let fs = fss[scheme] else {
            completionHandler(false)
            return
        }
        return fs.fileExists(at: url) { error in
            DispatchQueue.main.async {
                completionHandler(error)
            }
        }
    }

    func createDirectory(
        at: URL, withIntermediateDirectories: Bool, completionHandler: @escaping (Error?) -> Void
    ) {
        guard let scheme = at.scheme, let fs = fss[scheme] else {
            completionHandler(FSError.SchemeNotRegistered)
            return
        }
        if scheme != "file" {
            let fileToInsert = FileItemRepresentable(url: at.absoluteString, isDirectory: true)
            insertToTree(file: fileToInsert)
        }
        return fs.createDirectory(
            at: at, withIntermediateDirectories: withIntermediateDirectories
        ) { error in
            DispatchQueue.main.async {
                completionHandler(error)
            }
        }
    }

    func copyItem(at: URL, to: URL, completionHandler: @escaping (Error?) -> Void) {

        var scheme: String?
        let isNonLocalOperation = at.scheme != "file" || to.scheme != "file"
        if isNonLocalOperation {
            scheme = at.scheme != "file" ? at.scheme : to.scheme
        } else {
            scheme = at.scheme
        }

        guard let scheme, let fs = fss[scheme] else {
            completionHandler(FSError.SchemeNotRegistered)
            return
        }

        if at.sameFileLocation(path: to.path) {
            completionHandler(FSError.AttemptingToCopyOneself)
            return
        }

        if at.hasChild(url: to) {
            completionHandler(FSError.AttemptingToCopyParentToChild)
            return
        }

        // `to` does not exist yet, so the type has to come from the item that is copied
        let isDirectory = at.isFileURL ? at.isDirectory : at.hasDirectoryPath
        DispatchQueue.main.async {
            self.explorerIsBusy = true
        }
        return fs.copyItem(at: at, to: to) { error in
            DispatchQueue.main.async {
                if to.scheme != "file" && error == nil {
                    self.insertToTree(
                        file: FileItemRepresentable(
                            url: to.absoluteString, isDirectory: isDirectory))
                }
                completionHandler(error)
            }
            DispatchQueue.main.async {
                self.explorerIsBusy = false
            }
        }
    }

    func moveItem(at: URL, to: URL, completionHandler: @escaping (Error?) -> Void) {
        guard let scheme = at.scheme, let fs = fss[scheme] else {
            completionHandler(FSError.SchemeNotRegistered)
            return
        }
        DispatchQueue.main.async {
            self.explorerIsBusy = true
        }
        return fs.moveItem(at: at, to: to) { error in
            DispatchQueue.main.async {
                if scheme != "file" && error == nil {
                    self.insertToTree(
                        file: FileItemRepresentable(
                            url: to.absoluteString, isDirectory: at.hasDirectoryPath))
                    self.removeFromTree(url: at)
                }
                completionHandler(error)
            }
            DispatchQueue.main.async {
                self.explorerIsBusy = false
            }
        }
    }

    func removeItem(at: URL, completionHandler: @escaping (Error?) -> Void) {
        guard let scheme = at.scheme, let fs = fss[scheme] else {
            completionHandler(FSError.SchemeNotRegistered)
            return
        }
        return fs.removeItem(at: at) { error in
            if scheme != "file" && error == nil {
                self.removeFromTree(url: at)
            }
            DispatchQueue.main.async {
                completionHandler(error)
            }
        }
    }

    func contents(at: URL, completionHandler: @escaping (Data?, Error?) -> Void) {
        guard let scheme = at.scheme, let fs = fss[scheme] else {
            completionHandler(nil, FSError.SchemeNotRegistered)
            return
        }
        DispatchQueue.main.async {
            self.editorIsBusy = true
        }
        return fs.contents(at: at) { data, error in
            DispatchQueue.main.async {
                self.editorIsBusy = false
                completionHandler(data, error)
            }
        }
    }

    func attributesOfItem(
        at: URL, completionHandler: @escaping ([FileAttributeKey: Any?]?, Error?) -> Void
    ) {
        guard let scheme = at.scheme, let fs = fss[scheme] else {
            completionHandler(nil, FSError.SchemeNotRegistered)
            return
        }
        return fs.attributesOfItem(at: at) { attributes, error in
            DispatchQueue.main.async {
                completionHandler(attributes, error)
            }
        }
    }
}

extension WorkSpaceStorage {
    func write(at: URL, content: Data, atomically: Bool, overwrite: Bool) async throws {
        return try await withCheckedThrowingContinuation { continuation in
            write(
                at: at, content: content, atomically: atomically, overwrite: overwrite
            ) { error in
                if let error = error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume()
                }
            }
        }
    }

    func contentsOfDirectory(at url: URL) async throws -> [URL] {
        return try await withCheckedThrowingContinuation { continuation in
            contentsOfDirectory(at: url) { urls, error in
                if let error = error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(returning: urls ?? [])
                }
            }
        }
    }

    func fileExists(at url: URL) async throws -> Bool {
        return try await withCheckedThrowingContinuation { continuation in
            fileExists(at: url) { exists in
                continuation.resume(returning: exists)
            }
        }
    }

    func createDirectory(at: URL, withIntermediateDirectories: Bool) async throws {
        return try await withCheckedThrowingContinuation { continuation in
            createDirectory(
                at: at, withIntermediateDirectories: withIntermediateDirectories
            ) { error in
                if let error = error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume()
                }
            }
        }
    }

    func copyItem(at: URL, to: URL) async throws {
        return try await withCheckedThrowingContinuation { continuation in
            copyItem(at: at, to: to) { error in
                if let error = error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume()
                }
            }
        }
    }

    func moveItem(at: URL, to: URL) async throws {
        return try await withCheckedThrowingContinuation { continuation in
            moveItem(at: at, to: to) { error in
                if let error = error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume()
                }
            }
        }
    }

    func removeItem(at: URL) async throws {
        return try await withCheckedThrowingContinuation { continuation in
            removeItem(at: at) { error in
                if let error = error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume()
                }
            }
        }
    }

    func contents(at: URL) async throws -> Data {
        return try await withCheckedThrowingContinuation { continuation in
            contents(at: at) { data, error in
                if let error = error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(returning: data ?? Data())
                }
            }
        }
    }

    func attributesOfItem(at: URL) async throws -> [FileAttributeKey: Any?] {
        return try await withCheckedThrowingContinuation { continuation in
            attributesOfItem(at: at) { attributes, error in
                if let error = error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(returning: attributes ?? [:])
                }
            }
        }
    }
}
