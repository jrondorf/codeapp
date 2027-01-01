//
//  LocalFileSystemProvider.swift
//  Code
//
//  Created by Ken Chung on 10/4/2022.
//

import Foundation

class LocalFileSystemProvider: FileSystemProvider {

    static var registeredScheme: String = "file"
    var gitServiceProvider: GitServiceProvider? = nil
    var searchServiceProvider: SearchServiceProvider? = nil
    var terminalServiceProvider: TerminalServiceProvider? = nil
    var portforwardServiceProvider: (any PortForwardServiceProvider)? = nil

    func write(
        at: URL, content: Data, atomically: Bool, overwrite: Bool,
        completionHandler: @escaping (Error?) -> Void
    ) {
        do {
            if atomically && overwrite && FileManager.default.fileExists(atPath: at.path) {
                try replaceContents(of: at, with: content)
            } else {
                try content.write(to: at, options: overwrite ? [] : .withoutOverwriting)
            }
            completionHandler(nil)
        } catch {
            completionHandler(error)
        }
    }

    /// Keeps the previous contents if writing gets interrupted, for example because the disk is full.
    private func replaceContents(of url: URL, with content: Data) throws {
        let fileManager = FileManager.default
        // A symbolic link must not be replaced by a file
        let isLink =
            (try? fileManager.attributesOfItem(atPath: url.path))?[.type] as? FileAttributeType
            == .typeSymbolicLink
        let target = isLink ? url.resolvingSymlinksInPath() : url

        do {
            let temporaryDirectory = try fileManager.url(
                for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: target,
                create: true)
            defer { try? fileManager.removeItem(at: temporaryDirectory) }

            let temporaryFile = temporaryDirectory.appendingPathComponent(target.lastPathComponent)
            try content.write(to: temporaryFile)
            if let permissions = try fileManager.attributesOfItem(atPath: target.path)[
                .posixPermissions]
            {
                try fileManager.setAttributes(
                    [.posixPermissions: permissions], ofItemAtPath: temporaryFile.path)
            }
            // This keeps other metadata of the target, such as its creation date
            _ = try fileManager.replaceItemAt(target, withItemAt: temporaryFile)
        } catch {
            if Self.isOutOfSpace(error) { throw error }
            // Replacing needs access to the folder, but the user may have opened just the file
            try content.write(to: target)
        }
    }

    private static func isOutOfSpace(_ error: Error) -> Bool {
        let error = error as NSError
        switch (error.domain, error.code) {
        case (NSCocoaErrorDomain, NSFileWriteOutOfSpaceError),
            (NSPOSIXErrorDomain, Int(ENOSPC)), (NSPOSIXErrorDomain, Int(EDQUOT)):
            return true
        default:
            guard let underlying = error.userInfo[NSUnderlyingErrorKey] as? NSError else {
                return false
            }
            return isOutOfSpace(underlying)
        }
    }

    func contentsOfDirectory(at url: URL, completionHandler: @escaping ([URL]?, Error?) -> Void) {
        do {
            let urls = try FileManager.default.contentsOfDirectory(
                at: url, includingPropertiesForKeys: nil)
            completionHandler(urls, nil)
        } catch {
            completionHandler(nil, error)
        }
    }

    func fileExists(at url: URL, completionHandler: @escaping (Bool) -> Void) {
        completionHandler(FileManager.default.fileExists(atPath: url.path))
    }

    func createDirectory(
        at: URL, withIntermediateDirectories: Bool, completionHandler: @escaping (Error?) -> Void
    ) {
        do {
            try FileManager.default.createDirectory(
                at: at, withIntermediateDirectories: withIntermediateDirectories)
            completionHandler(nil)
        } catch {
            completionHandler(error)
        }
    }

    func copyItem(at: URL, to: URL, completionHandler: @escaping (Error?) -> Void) {
        do {
            try FileManager.default.copyItem(at: at, to: to)
            completionHandler(nil)
        } catch {
            completionHandler(error)
        }
    }

    func moveItem(at: URL, to: URL, completionHandler: @escaping (Error?) -> Void) {
        do {
            try FileManager.default.moveItem(at: at, to: to)
            completionHandler(nil)
        } catch {
            completionHandler(error)
        }
    }

    /// Folders that can be created again. Their many files would take up space in the trash.
    private static let foldersWithoutTrash = ["node_modules", "__pycache__"]

    func removeItem(at: URL, completionHandler: @escaping (Error?) -> Void) {
        do {
            let skipsTrash =
                Self.foldersWithoutTrash.contains(at.lastPathComponent)
                || at.pathComponents.contains(".Trash")
            // Not every location has a trash
            if skipsTrash
                || (try? FileManager.default.trashItem(at: at, resultingItemURL: nil)) == nil
            {
                try FileManager.default.removeItem(at: at)
            }
            completionHandler(nil)
        } catch {
            completionHandler(error)
        }
    }

    func contents(at: URL, completionHandler: @escaping (Data?, Error?) -> Void) {
        // Using a FileCoordinator allows downloading iCloud file using a completion handler pattern
        // Reference: https://developer.apple.com/forums/thread/681520
        var error: NSError?
        let fileCoordinator = NSFileCoordinator()

        fileCoordinator.coordinate(
            readingItemAt: at, options: .withoutChanges, error: &error
        ) { newURL in
            do {
                let data = try Data(contentsOf: newURL)
                completionHandler(data, nil)
            } catch {
                completionHandler(nil, error)
            }
            return
        }

        if let error {
            completionHandler(nil, error)
        }
    }

    func attributesOfItem(
        at: URL, completionHandler: @escaping ([FileAttributeKey: Any?]?, Error?) -> Void
    ) {
        do {
            let attributes = try FileManager.default.attributesOfItem(atPath: at.path)
            completionHandler(attributes, nil)
        } catch {
            completionHandler(nil, error)
        }
    }
}
