//
//  searchManager.swift
//  Code
//
//  Created by Ken Chung on 12/4/2021.
//

import Foundation
import ios_system

class TextSearchManager: ObservableObject {

    @Published var searchTerm = ""
    @Published var message = ""
    @Published var expansionStates: [String: Bool] = [:]
    @Published var results: [String: [SearchResult]] = [:]

    var executor: Executor? = nil
    private var resultCount = 0

    private var tempResponse = ""

    private(set) var isSearching = false
    /// Set if the results of the running search are no longer wanted.
    private var isRunningSearchOutdated = false
    private var nextSearch: (term: String, path: String)?

    init() {
        executor = Executor(
            root: URL(fileURLWithPath: FileManager().currentDirectoryPath),
            onStdout: { data in
                if let mes = String(data: data, encoding: .utf8) {
                    self.tempResponse += mes
                }
            },
            onStderr: { data in
                if let mes = String(data: data, encoding: .utf8) {
                    self.tempResponse += mes
                }
            },
            onRequestInput: { data in
                self.tempResponse += data
            })
    }

    /// Parses the output of `grep -n --null`, whose lines have the format `path\0number:text`.
    static func parse(_ output: String) -> [(path: String, result: SearchResult)] {
        // Scalars, because "\r\n" is a single Character
        output.unicodeScalars.split(separator: "\n").compactMap { line in
            guard let pathEnd = line.firstIndex(of: "\0"),
                let numberEnd = line[pathEnd...].firstIndex(of: ":"),
                let number = Int(String(line[line.index(after: pathEnd)..<numberEnd]))
            else { return nil }
            let text = String(line[line.index(after: numberEnd)...])
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return (String(line[..<pathEnd]), SearchResult(line_num: number, line: text))
        }
    }

    private func parseResult() {
        for (path, result) in Self.parse(tempResponse) {
            if expansionStates[path] == nil {
                expansionStates[path] = true
            }
            resultCount += 1
            results[path, default: []].append(result)
        }
        self.message =
            "\(self.resultCount) result\(self.resultCount > 1 ? "s" : "") in \(self.results.keys.count) file\(self.results.keys.count > 1 ? "s" : "")"
    }

    func removeAllResults() {
        isRunningSearchOutdated = true
        nextSearch = nil
        results.removeAll()
        message.removeAll()
    }

    /// Only the latest search shows results. It starts once the previous one has ended, because
    /// stopping `grep` while it writes can block the output of all commands.
    func search(str: String, path: String) {
        removeAllResults()
        resultCount = 0
        guard !isSearching else {
            nextSearch = (str, path)
            return
        }
        isRunningSearchOutdated = false
        // In a file, because ios_system changes some characters even in quotes
        let patternFile = FileManager.default.temporaryDirectory
            .appendingPathComponent("search-\(UUID().uuidString)")
        do {
            try Data(str.utf8).write(to: patternFile)
        } catch {
            message = error.localizedDescription
            return
        }
        isSearching = true
        executor?.dispatch(
            command:
                "grep -rin --null --exclude-dir=node_modules --exclude-dir=.git -m 1000 -f \(shellQuoted(patternFile.path)) \(shellQuoted(path))"
        ) { _ in
            try? FileManager.default.removeItem(at: patternFile)
            DispatchQueue.main.async {
                self.isSearching = false
                if !self.isRunningSearchOutdated {
                    self.parseResult()
                }
                self.tempResponse = ""
                if let (term, path) = self.nextSearch {
                    self.nextSearch = nil
                    self.search(str: term, path: path)
                }
            }
        }
    }
}
