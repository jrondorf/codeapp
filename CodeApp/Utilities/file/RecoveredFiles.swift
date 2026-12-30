//
//  RecoveredFiles.swift
//  Code
//

import Foundation

/// Writes the text of editors to a new folder inside `Recovered Files`.
///
/// - Returns: The written files. Empty, without creating a folder, if there are no editors.
func writeRecoveredFiles(
    of editors: [TextEditorInstance], to directory: URL, date: Date = Date()
) throws -> [URL] {
    guard !editors.isEmpty else { return [] }

    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.dateFormat = "yyyy-MM-dd HH-mm-ss"
    let folder =
        directory
        .appendingPathComponent("Recovered Files", isDirectory: true)
        .appendingPathComponent(formatter.string(from: date), isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

    return try editors.map { editor in
        let name = editor.url.deletingPathExtension().lastPathComponent
        let pathExtension = editor.url.pathExtension
        var file = folder.appendingPathComponent(editor.url.lastPathComponent)
        var number = 2
        // Files from different folders can have the same name
        while FileManager.default.fileExists(atPath: file.path) {
            file = folder.appendingPathComponent("\(name) (\(number))")
            if !pathExtension.isEmpty {
                file.appendPathExtension(pathExtension)
            }
            number += 1
        }
        let data = editor.content.data(using: editor.encoding) ?? Data(editor.content.utf8)
        try data.write(to: file, options: .withoutOverwriting)
        return file
    }
}
