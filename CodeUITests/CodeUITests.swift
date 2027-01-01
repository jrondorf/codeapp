//
//  CodeUITests.swift
//  CodeUITests
//
//  Created by Ken Chung on 1/2/2023.
//

import SwiftGit2
import SwiftUI
import WebKit
import XCTest

@testable import CodeUI

final class CodeUITests: XCTestCase {

    override func setUpWithError() throws {
        // Clean all UserDefaults
        UserDefaults.standard.removePersistentDomain(forName: Bundle.main.bundleIdentifier!)
    }

    //  https://github.com/thebaselab/codeapp/issues/746
    @MainActor
    func testAppendAndFocusNewEditor() throws {
        let app = MainApp()

        let editorOne = EditorInstance(view: AnyView(EmptyView()), title: "editorOne")
        let editorTwo = EditorInstance(view: AnyView(EmptyView()), title: "editorTwo")

        app.appendAndFocusNewEditor(editor: editorOne)
        app.appendAndFocusNewEditor(editor: editorTwo)

        XCTAssertEqual(app.editors.count, 1)
    }

    @MainActor
    func testAppendAndFocusNewEditor_alwaysInNewTab() throws {
        let app = MainApp()

        let editorOne = EditorInstance(view: AnyView(EmptyView()), title: "editorOne")
        let editorTwo = EditorInstance(view: AnyView(EmptyView()), title: "editorTwo")

        app.appendAndFocusNewEditor(editor: editorOne)
        app.appendAndFocusNewEditor(editor: editorTwo, alwaysInNewTab: true)

        XCTAssertEqual(app.editors.count, 2)
    }

    @MainActor
    func testAppendAndFocusNewEditor_alwaysInNewTabWithUserOption() throws {
        UserDefaults.standard.set(true, forKey: "alwaysOpenInNewTab")

        let app = MainApp()

        let editorOne = EditorInstance(view: AnyView(EmptyView()), title: "editorOne")
        let editorTwo = EditorInstance(view: AnyView(EmptyView()), title: "editorTwo")

        app.appendAndFocusNewEditor(editor: editorOne)
        app.appendAndFocusNewEditor(editor: editorTwo)

        XCTAssertEqual(app.editors.count, 2)

        UserDefaults.standard.removeObject(forKey: "alwaysOpenInNewTab")
    }

    func testParseRemoteURL_userExtension() throws {
        let url = URL(string: "git@github.com:thebaselab/codeapp.git")!
        let parsed = LocalGitCredentialsHelper.parseRemoteURL(url: url)

        XCTAssertNotNil(parsed)
        XCTAssertEqual(parsed!.host, "github.com")
        XCTAssertEqual(parsed!.scheme, "ssh")
        XCTAssertEqual(parsed!.path, "/thebaselab/codeapp.git")
    }

    func testParseRemoteURL_noUserExtension() throws {
        let url = URL(string: "git@github.com:/codeapp.git")!
        let parsed = LocalGitCredentialsHelper.parseRemoteURL(url: url)

        XCTAssertNotNil(parsed)
        XCTAssertEqual(parsed!.host, "github.com")
        XCTAssertEqual(parsed!.scheme, "ssh")
        XCTAssertEqual(parsed!.path, "/codeapp.git")
    }

    func testNormalizeRemoteURL_bareIPWithPort() throws {
        let urlString = "192.1.1.1:3000/repo.git"
        let normalized = LocalGitCredentialsHelper.normalizeRemoteURL(urlString)

        XCTAssertEqual(normalized, "http://192.1.1.1:3000/repo.git")
        XCTAssertNotNil(URL(string: normalized))
        XCTAssertEqual(URL(string: normalized)!.host, "192.1.1.1")
        XCTAssertEqual(URL(string: normalized)!.port, 3000)
    }

    func testNormalizeRemoteURL_hostnameWithPort() throws {
        let urlString = "forgejo.local:3000/user/repo.git"
        let normalized = LocalGitCredentialsHelper.normalizeRemoteURL(urlString)

        XCTAssertEqual(normalized, "http://forgejo.local:3000/user/repo.git")
        XCTAssertNotNil(URL(string: normalized))
        XCTAssertEqual(URL(string: normalized)!.host, "forgejo.local")
        XCTAssertEqual(URL(string: normalized)!.port, 3000)
    }

    func testNormalizeRemoteURL_scpLikeSyntax() throws {
        let urlString = "git@github.com:user/repo.git"
        let normalized = LocalGitCredentialsHelper.normalizeRemoteURL(urlString)

        // Should not be modified - let parseRemoteURL handle it
        XCTAssertEqual(normalized, urlString)
    }

    func testNormalizeRemoteURL_fullyQualifiedHTTPS() throws {
        let urlString = "https://github.com/user/repo.git"
        let normalized = LocalGitCredentialsHelper.normalizeRemoteURL(urlString)

        // Should not be modified - already valid
        XCTAssertEqual(normalized, urlString)
    }

    func testNormalizeRemoteURL_fullyQualifiedHTTP() throws {
        let urlString = "http://192.1.1.1:3000/repo.git"
        let normalized = LocalGitCredentialsHelper.normalizeRemoteURL(urlString)

        // Should not be modified - already valid
        XCTAssertEqual(normalized, urlString)
    }
}

final class EditorOptionsTests: XCTestCase {

    func testRulerColumns() throws {
        var options = EditorOptions()
        XCTAssertEqual(options.rulerColumns, [])

        options.rulers = "80, 120"
        XCTAssertEqual(options.rulerColumns, [80, 120])

        options.rulers = "0,abc,,100]}); 99999999999999999999"
        XCTAssertEqual(options.rulerColumns, [100])
    }

    func testDecodesOptionsSavedByOlderVersions() throws {
        let saved = try JSONEncoder().encode(EditorOptions())
        var dictionary = try XCTUnwrap(
            JSONSerialization.jsonObject(with: saved) as? [String: Any])
        dictionary["indentation"] = nil
        dictionary["acceptSuggestionOnEnter"] = nil
        dictionary["rulers"] = nil

        let options = try JSONDecoder().decode(
            EditorOptions.self, from: JSONSerialization.data(withJSONObject: dictionary))

        XCTAssertNil(options.indentation)
        XCTAssertEqual(options.fontSize, EditorOptions().fontSize)
    }
}

final class NewFileTemplateTests: XCTestCase {

    func testTemplateFileName() throws {
        XCTAssertEqual(
            NewFileView.templateFileName(typedName: "", defaultName: "default.py"), "default.py")
        XCTAssertEqual(
            NewFileView.templateFileName(typedName: "server", defaultName: "default.py"),
            "server.py")
        XCTAssertEqual(
            NewFileView.templateFileName(typedName: "server.pyw", defaultName: "default.py"),
            "server.pyw")
    }
}

final class ThemeImportTests: XCTestCase {

    func testNormalizesThemeWithCommentsAndMissingFields() throws {
        let json = """
            {
                // A comment
                "colors": {
                    "editor.background": "#000000",
                    "sideBar.background": "#111111",
                    "focusBorder": null,
                },
                "tokenColors": [{"scope": "comment", "settings": {"foreground": "#888888"}},],
            }
            """
        let theme = try ThemeManager.normalizedTheme(
            from: Data(json.utf8), fallbackName: "Pitch Black")
        let colors = try XCTUnwrap(theme["colors"] as? [String: String])

        XCTAssertEqual(theme["name"] as? String, "Pitch Black")
        XCTAssertEqual(theme["type"] as? String, "dark")
        XCTAssertEqual(colors["sideBar.background"], "#111111")
        XCTAssertEqual(colors["statusBar.background"], "#000000")
        XCTAssertNil(colors["focusBorder"])
    }

    func testDetectsLightTheme() throws {
        let json = ##"{"colors": {"editor.background": "#FAFAFA"}, "tokenColors": []}"##
        let theme = try ThemeManager.normalizedTheme(from: Data(json.utf8), fallbackName: "Paper")

        XCTAssertEqual(theme["type"] as? String, "light")
    }

    func testRejectsOtherFiles() throws {
        for json in ["", "[]", #"{"name": "package"}"#, #"{"colors": {}, "tokenColors": []}"#] {
            XCTAssertThrowsError(
                try ThemeManager.normalizedTheme(from: Data(json.utf8), fallbackName: ""))
        }
    }
}

final class MarkdownLocalImagesTests: XCTestCase {

    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(
            at: directory.appendingPathComponent("my images"), withIntermediateDirectories: true)
        try Data("image".utf8).write(to: directory.appendingPathComponent("my images/a.png"))
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: directory)
    }

    private func embed(_ markdown: String) -> String {
        MarkdownLocalImages.embed(
            in: markdown, relativeTo: directory.appendingPathComponent("README.md"))
    }

    func testEmbedsLocalImages() throws {
        let dataURL = "data:image/png;base64,\(Data("image".utf8).base64EncodedString())"

        XCTAssertEqual(embed("![a](my%20images/a.png)"), "![a](\(dataURL))")
        XCTAssertEqual(
            embed("x ![a](<my images/a.png> \"title\") ![b](./my%20images/a.png) y"),
            "x ![a](\(dataURL) \"title\") ![b](\(dataURL)) y")
    }

    func testLeavesEverythingElseAlone() throws {
        for markdown in [
            "![a](https://example.com/a.png)", "![a](missing.png)", "[a](my%20images/a.png)",
            "![a](README.md)", "no images", "`![a](my%20images/a.png)`",
            "```\n![a](my%20images/a.png)\n```",
        ] {
            XCTAssertEqual(embed(markdown), markdown)
        }
    }
}

final class NpmScriptParsingTests: XCTestCase {

    func testSplitScriptLineKeepsOperatorsAndQuotedText() {
        let commands = splitScriptLine(
            "rm -rf dist && NODE_ENV=production nuxt build || echo 'a && b'; echo done")

        XCTAssertEqual(
            commands.map(\.1),
            [
                "rm -rf dist", "NODE_ENV=production nuxt build", "echo 'a && b'", "echo done",
            ])
        XCTAssertNil(commands[0].0)
        XCTAssertEqual(commands[1].0, .and)
        XCTAssertEqual(commands[2].0, .or)
        XCTAssertEqual(commands[3].0, .sequence)
    }

    func testSplitScriptLineDoesNotTreatRedirectAsAnd() {
        XCTAssertEqual(splitScriptLine("tsc 2>&1").map(\.1), ["tsc 2>&1"])
    }

    func testTokenizeCommandHandlesQuotesAndEscapes() {
        let words = tokenizeCommand(#"vite --host "0.0.0.0" --base 'my dir' a\ b"#)
        XCTAssertEqual(
            words.map(\.value), ["vite", "--host", "0.0.0.0", "--base", "my dir", "a b"])
        XCTAssertFalse(words.contains(where: \.needsShell))
    }

    func testNativeProgramsAreNotNodeScripts() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        func isNodeScript(_ name: String, _ content: Data) throws -> Bool {
            let url = directory.appendingPathComponent(name)
            try content.write(to: url)
            return CodeUI.isNodeScript(url)
        }

        XCTAssertTrue(try isNodeScript("a", Data("#!/usr/bin/env node\nrun()".utf8)))
        XCTAssertTrue(try isNodeScript("b", Data("#!/usr/bin/env -S node --no-warnings".utf8)))
        XCTAssertTrue(try isNodeScript("c.js", Data("run()".utf8)))
        XCTAssertFalse(try isNodeScript("d", Data("#!/bin/sh\nnode a.js".utf8)))
        XCTAssertFalse(try isNodeScript("e", Data("This file is required".utf8)))
        XCTAssertFalse(try isNodeScript("f", Data([0xcf, 0xfa, 0xed, 0xfe, 0x0c, 0, 0, 0x01])))
        XCTAssertFalse(CodeUI.isNodeScript(directory.appendingPathComponent("missing")))
    }

