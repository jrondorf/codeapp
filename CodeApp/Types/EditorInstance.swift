//
//  EditorInstance.swift
//  Code App
//
//  Created by Ken Chung on 5/12/2020.
//

import Foundation
import MarkdownView
import SwiftUI

class EditorInstance: ObservableObject, Identifiable, Equatable, Hashable {
    static func == (lhs: EditorInstance, rhs: EditorInstance) -> Bool {
        return lhs.id == rhs.id
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }

    @Published var title: String
    let id = UUID()
    var view: AnyView

    init(view: AnyView, title: String) {
        self.view = view
        self.title = title
    }
}

class EditorInstanceWithURL: EditorInstance {

    enum FileState {
        case deleted
        case modified
    }

    var url: URL {
        didSet {
            title = url.lastPathComponent
        }
    }
    var pathAfterUUID: String {
        let uuidRegex = try! NSRegularExpression(
            pattern: "[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}",
            options: .caseInsensitive)
        guard
            let lastMatchIndex =
                uuidRegex.matches(
                    in: url.path, options: [], range: NSRange(location: 0, length: url.path.count)
                ).last?.range.location
        else {
            return self.url.path
        }

        return String(
            url.path.suffix(
                from: url.path.index(url.path.startIndex, offsetBy: lastMatchIndex + 37)))
    }
    var fileWatch: FolderMonitor?

    init(view: AnyView, title: String, url: URL) {
        self.url = url

        if url.scheme == "file" {
            self.fileWatch = FolderMonitor(url: url)
        }

        super.init(view: view, title: title)
    }

    deinit {
        self.fileWatch?.stopMonitoring()
    }
}

extension EditorInstanceWithURL {
    /// Whether an URI reported by Monaco refers to this editor. Monaco encodes more characters than
    /// `URL` does, and turns the host into lowercase.
    func matches(monacoURI: String) -> Bool {
        Self.comparable(url.absoluteString) == Self.comparable(monacoURI)
    }

    /// The URL of this file after `source` was moved to `destination`. Returns `nil` if the file is
    /// neither `source` nor inside of it.
    func url(afterMoving source: URL, to destination: URL) -> URL? {
        guard url.scheme == source.scheme, url.host == source.host, url.port == source.port else {
            return nil
        }
        if url.path == source.path {
            return destination
        }
        guard url.path.hasPrefix(source.path + "/") else { return nil }
        return destination.appendingPathComponent(
            String(url.path.dropFirst(source.path.count + 1)), isDirectory: false)
    }

    private static func comparable(_ url: String) -> String {
        let decoded = url.removingPercentEncoding ?? url
        guard let scheme = decoded.range(of: "://") else { return decoded }
        let path = decoded[scheme.upperBound...].firstIndex(of: "/") ?? decoded.endIndex
        return decoded[..<path].lowercased() + decoded[path...]
    }
}

class TextEditorInstance: EditorInstanceWithURL {
    @Published var lastSavedVersionId = 1
    @Published var currentVersionId = 1

    var content: String
    var encoding: String.Encoding = .utf8
    var isDeleted = false
    var lastSavedDate: Date? = nil

    var languageIdentifier: String {
        url.pathExtension
    }
    var isSaved: Bool {
        lastSavedVersionId == currentVersionId
    }
    var isSaving: Bool = false
    var autoSaveTask: Task<Void, Never>?
    /// Saving failed, for example because another app changed the file. The user has to save it.
    var isAutoSavePaused = false

    init(
        editor: EditorImplementation,
        url: URL,
        content: String,
        encoding: String.Encoding = .utf8,
        lastSavedDate: Date? = nil,
        fileDidChange: ((FileState, String?) -> Void)? = nil
    ) {
        self.content = content
        self.encoding = encoding
        self.lastSavedDate = lastSavedDate
        super.init(
            view: AnyView(EditorImplementationView(implementation: editor)),
            title: url.lastPathComponent, url: url
        )

        // Disable this until #722 is fixed.

        // self.fileWatch?.folderDidChange = { [weak self] lastModified in
        //     guard let self = self else { return }

        //     guard let content = try? String(contentsOf: url, encoding: self.encoding) else {
        //         return
        //     }

        //     DispatchQueue.main.async {
        //         if !self.isSaving, self.isSaved,
        //             lastModified > self.lastSavedDate ?? Date.distantFuture
        //         {
        //             self.content = content
        //             self.lastSavedDate = lastModified
        //             fileDidChange?(.modified, content)
        //         }
        //     }
        // }
        // self.fileWatch?.startMonitoring()
    }
}

class DiffTextEditorInstnace: TextEditorInstance {
    var compareWith: String

    init(
        editor: EditorImplementation,
        url: URL,
        content: String,
        encoding: String.Encoding = .utf8,
        compareWith: String,
        fileDidChange: ((FileState, String?) -> Void)? = nil
    ) {
        self.compareWith = compareWith
        super.init(
            editor: editor, url: url, content: content, encoding: encoding,
            fileDidChange: fileDidChange)
    }
}