    func testTokenizeCommandFlagsShellSyntax() {
        XCTAssertTrue(tokenizeCommand("eslint src/**/*.ts")[1].needsShell)
        XCTAssertTrue(tokenizeCommand(#"vite --port "$PORT""#)[2].needsShell)
        XCTAssertTrue(tokenizeCommand("tsc > build.log")[1].needsShell)
        XCTAssertFalse(tokenizeCommand("echo 'a|b'")[1].needsShell)
    }

    func testEnvironmentAssignment() {
        XCTAssertEqual(environmentAssignment("NODE_ENV=production")?.name, "NODE_ENV")
        XCTAssertEqual(environmentAssignment("NODE_ENV=production")?.value, "production")
        XCTAssertNil(environmentAssignment("--port=3000"))
        XCTAssertNil(environmentAssignment("=value"))
        XCTAssertNil(environmentAssignment("1VAR=value"))
    }

    func testShellQuoted() {
        XCTAssertEqual(shellQuoted("--port"), "--port")
        XCTAssertEqual(shellQuoted("my host"), "'my host'")
        XCTAssertEqual(shellQuoted("it's"), #"'it'\''s'"#)
    }
}

final class LSPFrameAdaptorTests: XCTestCase {

    private func frame(_ message: String) -> String {
        "Content-Length: \(message.utf8.count)\r\n\r\n\(message)"
    }

    /// Returns the messages sent after receiving each of the pieces.
    private func receive(_ pieces: [String]) -> [[String]] {
        let adaptor = LSPFrameAdaptor()
        var messages: [String] = []
        adaptor.onSendToWebSocket = { messages.append($0) }
        return pieces.map { piece in
            messages = []
            adaptor.receiveStdout(data: piece)
            return messages
        }
    }

    /// Covers log lines around messages, another header field, and lengths that count bytes.
    func testMessagesSplitAtAnyPoint() {
        let messages = [
            #"{"id":1,"result":{"text":"a {b} c"}}"#,
            #"{"id":2,"result":"\#u{e9}\#u{20ac}\#u{1f600}"}"#,
            #"[{"id":3},{"id":4}]"#,
            #"{"id":5,"result":"Content-Length: 3\r\n"}"#,
        ]
        let stream =
            "Starting {server}\n" + frame(messages[0])
            + "Content-Length: \(messages[1].utf8.count)\r\nContent-Type: application/vscode-jsonrpc; charset=utf-8\r\n\r\n"
            + messages[1] + frame(messages[2]) + "done\r\n\r\n" + frame(messages[3])
        // Splitting by scalars also separates "\r" from "\n", which form a single Character
        let scalars = stream.unicodeScalars

        XCTAssertEqual(receive([stream]), [messages])
        XCTAssertEqual(receive(scalars.map { String($0) }).flatMap { $0 }, messages)
        for index in scalars.indices {
            let pieces = [String(scalars[..<index]), String(scalars[index...])]
            XCTAssertEqual(receive(pieces).flatMap { $0 }, messages, "split: \(pieces)")
        }
    }

    func testMessageIsSentOnceComplete() {
        let message = #"{"text":"\#u{20ac}"}"#
        let framed = frame(message)
        XCTAssertEqual(
            receive([String(framed.dropLast()), "}" + frame("{}"), "log\n", frame("[]")]),
            [[], [message, "{}"], [], ["[]"]])
    }

    func testInvalidLengthIsSkipped() {
        for value in ["", "abc", "-5", "99999999999999999999", "5\nlog"] {
            XCTAssertEqual(
                receive(["Content-Length: \(value)\r\n\r\n{}" + frame("[1]")]), [["[1]"]], value)
        }
        // A header directly after an unfinished one
        XCTAssertEqual(receive(["Content-Length: 12" + frame("[1]")]), [["[1]"]])
    }
}

/// Runs Node in the app extension, the same way the `node` and `npm` commands do.
final class NodeExtensionTests: XCTestCase {

    /// A running command whose output can be read before it ends.
    private class NodeCommand {
        private let input = Pipe()
        private let stdinFile: UnsafeMutablePointer<FILE>
        private let stdoutFile: UnsafeMutablePointer<FILE>
        private var task: Task<Int32, Error>!

        convenience init(_ script: String) throws {
            try self.init(arguments: ["-e", script])
        }

        init(arguments: [String]) throws {
            // Keep the write end open: a closed stdin would make its reader fire continuously.
            let stdinFile = try XCTUnwrap(
                fdopen(dup(input.fileHandleForReading.fileDescriptor), "r"))
            let stdoutFile = try XCTUnwrap(tmpfile())
            setvbuf(stdoutFile, nil, _IONBF, 0)
            self.stdinFile = stdinFile
            self.stdoutFile = stdoutFile
            // Captures `self`, which keeps the files open until the command ends
            task = Task {
                try await AppExtensionService.shared.call(
                    args: ["node"] + arguments,
                    t_stdin: self.stdinFile, t_stdout: self.stdoutFile)
            }
        }

        deinit {
            fclose(stdinFile)
            fclose(stdoutFile)
        }

        var output: String {
            var info = stat()
            fstat(fileno(stdoutFile), &info)
            var buffer = [UInt8](repeating: 0, count: Int(info.st_size))
            let count = pread(fileno(stdoutFile), &buffer, buffer.count, 0)
            return String(decoding: buffer.prefix(max(count, 0)), as: UTF8.self)
        }

        func write(_ text: String) {
            input.fileHandleForWriting.write(Data(text.utf8))
        }

        func waitForOutput(_ text: String) async throws {
            for _ in 0..<1200 {
                if output.contains(text) { return }
                try await Task.sleep(nanoseconds: 100_000_000)
            }
            XCTFail("No '\(text)' in: \(output)")
        }

        func waitUntilExit() async throws -> (exitCode: Int32, output: String) {
            let exitCode = try await task.value
            print("node output: \(output.prefix(200))")
            return (exitCode, output)
        }
    }

    /// Prints everything it receives on stdin once that contains "finish", then exits with code 5.
    private let waitForFinishScript = """
        let received = ''
        const timeout = setTimeout(() => process.stdin.unref(), 60000)
        process.stdin.on('data', (data) => {
          received += data
          if (!received.includes('finish')) return
          console.log('received ' + JSON.stringify(received.trim()))
          process.exitCode = 5
          clearTimeout(timeout)
          process.stdin.unref()
        })
        console.log('first-started')
        """

    private func runNode(_ script: String) async throws -> (exitCode: Int32, output: String) {
        try await NodeCommand(script).waitUntilExit()
    }

    /// Sends the request that the language client in the editor's web view sends.
    /// Node stands in for the language servers, which are not part of the simulator build.
    private func requestLanguageServer(_ script: String) async throws -> URLSessionWebSocketTask {
        let url = URL(string: "ws://127.0.0.1:\(AppExtensionService.PORT)/websocket")!
        let task = URLSession.shared.webSocketTask(with: url)
        task.resume()
        let frame = ExecutionRequestFrame(
            args: ["node", "-e", script], redirectStderr: false, isLanguageService: true)
        try await task.send(.string(frame.stringRepresentation))
        return task
    }

    /// Repeats the request until the server answers, like the editor does over time.
    private func startLanguageServer(name: String) async throws -> URLSessionWebSocketTask {
        let script = """
            const message = JSON.stringify({ name: '\(name)' })
            process.stdout.write('Content-Length: ' + message.length + '\\r\\n\\r\\n' + message)
            setTimeout(() => {}, 60000)
            """
        var lastError: Error = URLError(.unknown)
        for _ in 0..<240 {
            do {
                let task = try await requestLanguageServer(script)
                guard case .string(let message) = try await task.receive() else {
                    throw URLError(.badServerResponse)
                }
                XCTAssertTrue(message.contains(name), message)
                return task
            } catch {
                lastError = error
                try await Task.sleep(nanoseconds: 250_000_000)
            }
        }
        throw lastError
    }

    private func assertDisconnected(_ languageServer: URLSessionWebSocketTask) async {
        do {
            let message = try await languageServer.receive()
            XCTFail("Still connected, received \(message)")
        } catch {
            // The process of the language server has ended
        }
    }

    func testNodeRejectsSecondCommandWhileRunning() async throws {
        let first = try NodeCommand(waitForFinishScript)
        try await first.waitForOutput("first-started")

        let second = try await runNode("console.log('second-ran')")
        XCTAssertNotEqual(second.exitCode, 0)
        XCTAssertTrue(second.output.contains("extension service busy"), second.output)
        XCTAssertFalse(second.output.contains("second-ran"), second.output)

        // A language server is rejected as well
        let languageServer = try await requestLanguageServer("")
        await assertDisconnected(languageServer)
        XCTAssertEqual(
            languageServer.closeCode.rawValue, ExtensionServiceReply.busyCloseCode)

        first.write("finish")
        let result = try await first.waitUntilExit()
        XCTAssertEqual(result.exitCode, 5)
        // Nothing of the rejected requests was written to stdin
        XCTAssertTrue(result.output.contains(#"received "finish""#), result.output)
    }

    func testNodeCanBeInterruptedAfterRejectingACommand() async throws {
        let first = try NodeCommand(waitForFinishScript)
        try await first.waitForOutput("first-started")
        let second = try await runNode("console.log('second-ran')")
        XCTAssertNotEqual(second.exitCode, 0)

        AppExtensionService.shared.terminate()
        let result = try await first.waitUntilExit()
        XCTAssertFalse(result.output.contains("received"), result.output)

        let third = try await runNode("console.log('third-ok')")
        XCTAssertEqual(third.exitCode, 0)
        XCTAssertTrue(third.output.contains("third-ok"), third.output)
    }

    /// The process of a finished command stays for about a second to deliver the remaining output.
    func testNodeRetriesCommandWhileExtensionExits() async throws {
        let first = try NodeCommand("console.log('first-ok')")
        try await first.waitForOutput("first-ok")
        try await Task.sleep(nanoseconds: 500_000_000)

        let second = try await runNode("console.log('second-ok')")
        XCTAssertEqual(second.exitCode, 0)
        XCTAssertTrue(second.output.contains("second-ok"), second.output)

        let result = try await first.waitUntilExit()
        XCTAssertEqual(result.exitCode, 0)
    }

    func testCommandReplacesLanguageServer() async throws {
        let languageServer = try await startLanguageServer(name: "python")

        let command = try await runNode("console.log('command-ok')")
        XCTAssertEqual(command.exitCode, 0)
        XCTAssertTrue(command.output.contains("command-ok"), command.output)
        await assertDisconnected(languageServer)
    }

    /// The editor can connect to another language server without closing its previous connection.
    func testLanguageServerReplacesLanguageServer() async throws {
        let python = try await startLanguageServer(name: "python")
        let other = try await startLanguageServer(name: "other")
        await assertDisconnected(python)
        other.cancel(with: .normalClosure, reason: nil)
    }

    /// The extension exits after each command, so this also covers its relaunch.
    func testNodeRunsConsecutiveCommands() async throws {
        let first = try await runNode("console.log('node-ok ' + process.version)")
        XCTAssertEqual(first.exitCode, 0)
        XCTAssertTrue(first.output.contains("node-ok v24."), first.output)

        let second = try await runNode("console.log('second-ok'); process.exitCode = 3")
        XCTAssertEqual(second.exitCode, 3)
        XCTAssertTrue(second.output.contains("second-ok"), second.output)
    }

    private func runNpm(_ arguments: String..., in directory: URL) async throws -> (
        exitCode: Int32, output: String
    ) {
        try await NodeCommand(
            arguments: ["--optimize-for-size", Resources.npmCLI.path] + arguments
                + ["--prefix", directory.path, "--no-audit", "--no-fund"]
        ).waitUntilExit()
    }

    private func makePackageDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(
            at: directory.appendingPathComponent("local"), withIntermediateDirectories: true)
        try "{}".write(
            to: directory.appendingPathComponent("package.json"), atomically: true, encoding: .utf8)
        try #"{ "name": "local-package", "version": "1.2.3" }"#.write(
            to: directory.appendingPathComponent("local/package.json"), atomically: true,
            encoding: .utf8)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return directory
    }

    /// Works without a network connection.
    func testNpmInstallsLocalPackage() async throws {
        let directory = try makePackageDirectory()
        let installed = directory.appendingPathComponent("node_modules/local-package/package.json")

        let install = try await runNpm(
            "install", directory.appendingPathComponent("local").path, "--install-links",
            in: directory)
        XCTAssertEqual(install.exitCode, 0, install.output)
        XCTAssertTrue(install.output.contains("added 1 package"), install.output)
        XCTAssertTrue(FileManager.default.fileExists(atPath: installed.path))

        let uninstall = try await runNpm("uninstall", "local-package", in: directory)
        XCTAssertEqual(uninstall.exitCode, 0, uninstall.output)
        XCTAssertFalse(FileManager.default.fileExists(atPath: installed.path))
    }

    /// The process must not exit before it has delivered the error and the exit code.
    /// iOS can't run the scripts of packages. This used to end the installation with an error.
    func testNpmInstallsPackageWithInstallScript() async throws {
        let directory = try makePackageDirectory()
        try #"{ "name": "native", "version": "1.0.0", "scripts": { "postinstall": "exit 1" } }"#
            .write(
                to: directory.appendingPathComponent("local/package.json"), atomically: true,
                encoding: .utf8)
        let result = try await runNpm(
            "install", directory.appendingPathComponent("local").path, "--install-links",
            in: directory)

        XCTAssertEqual(result.exitCode, 0, result.output)
        XCTAssertTrue(
            result.output.contains(#"native@1.0.0: skipped "postinstall""#), result.output)
        XCTAssertTrue(
            FileManager.default.fileExists(
                atPath: directory.appendingPathComponent("node_modules/native/package.json").path))
    }

    func testNpmReportsFailure() async throws {
        let directory = try makePackageDirectory()
        let result = try await runNpm(
            "install", directory.appendingPathComponent("missing").path, "--install-links",
            in: directory)
        XCTAssertNotEqual(result.exitCode, 0)
        XCTAssertTrue(result.output.contains("ENOENT"), result.output)
    }

    func testNpmInstallsFromRegistry() async throws {
        let registry = URL(string: "https://registry.npmjs.org/is-odd")!
        do {
            _ = try await URLSession.shared.data(from: registry)
        } catch {
            throw XCTSkip("The npm registry is not reachable: \(error)")
        }

        let directory = try makePackageDirectory()
        let install = try await runNpm("install", "is-odd@3.0.1", in: directory)
        XCTAssertEqual(install.exitCode, 0, install.output)

        let module = directory.appendingPathComponent("node_modules/is-odd").path
        let result = try await runNode("console.log('is-odd ' + require('\(module)')(3))")
        XCTAssertTrue(result.output.contains("is-odd true"), result.output)
    }

    /// The system occasionally does not report that the process of the extension has ended.
    func testNodeRecoversWhenProcessEndIsNotReported() async throws {
        let first = try await runNode("console.log('first-ok')")
        XCTAssertEqual(first.exitCode, 0)

        // The next command runs in the process that is launched after the first one
        let second = try NodeCommand(waitForFinishScript)
        try await second.waitForOutput("first-started")
        try XCTUnwrap(AppExtensionService.shared.currentLaunch).ignoresInterruption = true
        second.write("finish")
        let secondResult = try await second.waitUntilExit()
        XCTAssertEqual(secondResult.exitCode, 5)

        let third = try await runNode("console.log('third-ok')")
        XCTAssertEqual(third.exitCode, 0)
        XCTAssertTrue(third.output.contains("third-ok"), third.output)
    }

    /// The connection closes when the command ends, which must not drop or reorder its output.
    func testNodeDeliversAllOutput() async throws {
        let count = 20000
        let result = try await runNode(
            "for (let i = 0; i < \(count); i++) console.log('line ' + i)")
        XCTAssertEqual(result.exitCode, 0)

        let lines = result.output.split(whereSeparator: \.isNewline)
        XCTAssertEqual(lines.count, count)
        let mismatch = lines.enumerated().first { $0.element != "line \($0.offset)" }
        XCTAssertNil(mismatch)
    }

    /// Characters of 2, 3 and 4 bytes, far more than a pipe holds, so that reads end inside them.
    func testNodeDeliversAllMultiByteOutput() async throws {
        let count = 20000
        let result = try await runNode(
            #"""
            let text = '';
            for (let i = 0; i < \#(count); i++) text += '\u00e9\u20ac\u{1f600} ' + i + '\n';
            process.stdout.write(text);
            """#)
        XCTAssertEqual(result.exitCode, 0)
        XCTAssertGreaterThan(result.output.utf8.count, 4 * 65536)

        let lines = result.output.split(whereSeparator: \.isNewline)
        XCTAssertEqual(lines.count, count)
        let mismatch = lines.enumerated().first {
            $0.element != "\u{e9}\u{20ac}\u{1f600} \($0.offset)"
        }
        XCTAssertNil(mismatch)
    }

    /// Writes each byte on its own, so that every character is certain to be split between reads.
    /// Invalid bytes and a character left incomplete at the end must not drop the text around them.
    func testNodeDeliversSplitAndInvalidCharacters() async throws {
        let result = try await runNode(
            #"""
            const bytes = [...Buffer.from('a\u00e9\u20ac\u{1f600}b'), 0xff, 0x63, 0xe2, 0x82];
            const writeNext = () => {
                process.stdout.write(Buffer.from([bytes.shift()]));
                if (bytes.length > 0) setTimeout(writeNext, 50);
            };
            writeNext();
            """#)
        XCTAssertEqual(result.exitCode, 0)
        XCTAssertEqual(result.output, "a\u{e9}\u{20ac}\u{1f600}b\u{fffd}c\u{fffd}")
    }
}

final class UnsavedTextTests: XCTestCase {

    private var directory: URL!

    override func setUpWithError() throws {
        UserDefaults.standard.removePersistentDomain(forName: Bundle.main.bundleIdentifier!)
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { [directory] in
            try? FileManager.default.removeItem(at: directory!)
        }
    }

    @MainActor
    private func openEditor(
        in app: MainApp, url: URL, content: String, isSaved: Bool = true
    ) -> TextEditorInstance {
        let editor = TextEditorInstance(editor: app.monacoInstance, url: url, content: content)
        editor.currentVersionId = isSaved ? 1 : 2
        app.appendAndFocusNewEditor(editor: editor, alwaysInNewTab: true)
        return editor
    }

    /// Waits for the welcome page, which would become the active editor later on.
    @MainActor
    private func makeApp() async throws -> MainApp {
        let app = MainApp()
        for _ in 0..<600 where app.editors.isEmpty {
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertFalse(app.editors.isEmpty)
        return app
    }

    /// The second URL of each pair was reported by Monaco after it was given the first one.
    @MainActor
    func testEditorMatchesURIReportedByMonaco() throws {
        let app = MainApp()
        let pairs = [
            (
                "file:///private/var/my%20folder/caf%C3%A9%20(1)+x&y=%5Bz%5D.txt",
                "file:///private/var/my%20folder/caf%C3%A9%20%281%29%2Bx%26y%3D%5Bz%5D.txt"
            ),
            (
                "file:///private/var/it's%20a%25b%23c@d,e.txt",
                "file:///private/var/it%27s%20a%25b%23c%40d%2Ce.txt"
            ),
            ("file:///private/var/UPPER.TXT", "file:///private/var/UPPER.TXT"),
            ("sftp://10.0.0.1//home/u/%C3%A9.txt", "sftp://10.0.0.1//home/u/%C3%A9.txt"),
            ("sftp://My-Host:2222/home/A.txt", "sftp://my-host:2222/home/A.txt"),
        ]
        for (url, uri) in pairs {
            let editor = TextEditorInstance(
                editor: app.monacoInstance, url: try XCTUnwrap(URL(string: url)), content: "")
            XCTAssertTrue(editor.matches(monacoURI: uri), url)
            XCTAssertFalse(editor.matches(monacoURI: uri + "x"), url)
            XCTAssertFalse(
                editor.matches(
                    monacoURI: uri.replacingOccurrences(of: ".txt", with: ".TXT")
                        .replacingOccurrences(of: "UPPER.TXT", with: "upper.txt")), url)
        }
    }

    @MainActor
    func testLateChangeDoesNotEndUpInTheActiveEditor() throws {
        let app = MainApp()
        let first = openEditor(in: app, url: URL(string: "file:///a%20(1).txt")!, content: "first")
        let second = openEditor(in: app, url: URL(string: "file:///b.txt")!, content: "second")
        XCTAssertTrue(app.activeEditor === second)

        app.editorImplementation(
            contentDidChangeForModelURL: "file:///a%20%281%29.txt", content: "first, changed",
            versionID: 2)
        XCTAssertEqual(first.content, "first, changed")
        XCTAssertFalse(first.isSaved)
        XCTAssertEqual(second.content, "second")
        XCTAssertTrue(second.isSaved)

        app.closeEditor(editor: first, force: true)
        app.editorImplementation(
            contentDidChangeForModelURL: "file:///a%20%281%29.txt", content: "first", versionID: 3)
        XCTAssertEqual(second.content, "second")
        XCTAssertTrue(second.isSaved)
    }

    @MainActor
    func testFileIsSavedAfterItWasOpenedWithAnotherEncoding() async throws {
        let app = try await makeApp()
        let url = directory.appendingPathComponent("a.txt")
        try Data([0xe9]).write(to: url)
        let editor = openEditor(in: app, url: url, content: "?", isSaved: false)

        app.reloadCurrentFileWithEncoding(encoding: .isoLatin1)
        for _ in 0..<600 where !editor.isSaved {
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertTrue(editor.isSaved)
        XCTAssertEqual(editor.content, "\u{e9}")
        XCTAssertEqual(editor.encoding, .isoLatin1)
    }

    @MainActor
    func testSavingWithAnotherEncoding() async throws {
        let app = try await makeApp()
        let url = directory.appendingPathComponent("a.txt")
        try "\u{e9}".write(to: url, atomically: false, encoding: .utf8)
        let editor = openEditor(in: app, url: url, content: "\u{e9}")

        await app.saveCurrentFileWithEncoding(encoding: .isoLatin1)
        XCTAssertEqual(try Data(contentsOf: url), Data([0xe9]))
        XCTAssertEqual(editor.encoding, .isoLatin1)

        editor.content = "\u{1f600}"
        await app.saveCurrentFileWithEncoding(encoding: .ascii)
        XCTAssertEqual(try Data(contentsOf: url), Data([0xe9]))
        XCTAssertEqual(editor.encoding, .isoLatin1)
    }

    /// Waits longer than auto save does.
    private func waitForAutoSave() async throws {
        try await Task.sleep(for: .seconds(3))
    }

    @MainActor
    func testAutoSave() async throws {
        let app = try await makeApp()
        let names = ["a.txt", "b.txt", "deleted.txt", "closed.txt", "conflict.txt"]
        var editors = [TextEditorInstance]()
        for name in names {
            let url = directory.appendingPathComponent(name)
            try "old".write(to: url, atomically: false, encoding: .utf8)
            editors.append(openEditor(in: app, url: url, content: "old"))
        }
        func change(to text: String, version: Int) {
            for editor in editors where app.editors.contains(editor) {
                app.editorImplementation(
                    contentDidChangeForModelURL: editor.url.absoluteString, content: text,
                    versionID: version)
            }
        }
        func content(_ index: Int) -> String? {
            try? String(contentsOf: editors[index].url, encoding: .utf8)
        }

        // It is off by default
        XCTAssertFalse(app.autoSaveEnabled)
        change(to: "1", version: 2)
        try await waitForAutoSave()
        XCTAssertEqual(content(0), "old")

        app.autoSaveEnabled = true
        defer { app.autoSaveEnabled = false }
        editors[4].lastSavedDate = .distantPast
        change(to: "2", version: 3)
        try FileManager.default.removeItem(at: editors[2].url)
        app.closeEditor(editor: editors[3], force: true)
        for _ in 0..<600
        where content(0) != "2" || content(1) != "2" || !editors[4].isAutoSavePaused {
            try await Task.sleep(for: .milliseconds(100))
        }
        // Also for the files that must not be saved
        try await waitForAutoSave()
        // All files are saved, not only the one that changed last
        XCTAssertEqual(content(0), "2")
        XCTAssertEqual(content(1), "2")
        XCTAssertTrue(editors[0].isSaved && editors[1].isSaved)
        XCTAssertNil(content(2))
        XCTAssertEqual(content(3), "old")
        XCTAssertEqual(content(4), "old")

        // The user is only told once about a change by another app
        XCTAssertTrue(editors[4].isAutoSavePaused)
        XCTAssertFalse(editors[0].isAutoSavePaused)
    }

    @MainActor
    func testNewFolderCanBeNamed() async throws {
        let app = try await makeApp()
        try await app.createFolder(at: directory)
        try await app.createFolder(at: directory)
        let newFolder = try XCTUnwrap(app.newFolderToRename)
        var isDirectory: ObjCBool = false
        XCTAssertTrue(
            FileManager.default.fileExists(atPath: newFolder.path, isDirectory: &isDirectory))
        XCTAssertTrue(isDirectory.boolValue)
        XCTAssertEqual(
            try FileManager.default.contentsOfDirectory(atPath: directory.path).count, 2)
        // But not anymore if it shows up much later
        try await Task.sleep(for: .seconds(4))
        XCTAssertNil(app.newFolderToRename)
    }

    @MainActor
    func testEditorsStayOpenUntilTheUserConfirms() async throws {
        let app = try await makeApp()
        _ = openEditor(in: app, url: URL(string: "file:///saved.txt")!, content: "")
        let canClose = await app.confirmClosingAllEditors()
        XCTAssertTrue(canClose)

        _ = openEditor(in: app, url: URL(string: "file:///new.txt")!, content: "", isSaved: false)
        let editorCount = app.editors.count
        app.alertManager.isShowingAlert = false
        app.confirmAndLoadFolder(url: directory)
        for _ in 0..<600 where !app.alertManager.isShowingAlert {
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertTrue(app.alertManager.isShowingAlert)
        XCTAssertEqual(app.editors.count, editorCount)

        // An alert that takes the place of the question counts as "Cancel"
        app.alertManager.showAlert(title: "", content: AnyView(EmptyView()))
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertEqual(app.editors.count, editorCount)
    }

    @MainActor
    func testSavingAndRenaming() async throws {
        let app = try await makeApp()
        let url = directory.appendingPathComponent("a.txt")
        try "old".write(to: url, atomically: false, encoding: .utf8)
        let editor = openEditor(in: app, url: url, content: "new", isSaved: false)

        await app.saveCurrentFile()
        XCTAssertTrue(editor.isSaved)
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "new")

        editor.currentVersionId = 7
        try await app.renameFile(url: url, name: "b (1).txt")
        XCTAssertEqual(editor.url, directory.appendingPathComponent("b (1).txt"))
        XCTAssertFalse(editor.isSaved)
        await app.saveCurrentFile()
        XCTAssertTrue(editor.isSaved)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    func testURLAfterMoving() throws {
        func url(_ file: String, afterMoving source: String, to destination: String) throws
            -> String?
        {
            let editor = EditorInstanceWithURL(
                view: AnyView(EmptyView()), title: "", url: try XCTUnwrap(URL(string: file)))
            return editor.url(
                afterMoving: try XCTUnwrap(URL(string: source)),
                to: try XCTUnwrap(URL(string: destination)))?.absoluteString
        }
        XCTAssertEqual(
            try url("file:///a/b.txt", afterMoving: "file:///a/b.txt", to: "file:///c.txt"),
            "file:///c.txt")
        XCTAssertEqual(
            try url("file:///a/b/c%20d.txt", afterMoving: "file:///a/", to: "file:///e%25/"),
            "file:///e%25/b/c%20d.txt")
        XCTAssertEqual(
            try url("sftp://h:2//a/b.txt", afterMoving: "sftp://h:2//a", to: "sftp://h:2//c"),
            "sftp://h:2//c/b.txt")
        XCTAssertNil(try url("file:///ab/c.txt", afterMoving: "file:///a", to: "file:///d"))
        XCTAssertNil(try url("sftp://h/a.txt", afterMoving: "sftp://i/a.txt", to: "sftp://i/b"))
    }

    @MainActor
    func testEditorsFollowMovedFolder() async throws {
        let app = try await makeApp()
        let folder = directory.appendingPathComponent("folder", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("a.txt")
        try "old".write(to: url, atomically: false, encoding: .utf8)
        let image = EditorInstanceWithURL(
            view: AnyView(EmptyView()), title: "Preview: b.png",
            url: folder.appendingPathComponent("b.png"))
        app.appendAndFocusNewEditor(editor: image, alwaysInNewTab: true)
        let editor = openEditor(in: app, url: url, content: "new", isSaved: false)

        try await app.renameFile(url: folder, name: "it's new")
        let renamedFolder = directory.appendingPathComponent("it's new", isDirectory: true)
        XCTAssertEqual(editor.url.path, renamedFolder.appendingPathComponent("a.txt").path)
        XCTAssertEqual(image.url.path, renamedFolder.appendingPathComponent("b.png").path)
        XCTAssertEqual(image.title, "Preview: b.png")

        app.moveFile(fromUrl: editor.url, toUrl: directory.appendingPathComponent("a.txt"))
        for _ in 0..<600 where editor.url.path.hasPrefix(renamedFolder.path) {
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertEqual(editor.url.path, directory.appendingPathComponent("a.txt").path)
        XCTAssertFalse(editor.isSaved)
        await app.saveCurrentFile()
        XCTAssertEqual(try String(contentsOf: editor.url, encoding: .utf8), "new")
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    @MainActor
    func testRecoveredFilesKeepTextOfAllEditors() throws {
        let app = MainApp()
        let editors = [("one/a.txt", "1"), ("two/a.txt", "2"), ("Makefile", "3")].map {
            openEditor(
                in: app, url: URL(string: "sftp://host/\($0.0)")!, content: $0.1, isSaved: false)
        }
        let files = try writeRecoveredFiles(of: editors, to: directory)

        XCTAssertEqual(files.map(\.lastPathComponent), ["a.txt", "a (2).txt", "Makefile"])
        XCTAssertEqual(
            try files.map { try String(contentsOf: $0, encoding: .utf8) }, ["1", "2", "3"])
        XCTAssertEqual(try writeRecoveredFiles(of: [], to: directory), [])
    }
}

/// A folder that is deleted after the test.
private func makeTemporaryDirectory(for test: XCTestCase) throws -> URL {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    test.addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
    return directory
}

final class GitStatusTests: XCTestCase {

    private var directory: URL!
    private let signature = Signature(name: "Test", email: "test@example.com")

    override func setUpWithError() throws {
        directory = try makeTemporaryDirectory(for: self)
    }

    private func write(_ content: String, to name: String, in folder: URL) throws {
        try content.write(
            to: folder.appendingPathComponent(name), atomically: false, encoding: .utf8)
    }

    private func commitAll(in repository: Repository) throws {
        try repository.add(path: ".").get()
        _ = try repository.commit(message: "Test", signature: signature).get()
    }

    private func makeRepository(_ name: String) throws -> (folder: URL, repository: Repository) {
        let folder = directory.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let repository = try Repository.create(at: folder).get()
        try write("1", to: "file", in: folder)
        try commitAll(in: repository)
        return (folder, repository)
    }

    /// Returns the states by the names of the files.
    private func status(of folder: URL) async throws -> (
        staged: [String: Diff.Status], workTree: [String: Diff.Status]
    ) {
        let entries = try await LocalGitServiceProvider(root: folder).status()
        let (staged, workTree) = groupStatusEntries(entries, workingURL: folder)
        func byName(_ states: [URL: Diff.Status]) -> [String: Diff.Status] {
            Dictionary(uniqueKeysWithValues: states.map { ($0.key.lastPathComponent, $0.value) })
        }
        return (byName(staged), byName(workTree))
    }

    func testConflict() async throws {
        let (origin, originRepository) = try makeRepository("origin")
        let folder = directory.appendingPathComponent("clone", isDirectory: true)
        let repository = try Repository.clone(from: origin, to: folder).get()

        try write("2", to: "file", in: origin)
        try write("2", to: "added", in: origin)
        try commitAll(in: originRepository)
        try write("3", to: "file", in: folder)
        try write("3", to: "added", in: folder)
        try commitAll(in: repository)

        let branch = try XCTUnwrap(
            repository.remoteBranches().get().first { !$0.name.hasSuffix("/HEAD") })
        XCTAssertThrowsError(
            try repository.pull(
                branch: branch, from: repository.remote(named: "origin").get(),
                credentials: .default, signature: signature))

        var status = try await status(of: folder)
        XCTAssertEqual(status.workTree, ["file": .conflicted, "added": .conflicted])
        XCTAssertEqual(status.staged, [:])

        try FileManager.default.removeItem(at: folder.appendingPathComponent("file"))
        status = try await self.status(of: folder)
        XCTAssertEqual(status.workTree["file"], .conflicted)
    }

    /// Git reports the deleted file and the new folder. Whether their URLs are the same depends on the
    /// version of iOS.
    func testFileReplacedByRepository() async throws {
        let (folder, _) = try makeRepository("outer")
        try FileManager.default.removeItem(at: folder.appendingPathComponent("file"))
        _ = try makeRepository("outer/file")

        let entries = try await LocalGitServiceProvider(root: folder).status()
        XCTAssertEqual(entries.count, 2)
        let (staged, workTree) = groupStatusEntries(entries, workingURL: folder)
        XCTAssertTrue(workTree.values.contains(.workTreeDeleted))
        XCTAssertEqual(Set(workTree.keys.map(\.lastPathComponent)), ["file"])
        XCTAssertEqual(staged, [:])
    }

    func testStagedAndUnstagedChanges() async throws {
        let (folder, repository) = try makeRepository("changes")
        try write("2", to: "file", in: folder)
        try write("2", to: "added", in: folder)
        try repository.add(path: ".").get()
        try write("3", to: "file", in: folder)
        try FileManager.default.removeItem(at: folder.appendingPathComponent("added"))
        try write("3", to: "untracked", in: folder)

        let status = try await status(of: folder)
        XCTAssertEqual(status.staged, ["file": .indexModified, "added": .indexNew])
        XCTAssertEqual(
            status.workTree,
            ["file": .workTreeModified, "added": .workTreeDeleted, "untracked": .workTreeNew])
    }

    func testOneStatePerGroup() {
        let status: Diff.Status = [
            .indexRenamed, .indexModified, .workTreeModified, .workTreeTypeChange,
        ]
        XCTAssertEqual(status.stagedCase, .indexRenamed)
        XCTAssertEqual(status.workTreeCase, .workTreeTypeChange)
        XCTAssertNil(Diff.Status.ignored.stagedCase)
        XCTAssertNil(Diff.Status.ignored.workTreeCase)
    }
}

final class CommandOutputReaderTests: XCTestCase {

    private func read(_ chunks: [([UInt8], isFinished: Bool)]) -> [String] {
        var reader = CommandOutputReader()
        return chunks.map { bytes, isFinished in
            let (text, isAtEnd) = reader.read(Data(bytes), isFinished: isFinished)
            return isAtEnd ? text + "|" : text
        }
    }

    func testTextInTheSameChunkAsTheEndIsKept() {
        XCTAssertEqual(read([(Array("a\n".utf8) + [4], true)]), ["a\n|"])
        XCTAssertEqual(read([(Array("a".utf8), true), ([4], true)]), ["a", "|"])
        // Written by a thread that outlives the command
        XCTAssertEqual(read([([0x61, 4, 0x62], true)]), ["ab|"])
    }

    func testCommandCanPrintTheEndCharacter() {
        XCTAssertEqual(
            read([([0x61, 4, 0x62], false), ([4, 0x63, 4], true)]), ["a\u{4}b", "\u{4}c|"])
    }

    func testSplitCharacters() {
        XCTAssertEqual(
            read([([0x61, 0xE2], false), ([0x82, 0xAC], true), ([4], true)]),
            ["a", "\u{20AC}", "|"])
        XCTAssertEqual(read([([0xE2], false), ([4], true)]), ["", "\u{FFFD}|"])
    }

    func testClosedPipe() {
        XCTAssertEqual(read([([0x61], false), ([], false)]), ["a", "|"])
    }
}

final class ExecutorTests: XCTestCase {

    /// A terminal without a user interface.
    private final class Terminal {
        let identifier = "\(Executor.defaultSessionIdentifier).\(UUID().uuidString)"
        private(set) var executor: Executor!
        private(set) var output = ""

        init(root: URL) {
            executor = Executor(
                root: root, sessionIdentifier: identifier,
                onStdout: { self.output += String(decoding: $0, as: UTF8.self) },
                onStderr: { self.output += String(decoding: $0, as: UTF8.self) },
                onRequestInput: { self.output += $0 })
        }

        @MainActor
        func start(_ command: String, onEnd: @escaping () -> Void = {}) {
            output = ""
            executor.dispatch(command: command) { _ in DispatchQueue.main.async(execute: onEnd) }
        }

        @MainActor
        func run(_ command: String) async -> String {
            await withCheckedContinuation { continuation in
                start(command) { continuation.resume() }
            }
            return output
        }
    }

    private var directory: URL!

    override func setUpWithError() throws {
        directory = try makeTemporaryDirectory(for: self)
    }

    @MainActor
    func testNoOutputIsLost() async throws {
        let text =
            (0..<20_000).map { "\($0) \u{e9}\u{20ac}\u{1f600}" }.joined(separator: "\n") + "\n"
        try text.write(
            to: directory.appendingPathComponent("large"), atomically: false, encoding: .utf8)
        let terminal = Terminal(root: directory)

        let output = await terminal.run("cat large")
        // Not XCTAssertEqual, which would print all of it
        XCTAssertTrue(output == text, "\(output.utf8.count) of \(text.utf8.count) bytes")
        for index in 0..<50 {
            let output = await terminal.run("echo \(index)")
            XCTAssertEqual(output, "\(index)\n")
        }
    }

    @MainActor
    func testPromptShowsNameOfFolder() async throws {
        for name in ["Bob's project", "100%", "a`${b}`\\c"] {
            let folder = directory.appendingPathComponent(name, isDirectory: true)
            try FileManager.default.createDirectory(
                at: folder, withIntermediateDirectories: true)
            let terminal = Terminal(root: folder)
            XCTAssertEqual(terminal.executor.prompt, "\(name) $ ")
            _ = await terminal.run("echo")
            try await Task.sleep(for: .milliseconds(100))
            XCTAssertEqual(terminal.executor.prompt, "\(name) $ ")
        }
    }

    @MainActor
    func testExecutorStaysBusyBetweenCommands() async throws {
        let terminal = Terminal(root: directory)
        // After an installation, the first command waits for the files of the C compiler
        _ = await terminal.run("echo")
        XCTAssertFalse(terminal.executor.isBusy)
        terminal.executor.evaluateCommands(["echo 1", "echo 2"])
        XCTAssertTrue(terminal.executor.isBusy)

        // There is a pause after the first command, in which nothing runs
        var hasPaused = false
        for _ in 0..<6000 where !terminal.output.contains("2\n") {
            hasPaused = hasPaused || terminal.executor.state == .idle
            XCTAssertTrue(terminal.executor.isBusy)
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertTrue(hasPaused)
        XCTAssertTrue(terminal.output.contains("2\n"))
        for _ in 0..<600 where terminal.executor.isBusy {
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertFalse(terminal.executor.isBusy)
    }

    @MainActor
    func testTerminalFont() async throws {
        let terminal = TerminalInstance(root: directory, options: TerminalOptions())
        for _ in 0..<600 where !terminal.isReady {
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertTrue(terminal.isReady)

        let fonts = [
            ("Courier New", #""Courier New", Menlo, monospace"#),
            (#"Bob's "font""#, #""Bob's \"font\"", Menlo, monospace"#),
        ]
        for (name, expected) in fonts {
            terminal.options.fontFamily = name
            var font: String?
            for _ in 0..<600 where font != expected {
                try await Task.sleep(for: .milliseconds(100))
                font =
                    try await terminal.webView.evaluateJavaScript("term.options.fontFamily")
                    as? String
            }
            XCTAssertEqual(font, expected)
        }
        terminal.cleanup()
    }

    @MainActor
    func testTerminalsKeepTheirFolders() async throws {
        let folders = ["a", "b"].map { directory.appendingPathComponent($0, isDirectory: true) }
        for folder in folders {
            try FileManager.default.createDirectory(
                at: folder.appendingPathComponent("sub"), withIntermediateDirectories: true)
            try folder.lastPathComponent.write(
                to: folder.appendingPathComponent("sub/name"), atomically: false, encoding: .utf8)
        }
        let terminals = folders.map { Terminal(root: $0) }
        for terminal in terminals {
            _ = await terminal.run("cd sub")
        }
        for (terminal, folder) in zip(terminals, folders) {
            let output = await terminal.run("cat name")
            XCTAssertEqual(output, folder.lastPathComponent)
            XCTAssertEqual(terminal.executor.currentWorkingDirectory.lastPathComponent, "sub")
        }
    }

    @MainActor
    func testNewTerminalAfterFolderWasDeleted() async throws {
        let folder = directory.appendingPathComponent("deleted", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        _ = await Terminal(root: folder).run("echo")
        try FileManager.default.removeItem(at: folder)

        let output = await Terminal(root: directory).run("echo text")
        XCTAssertEqual(output, "text\n")
    }

    @MainActor
    func testFilesInFolderWithApostrophe() async throws {
        let folder = directory.appendingPathComponent("Bob's project", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("a.txt")
        try "text\n".write(to: file, atomically: false, encoding: .utf8)
        let terminal = Terminal(root: directory)
        for path in [
            #""Bob's project/a.txt""#, #"Bob\'s\ project/a.txt"#, shellQuoted(file.path),
        ] {
            let output = await terminal.run("cat \(path)")
            XCTAssertEqual(output, "text\n", path)
        }
    }

    @MainActor
    func testTerminalAcceptsAnyFolderName() async throws {
        let name = "Bob's \"p\" `${x}`\\n \u{e9}"
        let terminal = TerminalInstance(
            root: directory.appendingPathComponent(name, isDirectory: true),
            options: TerminalOptions())
        for _ in 0..<600 where !terminal.isReady {
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertTrue(terminal.isReady)

        let changes = [
            { terminal.readLine() }, { terminal.clearLine() },
            { terminal.resetAndSetNewRootDirectory(url: self.directory) },
        ]
        let prompts = ["\(name) $ ", "\(name) $ ", "\(directory.lastPathComponent) $ "]
        for (change, prompt) in zip(changes, prompts) {
            terminal.executeScript("localEcho._activePrompt.prompt = ''")
            change()
            var shownPrompt: String?
            for _ in 0..<600 where shownPrompt != prompt {
                try await Task.sleep(for: .milliseconds(100))
                shownPrompt =
                    try await terminal.webView.evaluateJavaScript(
                        "localEcho._activePrompt.prompt") as? String
            }
            XCTAssertEqual(shownPrompt, prompt)
        }
        terminal.cleanup()
    }

    @MainActor
    func testInterruptOnlyStopsProgramOfTheSameTerminal() async throws {
        // `for (;;) {}` and `exit(0)`, compiled for WASI
        let endless =
            "AGFzbQEAAAABCAJgAABgAX8AAiQBFndhc2lfc25hcHNob3RfcHJldmlldzEJcHJvY19leGl0AAEDAgEABQMBAAEHEwIGbWVtb3J5AgAGX3N0YXJ0AAEKCQEHAANADAALCw=="
        let finite =
            "AGFzbQEAAAABCAJgAABgAX8AAiQBFndhc2lfc25hcHNob3RfcHJldmlldzEJcHJvY19leGl0AAEDAgEABQMBAAEHEwIGbWVtb3J5AgAGX3N0YXJ0AAEKCAEGAEEAEAAL"
        for (name, program) in [("endless", endless), ("finite", finite)] {
            try XCTUnwrap(Data(base64Encoded: program))
                .write(to: directory.appendingPathComponent(name))
        }
        let first = Terminal(root: directory)
        let second = Terminal(root: directory)
        // Loads the page
        _ = await first.run("wasm finite")

        let isStopped = expectation(description: "Program ends")
        first.start("wasm endless") { isStopped.fulfill() }
        for _ in 0..<600 where !isWasmRunning(inSession: first.identifier) {
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertTrue(isWasmRunning(inSession: first.identifier))
        XCTAssertFalse(isWasmRunning(inSession: second.identifier))

        second.executor.kill()
        try await Task.sleep(for: .seconds(1))
        XCTAssertTrue(isWasmRunning(inSession: first.identifier))

        first.executor.kill()
        await fulfillment(of: [isStopped], timeout: 60)
        XCTAssertFalse(isWasmRunning(inSession: first.identifier))

        // The next program is not affected
        let output = await second.run("wasm finite")
        XCTAssertEqual(output.trimmingCharacters(in: .newlines), "")
        XCTAssertFalse(isWasmRunning(inSession: second.identifier))
    }
}

final class RemoveRemoteItemTests: XCTestCase {

    private var directory: URL!
    private var undeletableName: String?

    override func setUpWithError() throws {
        directory = try makeTemporaryDirectory(for: self)
        for folder in ["folder/a/b", "folder/empty", "target"] {
            try FileManager.default.createDirectory(
                at: directory.appendingPathComponent(folder), withIntermediateDirectories: true)
        }
        for file in ["folder/1", "folder/a/.hidden", "folder/a/b/3", "target/file"] {
            try Data().write(to: directory.appendingPathComponent(file))
        }
        try FileManager.default.createSymbolicLink(
            atPath: path("folder/a/link"), withDestinationPath: path("target"))
        try FileManager.default.createSymbolicLink(
            atPath: path("folder/broken"), withDestinationPath: path("missing"))
    }

    private func path(_ name: String) -> String {
        directory.appendingPathComponent(name).path
    }

    /// Uses the functions that a server uses for the same requests.
    private func remove(_ name: String, isDirectory: Bool) -> Bool {
        removeRemoteItem(
            atPath: path(name), isDirectory: isDirectory,
            contentsOfDirectory: { folder in
                try? FileManager.default.contentsOfDirectory(atPath: folder).map { name in
                    let type =
                        try? FileManager.default.attributesOfItem(
                            atPath: folder + "/" + name)[.type] as? FileAttributeType
                    return RemoteItem(name: name, isDirectory: type == .typeDirectory)
                }
            },
            removeFile: { $0.hasSuffix(self.undeletableName ?? "/") ? false : unlink($0) == 0 },
            removeEmptyDirectory: { rmdir($0) == 0 })
    }

    func testFolderIsDeletedWithoutFollowingLinks() {
        XCTAssertTrue(remove("folder", isDirectory: true))
        XCTAssertFalse(FileManager.default.fileExists(atPath: path("folder")))
        XCTAssertTrue(FileManager.default.fileExists(atPath: path("target/file")))
    }

    func testFilesAndLinks() {
        XCTAssertTrue(remove("folder/1", isDirectory: false))
        XCTAssertTrue(remove("folder/a/link", isDirectory: false))
        XCTAssertTrue(FileManager.default.fileExists(atPath: path("target/file")))
        XCTAssertFalse(remove("missing", isDirectory: false))
        XCTAssertFalse(remove("missing", isDirectory: true))
    }

    func testFailureIsReported() {
        undeletableName = "/3"
        XCTAssertFalse(remove("folder", isDirectory: true))
        XCTAssertTrue(FileManager.default.fileExists(atPath: path("folder/a/b/3")))
    }

    func testUnreadableNameDoesNotLeadToEndlessRecursion() {
        XCTAssertFalse(
            removeRemoteItem(
                atPath: "/a", isDirectory: true,
                contentsOfDirectory: { _ in [RemoteItem(name: "", isDirectory: true)] },
                removeFile: { _ in true }, removeEmptyDirectory: { _ in true }))
    }
}

final class TextSearchTests: XCTestCase {

    func testParsing() {
        let output =
            "/a: 1/b.txt\u{0}12:  \"url\": \"http://x:80\"\r\n/c\u{0}3:\n"
            + "Binary file /d matches\n/e\u{0}x:y\n"
        let results = TextSearchManager.parse(output)
        XCTAssertEqual(results.map(\.path), ["/a: 1/b.txt", "/c"])
        XCTAssertEqual(results.map(\.result.line_num), [12, 3])
        XCTAssertEqual(results.map(\.result.line), [#""url": "http://x:80""#, ""])
    }

    @MainActor
    func testSearchingForSpecialCharacters() async throws {
        let folder = try makeTemporaryDirectory(for: self)
            .appendingPathComponent("it's: $HOME", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let line = #"let url = "http://$HOME:80/`a`" // it's"#
        try "first\n\(line)\n".write(
            to: folder.appendingPathComponent("a.txt"), atomically: false, encoding: .utf8)

        let manager = TextSearchManager()
        for term in [#""http://$HOME:80"#, "`A`", "// it's", "url = "] {
            manager.search(str: term, path: folder.path)
            for _ in 0..<600 where manager.results.isEmpty {
                try await Task.sleep(for: .milliseconds(100))
            }
            let results = manager.results
            XCTAssertEqual(
                results.keys.map { URL(fileURLWithPath: $0).lastPathComponent }, ["a.txt"])
            XCTAssertEqual(results.values.first?.map(\.line), [line], term)
            XCTAssertEqual(results.values.first?.map(\.line_num), [2], term)
        }
    }

    /// The commands of two searches at once mixed up their results and could crash the app.
    @MainActor
    func testOnlyTheLatestSearchShowsResults() async throws {
        let folder = try makeTemporaryDirectory(for: self)
        let terms = (0..<10).map { "term \($0)" }
        try terms.joined(separator: "\n").write(
            to: folder.appendingPathComponent("a.txt"), atomically: false, encoding: .utf8)

        let manager = TextSearchManager()
        func waitUntilSearchEnds() async throws {
            for _ in 0..<600 where manager.isSearching {
                try await Task.sleep(for: .milliseconds(100))
            }
            XCTAssertFalse(manager.isSearching)
        }

        for term in terms {
            manager.search(str: term, path: folder.path)
        }
        try await waitUntilSearchEnds()
        XCTAssertEqual(manager.results.values.map { $0.map(\.line) }, [["term 9"]])
        XCTAssertEqual(manager.message, "1 result in 1 file")

        manager.search(str: terms[0], path: folder.path)
        manager.search(str: terms[1], path: folder.path)
        manager.removeAllResults()
        try await waitUntilSearchEnds()
        XCTAssertTrue(manager.results.isEmpty)
        XCTAssertEqual(manager.message, "")
    }
}

final class LocalFileSystemProviderTests: XCTestCase {

    private var directory: URL!
    private let provider = LocalFileSystemProvider()

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { [directory] in
            try? FileManager.default.setAttributes(
                [.posixPermissions: 0o755], ofItemAtPath: directory!.path)
            try? FileManager.default.removeItem(at: directory!)
        }
    }

    private func write(_ content: String, to url: URL, overwrite: Bool = true) throws {
        var result: Error?
        provider.write(
            at: url, content: Data(content.utf8), atomically: true, overwrite: overwrite
        ) { result = $0 }
        if let result { throw result }
    }

    private func makeFile(_ name: String, permissions: Int = 0o644) throws -> URL {
        let url = directory.appendingPathComponent(name)
        try "old".write(to: url, atomically: false, encoding: .utf8)
        try FileManager.default.setAttributes(
            [.posixPermissions: permissions], ofItemAtPath: url.path)
        return url
    }

    func testOverwritingKeepsPermissionsAndLeavesNoOtherFiles() throws {
        let url = try makeFile("run.sh", permissions: 0o755)
        try write("new", to: url)

        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "new")
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        XCTAssertEqual(attributes[.posixPermissions] as? Int, 0o755)
        XCTAssertEqual(
            try FileManager.default.contentsOfDirectory(atPath: directory.path), ["run.sh"])
    }

    func testOverwritingKeepsSymbolicLink() throws {
        let url = try makeFile("target.txt")
        let link = directory.appendingPathComponent("link.txt")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: url)
        try write("new", to: link)

        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "new")
        XCTAssertNoThrow(try FileManager.default.destinationOfSymbolicLink(atPath: link.path))
    }

    /// The same happens when the user opens a single file, because the app can't access its folder.
    func testOverwritingWorksWithoutWriteAccessToFolder() throws {
        let url = try makeFile("a.txt")
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o555], ofItemAtPath: directory.path)
        try write("new", to: url)
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "new")
    }

    func testDeleting() throws {
        func delete(_ url: URL) throws {
            var result: Error?
            provider.removeItem(at: url) { result = $0 }
            if let result { throw result }
        }
        let target = try makeFile("target.txt")
        let link = directory.appendingPathComponent("link.txt")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
        let modules = directory.appendingPathComponent("node_modules", isDirectory: true)
        try FileManager.default.createDirectory(
            at: modules.appendingPathComponent("a"), withIntermediateDirectories: true)

        for url in [link, modules] {
            try delete(url)
            XCTAssertThrowsError(try FileManager.default.attributesOfItem(atPath: url.path))
        }
        XCTAssertEqual(try String(contentsOf: target, encoding: .utf8), "old")
        try delete(target)
        XCTAssertFalse(FileManager.default.fileExists(atPath: target.path))
        XCTAssertThrowsError(try delete(target))
    }

    func testExistingFileIsNotOverwrittenUnlessRequested() throws {
        let url = try makeFile("a.txt")
        XCTAssertThrowsError(try write("new", to: url, overwrite: false))
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "old")

        let newFile = directory.appendingPathComponent("b.txt")
        try write("new", to: newFile, overwrite: false)
        XCTAssertEqual(try String(contentsOf: newFile, encoding: .utf8), "new")
    }
}

final class RemoteConnectionTests: XCTestCase {

    private let remoteURL = URL(string: "sftp://host:22")!

    /// Serves local files under the scheme of a remote server.
    private class RemoteProvider: LocalFileSystemProvider {}

    @MainActor
    private func readFile(from storage: WorkSpaceStorage) async throws -> String {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try "local".write(to: url, atomically: false, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: url) }
        return String(decoding: try await storage.contents(at: url), as: UTF8.self)
    }

    @MainActor
    func testLocalFilesStayAvailableAfterRemote() async throws {
        let storage = WorkSpaceStorage(url: FileManager.default.temporaryDirectory)
        var disconnects: [Bool] = []
        storage.onRemoteDisconnect { disconnects.append($0) }

        let connection = UUID()
        storage.didConnect(connection, provider: RemoteProvider(), name: "SFTP", url: remoteURL)
        XCTAssertTrue(storage.remoteConnected)

        // Opening a local folder closes the connection, which the server may report later
        storage.closeRemoteConnection()
        storage.updateDirectory(
            name: "tmp", url: FileManager.default.temporaryDirectory.absoluteString)
        storage.didLoseConnection(connection)
        XCTAssertEqual(disconnects, [])

        // This used to remove the provider of local files
        storage.disconnect()
        XCTAssertEqual(disconnects, [false])
        let content = try await readFile(from: storage)
        XCTAssertEqual(content, "local")
        do {
            _ = try await storage.contents(at: remoteURL)
            XCTFail("The remote is still connected")
        } catch WorkSpaceStorage.FSError.SchemeNotRegistered {}
    }

    @MainActor
    func testOnlyTheCurrentConnectionCanBeLost() throws {
        let storage = WorkSpaceStorage(url: FileManager.default.temporaryDirectory)
        var disconnects: [Bool] = []
        storage.onRemoteDisconnect { disconnects.append($0) }

        let first = UUID()
        let second = UUID()
        storage.didConnect(first, provider: RemoteProvider(), name: "SFTP", url: remoteURL)
        storage.didConnect(second, provider: RemoteProvider(), name: "SFTP", url: remoteURL)

        storage.didLoseConnection(first)
        XCTAssertEqual(disconnects, [])
        storage.didLoseConnection(second)
        storage.didLoseConnection(second)
        XCTAssertEqual(disconnects, [true])
    }

    /// A server with a folder and a file, which accepts or refuses all changes.
    private final class RemoteFolderProvider: LocalFileSystemProvider {
        var error: Error?
        var names = ["a/", "b.txt"]

        override func contentsOfDirectory(
            at url: URL, completionHandler: @escaping ([URL]?, Error?) -> Void
        ) {
            let isRoot = url.lastPathComponent == "root"
            completionHandler(
                isRoot ? names.map { URL(string: url.absoluteString + $0)! } : [], nil)
        }
        override func moveItem(at: URL, to: URL, completionHandler: @escaping (Error?) -> Void) {
            completionHandler(error)
        }
        override func copyItem(at: URL, to: URL, completionHandler: @escaping (Error?) -> Void) {
            completionHandler(error)
        }
    }

    @MainActor
    func testReloadingShowsChangesOfServer() async throws {
        let storage = WorkSpaceStorage(url: FileManager.default.temporaryDirectory)
        let provider = RemoteFolderProvider()
        let root = "sftp://host/root/"
        storage.didConnect(UUID(), provider: provider, name: "SFTP", url: URL(string: root)!)

        func waitForItems(_ names: [String], line: UInt = #line) async throws {
            var items = [String]()
            for _ in 0..<600 where items != names {
                try await Task.sleep(for: .milliseconds(100))
                items = (storage.currentDirectory.subFolderItems ?? []).map(\.name).sorted()
            }
            XCTAssertEqual(items, names, line: line)
        }
        try await waitForItems(["a", "b.txt"])
        provider.names = ["a/", "c.txt"]
        storage.updateDirectory(name: "SFTP", url: root)
        try await waitForItems(["a", "c.txt"])
        provider.names = ["d/"]
        storage.requestDirectoryUpdateAt(id: root, forceUpdate: true)
        try await waitForItems(["d"])
    }

    @MainActor
    func testRemoteFoldersStayFolders() async throws {
        let storage = WorkSpaceStorage(url: FileManager.default.temporaryDirectory)
        let provider = RemoteFolderProvider()
        let root = "sftp://host/root/"
        storage.didConnect(
            UUID(), provider: provider, name: "SFTP", url: URL(string: root)!)

        func assertItems(_ items: [String], line: UInt = #line) async throws {
            var urls = [String]()
            for _ in 0..<600 where urls != items {
                try await Task.sleep(for: .milliseconds(100))
                urls = (storage.currentDirectory.subFolderItems ?? [])
                    .map { ($0.isFolder ? "folder " : "file ") + $0.url.dropFirst(root.count) }
                    .sorted()
            }
            XCTAssertEqual(urls, items, line: line)
        }
        func url(_ path: String) -> URL { URL(string: root + path)! }

        try await assertItems(["file b.txt", "folder a/"])
        // The explorer uses this URL
        let folder = try XCTUnwrap(
            storage.currentDirectory.subFolderItems?.first { $0.isFolder }?._url)
        try await storage.moveItem(at: folder, to: url("c"))
        try await assertItems(["file b.txt", "folder c/"])
        // The new item can be used like one from the list of the server
        try await storage.moveItem(at: url("c/"), to: url("d"))
        try await storage.moveItem(at: url("b.txt"), to: url("e.txt"))
        try await assertItems(["file e.txt", "folder d/"])
        try await storage.copyItem(at: url("d/"), to: url("f"))
        try await storage.copyItem(at: url("e.txt"), to: url("g.txt"))
        try await assertItems(["file e.txt", "file g.txt", "folder d/", "folder f/"])

        provider.error = WorkSpaceStorage.FSError.Unknown
        do {
            try await storage.moveItem(at: url("d/"), to: url("h"))
            XCTFail("The server refused this")
        } catch WorkSpaceStorage.FSError.Unknown {}
        try await assertItems(["file e.txt", "file g.txt", "folder d/", "folder f/"])
    }

    @MainActor
    func testUnsavedTextIsRecoveredWhenConnectionIsLost() async throws {
        let recoveredFiles = getRootDirectory().appendingPathComponent("Recovered Files")
        try? FileManager.default.removeItem(at: recoveredFiles)
        addTeardownBlock { try? FileManager.default.removeItem(at: recoveredFiles) }

        let app = MainApp()
        let connection = UUID()
        app.workSpaceStorage.didConnect(
            connection, provider: RemoteProvider(), name: "SFTP", url: remoteURL)
        let editor = TextEditorInstance(
            editor: app.monacoInstance, url: remoteURL.appendingPathComponent("a.txt"),
            content: "unsaved")
        editor.currentVersionId = 2
        app.appendAndFocusNewEditor(editor: editor, alwaysInNewTab: true)

        app.workSpaceStorage.didLoseConnection(connection)
        for _ in 0..<600 where app.workSpaceStorage.remoteConnected {
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertFalse(app.workSpaceStorage.remoteConnected)
        XCTAssertFalse(app.editors.contains(editor))

        let enumerator = FileManager.default.enumerator(
            at: recoveredFiles, includingPropertiesForKeys: nil)
        let files = (enumerator?.allObjects as? [URL] ?? []).filter { !$0.hasDirectoryPath }
        XCTAssertEqual(files.map(\.lastPathComponent), ["a.txt"])
        XCTAssertEqual(
            try String(contentsOf: XCTUnwrap(files.first), encoding: .utf8), "unsaved")
    }
}

final class RemoteHostTests: XCTestCase {

    private let url = "sftp://example.com:22"

    private func makeDefaults() throws -> UserDefaults {
        let suite = UUID().uuidString
        addTeardownBlock { UserDefaults.standard.removePersistentDomain(forName: suite) }
        return try XCTUnwrap(UserDefaults(suiteName: suite))
    }

    func testAccountsOnTheSameServerAreDifferentHosts() throws {
        let defaults = try makeDefaults()
        let hosts = ["first", "second"].map {
            RemoteHost(url: url, useKeyAuth: false, username: $0)
        }
        XCTAssertEqual(hosts.map(\.rowDisplayName), ["first@example.com", "second@example.com"])
        defaults.remoteHosts = hosts

        defaults.setLastWorkspacePath("/home/second", forHost: hosts[1].id)
        defaults.setLastWorkspacePath("/", forHost: "third@\(url)")
        XCTAssertEqual(defaults.remoteHosts.map(\.id), hosts.map(\.id))
        XCTAssertEqual(defaults.remoteHosts.map(\.lastWorkspacePath), [nil, "/home/second"])
    }

    /// The password in the keychain is found with this identity.
    func testHostSavedByEarlierVersionKeepsItsIdentity() throws {
        struct EarlierHost: Codable {
            var url: String
            var useKeyAuth: Bool
            var displayName: String?
            var jumpServerUrl: String?
        }
        let defaults = try makeDefaults()
        let saved = [
            EarlierHost(url: url, useKeyAuth: false),
            EarlierHost(
                url: "sftp://other:22", useKeyAuth: true, displayName: "Other", jumpServerUrl: url),
        ]
        defaults.set(try PropertyListEncoder().encode(saved), forKey: "remote.hosts")

        let hosts = defaults.remoteHosts
        XCTAssertEqual(hosts.map(\.id), [url, "sftp://other:22"])
        XCTAssertEqual(hosts.map(\.rowDisplayName), ["example.com", "Other"])
        XCTAssertEqual(hosts.last?.jumpServerUrl, hosts.first?.id)
    }

    func testParentFolder() throws {
        let parents = [
            "sftp://host/home/u/": "sftp://host/home/", "sftp://host/home/": "sftp://host/",
            "sftp://host//home/u": "sftp://host//home/", "ftp://host:21/a%20b/": "ftp://host:21/",
        ]
        for (url, parent) in parents {
            XCTAssertEqual(URL(string: url)?.parentFolderOnServer?.absoluteString, parent)
        }
        for url in ["sftp://host", "sftp://host/", "sftp://host//"] {
            XCTAssertNil(URL(string: url)?.parentFolderOnServer)
        }
    }
}

/// Uses the servers of `.github/scripts/start-ssh-servers.sh`.
final class SSHServerTests: XCTestCase {

    private var authentication: RemoteAuthenticationMode!
    private var folder: URL!

    override func setUpWithError() throws {
        guard let path = ProcessInfo.processInfo.environment["SSH_TEST_FOLDER"] else {
            throw XCTSkip("Needs SSH servers, see start-ssh-servers.sh")
        }
        folder = URL(fileURLWithPath: path, isDirectory: true)
        func read(_ name: String) throws -> String {
            try String(contentsOf: folder.appendingPathComponent(name), encoding: .utf8)
        }
        authentication = .inMemorySSHKey(
            URLCredential(
                user: try read("username").trimmingCharacters(in: .whitespacesAndNewlines),
                password: "", persistence: .none), try read("user_key"))
    }

    @MainActor
    private func connect(
        _ storage: WorkSpaceStorage, throughJumpServer: Bool, lastWorkspacePath: String? = nil
    ) async throws {
        let suite = UUID().uuidString
        addTeardownBlock { UserDefaults.standard.removePersistentDomain(forName: suite) }
        var store = SSHHostKeyStore()
        store.defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let verifier = SSHHostKeyVerifier(store: store) { _, _ in true }
        let host = URL(string: "sftp://127.0.0.1:50222")!

        try await withCheckedThrowingContinuation {
            (continuation: CheckedContinuation<Void, Error>) in
            func finish(_ error: Error?) {
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume()
                }
            }
            if throughJumpServer {
                storage.connectToServer(
                    host: host, authenticationModeForHost: authentication,
                    jumpServer: URL(string: "sftp://127.0.0.1:50223")!,
                    authenticationModeForJumpServer: authentication,
                    lastWorkspacePath: lastWorkspacePath,
                    onRequestInteractiveKeyboard: { _ in "" }, hostKeyVerifier: verifier,
                    completionHandler: finish)
            } else {
                storage.connectToServer(
                    host: host, authenticationMode: authentication,
                    lastWorkspacePath: lastWorkspacePath,
                    onRequestInteractiveKeyboard: { _ in "" }, hostKeyVerifier: verifier,
                    completionHandler: finish)
            }
        }
    }

    @MainActor
    private func assertWorkspaceFolder(
        of storage: WorkSpaceStorage, is path: String, line: UInt = #line
    ) async throws {
        let url = URL(string: "sftp://127.0.0.1/")!.appendingPathComponent(path, isDirectory: true)
        for _ in 0..<600 where storage.currentDirectory.url != url.absoluteString {
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertEqual(storage.currentDirectory.url, url.absoluteString, line: line)
    }

    @MainActor
    private func checkServer(throughJumpServer: Bool) async throws {
        let storage = WorkSpaceStorage(url: FileManager.default.temporaryDirectory)
        storage.remoteWorkspacePath = .lastOpened
        try await connect(storage, throughJumpServer: throughJumpServer)
        try await assertWorkspaceFolder(of: storage, is: "")

        let path = folder.appendingPathComponent("it's \u{e9} \(UUID().uuidString)").path
        let root = URL(string: "sftp://127.0.0.1/")!
            .appendingPathComponent(path, isDirectory: true)
        let file = root.appendingPathComponent("a.txt")
        try await storage.createDirectory(at: root, withIntermediateDirectories: false)
        try await storage.createDirectory(
            at: root.appendingPathComponent("b"), withIntermediateDirectories: false)
        try await storage.write(
            at: file, content: Data("text".utf8), atomically: false, overwrite: true)
        let content = try await storage.contents(at: file)
        XCTAssertEqual(String(decoding: content, as: UTF8.self), "text")

        for (name, expected) in [("a.txt", true), ("b", true), ("c", false)] {
            let exists = try await storage.fileExists(at: root.appendingPathComponent(name))
            XCTAssertEqual(exists, expected, name)
        }
        storage.disconnect()

        // The next connection starts in the last folder
        try await connect(
            storage, throughJumpServer: throughJumpServer, lastWorkspacePath: path)
        try await assertWorkspaceFolder(of: storage, is: path)
        var items = [String: Bool]()
        for _ in 0..<600 where items.count < 2 {
            try await Task.sleep(for: .milliseconds(100))
            items = Dictionary(
                uniqueKeysWithValues: (storage.currentDirectory.subFolderItems ?? [])
                    .map { ($0.name, $0.isFolder) })
        }
        XCTAssertEqual(items, ["a.txt": false, "b": true])

        try await storage.removeItem(at: root)
        storage.disconnect()

        // Unless it was deleted
        try await connect(
            storage, throughJumpServer: throughJumpServer, lastWorkspacePath: path)
        try await assertWorkspaceFolder(of: storage, is: "")
        storage.disconnect()
    }

    @MainActor
    func testServer() async throws {
        try await checkServer(throughJumpServer: false)
    }

    /// This one does not offer a shell or SFTP.
    @MainActor
    func testJumpServer() async throws {
        try await checkServer(throughJumpServer: true)
    }
}

final class SSHHostKeyTests: XCTestCase {

    private var store = SSHHostKeyStore()
    private let sha1 = "DA:39:A3:EE:5E:6B:4B:0D:32:55:BF:EF:95:60:18:90:AF:D8:07:09"

    override func setUpWithError() throws {
        let suite = UUID().uuidString
        store.defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { UserDefaults.standard.removePersistentDomain(forName: suite) }
    }

    private func makeKey(host: String = "host", port: Int = 22, lastByte: String = "09") throws
        -> SSHHostKey
    {
        try XCTUnwrap(SSHHostKey(host: host, port: port, sha1: String(sha1.dropLast(2)) + lastByte))
    }

    func testFingerprintHasFormatOfOpenSSH() throws {
        XCTAssertEqual(try makeKey().fingerprint, "SHA1:2jmj7l5rSw0yVb/vlWAYkK/YBwk")
        XCTAssertNil(SSHHostKey(host: "host", port: 22, sha1: nil))
        XCTAssertNil(SSHHostKey(host: "host", port: 22, sha1: ""))
        XCTAssertNil(SSHHostKey(host: "host", port: 22, sha1: String(sha1.dropLast(3))))
    }

    func testStatus() throws {
        XCTAssertEqual(store.status(of: try makeKey()), .unknown)
        store.trust(try makeKey())
        XCTAssertEqual(store.status(of: try makeKey()), .trusted)
        XCTAssertEqual(store.status(of: try makeKey(host: "HOST")), .trusted)
        XCTAssertEqual(store.status(of: try makeKey(lastByte: "0A")), .changed)
        XCTAssertEqual(store.status(of: try makeKey(port: 2222)), .unknown)
        XCTAssertEqual(store.status(of: try makeKey(host: "other")), .unknown)
    }

    func testAsksOncePerConnection() async throws {
        let key = try makeKey()
        let questions = Counter()

        let refusing = SSHHostKeyVerifier(store: store) { _, _ in
            await questions.increment()
            try? await Task.sleep(for: .milliseconds(100))
            return false
        }
        async let first = refusing.isTrusted(key)
        async let second = refusing.isTrusted(key)
        let answers = await [first, second, refusing.isTrusted(key)]
        XCTAssertEqual(answers, [false, false, false])
        var count = await questions.value
        XCTAssertEqual(count, 1)
        XCTAssertEqual(store.status(of: key), .unknown)

        let trusting = SSHHostKeyVerifier(store: store) { _, status in
            await questions.increment()
            return status == .unknown
        }
        let isTrusted = await trusting.isTrusted(key)
        XCTAssertTrue(isTrusted)
        let isChangedKeyTrusted = await trusting.isTrusted(try makeKey(lastByte: "0A"))
        XCTAssertFalse(isChangedKeyTrusted)
        let isStillTrusted = await refusing.isTrusted(key)
        XCTAssertTrue(isStillTrusted)
        count = await questions.value
        XCTAssertEqual(count, 3)
    }

    private actor Counter {
        private(set) var value = 0
        func increment() { value += 1 }
    }
}

final class PrivacyTests: XCTestCase {

    func testErasingAllSettingsRemovesPasswordsAndKeys() throws {
        let host = "sftp://host:22"
        KeychainAccessor.shared.storeCredentials(username: "user", password: "secret", for: host)
        KeychainAccessor.shared.storeObject(for: "private-key", value: "key")
        KeychainWrapper.standard.set("secret", forKey: "git-password")
        UserDefaults.standard.set("value", forKey: "test.setting")
        XCTAssertTrue(KeychainAccessor.shared.hasCredentials(for: host))

        XCTAssertTrue(eraseAllSettings())
        XCTAssertFalse(KeychainAccessor.shared.hasCredentials(for: host))
        XCTAssertNil(KeychainAccessor.shared.getObjectString(for: "private-key"))
        XCTAssertNil(KeychainWrapper.standard.string(forKey: "git-password"))
        XCTAssertNil(UserDefaults.standard.string(forKey: "test.setting"))
    }

    /// Others in the same network must not be able to read the files of the workspace.
    @MainActor
    func testWebServersOnlyAcceptLocalConnections() throws {
        let webPreview = SimpleWebPreviewExtension()
        webPreview.onWorkSpaceStorageChanged(newUrl: FileManager.default.temporaryDirectory)
        let editorService = EditorService()
        defer { withExtendedLifetime(editorService) {} }

        for port in [webPreview.port, EditorService.PORT] {
            XCTAssertTrue(canConnect(to: "127.0.0.1", port: port), "Port \(port)")
            for address in networkAddresses() {
                XCTAssertFalse(canConnect(to: address, port: port), "Port \(port)")
            }
        }
    }

    private func canConnect(to address: String, port: Int) -> Bool {
        var destination = sockaddr_in()
        destination.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        destination.sin_family = sa_family_t(AF_INET)
        destination.sin_port = in_port_t(port).bigEndian
        inet_pton(AF_INET, address, &destination.sin_addr)

        let socket = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        defer { close(socket) }
        return withUnsafePointer(to: &destination) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(socket, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) == 0
            }
        }
    }

    /// The IPv4 addresses that others can use to reach this device.
    private func networkAddresses() -> [String] {
        var interfaces: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&interfaces) == 0, let first = interfaces else { return [] }
        defer { freeifaddrs(interfaces) }

        return sequence(first: first, next: { $0.pointee.ifa_next }).compactMap { interface in
            let interface = interface.pointee
            guard let address = interface.ifa_addr,
                address.pointee.sa_family == sa_family_t(AF_INET),
                Int32(interface.ifa_flags) & (IFF_LOOPBACK | IFF_UP) == IFF_UP
            else { return nil }
            var name = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            getnameinfo(
                address, socklen_t(address.pointee.sa_len), &name, socklen_t(name.count), nil, 0,
                NI_NUMERICHOST)
            return String(cString: name)
        }
    }
}

/// Uses the editor in the same way as the app. More tests of its page are in `Monaco/tests`.
final class MonacoTests: XCTestCase {

    private class Delegate: EditorImplementationDelegate {
        var isInitialised = false
        var changes = [(url: String, content: String, versionID: Int)]()
        var markers = [MonacoEditorMarker]()

        func didEnterFocus() {}
        func didFinishInitialising() { isInitialised = true }
        func editorImplementation(requestTextForDiffForModelURL url: String, ignoreCache: Bool)
            async -> String?
        { nil }
        func editorImplementation(
            contentDidChangeForModelURL url: String, content: String, versionID: Int
        ) { changes.append((url, content, versionID)) }
        func editorImplementation(cursorPositionDidChange line: Int, column: Int) {}
        func editorImplementation(onOpenURL url: String) {}
        func editorImplementation(languageServerDidDisconnect languageIdentifier: String) {}
        func editorImplementation(markersDidUpdate markers: [MonacoEditorMarker]) {
            self.markers = markers
        }
        func editorImplementation(vimModeEvent id: String, userInfo: [String: Any]) {}
    }

    private let delegate = Delegate()

    /// The app that hosts the tests runs the server of the editor.
    @MainActor
    private func makeEditor(options: EditorOptions = EditorOptions()) async throws
        -> MonacoImplementation
    {
        let editor = MonacoImplementation(options: options, theme: EditorTheme())
        editor.delegate = delegate
        editor.view.frame = CGRect(x: 0, y: 0, width: 800, height: 600)
        let window = UIApplication.shared.connectedScenes
            .compactMap { ($0 as? UIWindowScene)?.windows.first }.first
        window?.addSubview(editor.view)
        addTeardownBlock { @MainActor in editor.view.removeFromSuperview() }
        try await wait("start of the editor") { self.delegate.isInitialised }
        return editor
    }

    @MainActor
    private func wait(_ name: String, until condition: () async throws -> Bool) async throws {
        let start = Date()
        for _ in 0..<600 {
            if try await condition() {
                print("Editor: \(name) after \(Date().timeIntervalSince(start)) seconds")
                return
            }
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTFail("Timeout: \(name)")
    }

    @MainActor
    private func evaluate(_ script: String, in editor: MonacoImplementation) async throws -> Any? {
        try await (editor.view as! WKWebView).evaluateJavaScriptAsync(script)
    }

    @MainActor
    private func text(of editor: MonacoImplementation) async throws -> String? {
        try await evaluate("editor.getValue()", in: editor) as? String
    }

    @MainActor
    func testTypingAndRenaming() async throws {
        let editor = try await makeEditor()
        let (url, renamedURL) = ("file:///Bob's%20project/a.txt", "file:///Bob's%20project/b.txt")
        await editor.createNewModel(url: url, value: "\u{e9}\u{1f600}")
        await editor.insertTextAtCurrentCursor(text: "new".base64Encoded()!)
        try await wait("change") { self.delegate.changes.last?.content == "new\u{e9}\u{1f600}" }
        let version = try XCTUnwrap(delegate.changes.last?.versionID)

        // The history and the versions stay, so that the app knows which text was saved
        await editor.renameModel(oldURL: url, updatedURL: renamedURL)
        await editor.setModel(url: renamedURL)
        await editor.undo()
        try await wait("undo") { self.delegate.changes.last?.content == "\u{e9}\u{1f600}" }
        XCTAssertEqual(delegate.changes.last?.versionID, 1)
        await editor.redo()
        try await wait("redo") { self.delegate.changes.last?.content == "new\u{e9}\u{1f600}" }
        XCTAssertEqual(delegate.changes.last?.versionID, version)
        XCTAssertTrue(delegate.changes.last?.url.hasSuffix("/b.txt") == true)
    }

    /// `reloadCurrentFileWithEncoding` relies on this.
    @MainActor
    func testNewValueIsReportedBeforeItsCallReturns() async throws {
        let editor = try await makeEditor()
        let url = "file:///folder/a.txt"
        await editor.createNewModel(url: url, value: "old")
        await editor.setValueForModel(url: url, value: "new")
        XCTAssertEqual(delegate.changes.last?.content, "new")
    }

    @MainActor
    func testIndentationAndOtherOptions() async throws {
        var options = EditorOptions()
        options.indentation = .tabs
        options.rulers = "80, 120"
        options.acceptSuggestionOnEnter = false
        let editor = try await makeEditor(options: options)
        try await wait("options") {
            try await self.evaluate(
                "editor.getOption(monaco.editor.EditorOption.rulers).length", in: editor)
                as? Int == 2
        }
        let accepts = try await evaluate(
            "editor.getOption(monaco.editor.EditorOption.acceptSuggestionOnEnter)", in: editor)
        XCTAssertEqual(accepts as? String, "off")

        await editor.createNewModel(url: "file:///folder/a.txt", value: "a")
        await editor.insertTab()
        let tabs = try await text(of: editor)
        XCTAssertEqual(tabs, "\ta")

        // The options also apply to files that are already open
        options.indentation = .spaces
        options.tabRenderSize = 2
        editor.options = options
        try await wait("spaces") {
            try await self.evaluate("editor.getModel().getOptions().insertSpaces", in: editor)
                as? Bool == true
        }
        await editor.createNewModel(url: "file:///folder/b.txt", value: "b")
        await editor.insertTab()
        let spaces = try await text(of: editor)
        XCTAssertEqual(spaces, "  b")
    }

    @MainActor
    func testPastingIntoFindWidget() async throws {
        let editor = try await makeEditor()
        await editor.createNewModel(url: "file:///folder/a.txt", value: "a")
        await editor.pasteText(text: "\u{e9} ")
        let pasted = try await text(of: editor)
        XCTAssertEqual(pasted, "\u{e9} a")

        _ = try await evaluate(
            "editor.focus(); editor.trigger('', 'actions.find'); true", in: editor)
        try await wait("find widget") {
            try await self.evaluate(
                "!!document.activeElement.closest('.find-widget')", in: editor) as? Bool == true
        }
        await editor.pasteText(text: "b'\u{e9}")
        let term = try await evaluate("document.activeElement.value", in: editor)
        XCTAssertEqual(term as? String, "b'\u{e9}")
        let unchanged = try await text(of: editor)
        XCTAssertEqual(unchanged, "\u{e9} a")
    }

    /// VS Code finds these in a worker, which starts differently in WebKit than in other browsers.
    @MainActor
    func testProblemsAndHighlighting() async throws {
        let editor = try await makeEditor()
        await editor.createNewModel(url: "file:///folder/a.json", value: #"{"a": }"#)
        try await wait("problems") {
            self.delegate.markers.contains { $0.resource.path == "/folder/a.json" }
        }
        await editor.createNewModel(url: "file:///folder/a.py", value: "def f():\n    return 'a'")
        try await wait("highlighting") {
            try await self.evaluate(
                "new Set([...document.querySelectorAll('.view-line span span')].map(s => s.className)).size",
                in: editor) as? Int ?? 0 >= 3
        }
    }

    @MainActor
    func testEditorAfterDiffView() async throws {
        var options = EditorOptions()
        options.fontSize = 21
        let editor = try await makeEditor(options: options)
        await editor.switchToDiffMode(
            originalContent: "a\nb", modifiedContent: "a\nc", originalUrl: "git:///folder/a.txt",
            modifiedUrl: "file:///folder/a.txt")
        let isDiff = await editor.isEditorInDiffMode()
        XCTAssertTrue(isDiff)
        await editor.switchToNormalMode()
        await editor.createNewModel(url: "file:///folder/b.txt", value: "text")
        let shownText = try await text(of: editor)
        XCTAssertEqual(shownText, "text")
        try await wait("options") {
            try await self.evaluate(
                "editor.getOption(monaco.editor.EditorOption.fontSize)", in: editor) as? Int == 21
        }
    }

    @MainActor
    func testCommandPaletteAndGoToLine() async throws {
        let editor = try await makeEditor()
        await editor.createNewModel(url: "file:///folder/a.txt", value: "a\nb")
        let actions = await editor._getMonacoActions()
        XCTAssertGreaterThan(actions.count, 100)
        let isVisible =
            "[...document.querySelectorAll('.quick-input-widget')].some(e => e.style.display !== 'none')"
        await editor.focus()
        await editor._toggleCommandPalatte()
        try await wait("command palette") {
            try await self.evaluate(isVisible, in: editor) as? Bool == true
        }
    }
}
