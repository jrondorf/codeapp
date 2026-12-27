//
//  CodeUITests.swift
//  CodeUITests
//
//  Created by Ken Chung on 1/2/2023.
//

import SwiftUI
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

/// Runs Node in the app extension, the same way the `node` and `npm` commands do.
final class NodeExtensionTests: XCTestCase {

    private func runNode(_ script: String) async throws -> (exitCode: Int32, output: String) {
        // Keep the write end open: a closed stdin would make its reader fire continuously.
        let input = Pipe()
        let stdinFile = try XCTUnwrap(fdopen(dup(input.fileHandleForReading.fileDescriptor), "r"))
        let stdoutFile = try XCTUnwrap(tmpfile())
        defer {
            fclose(stdinFile)
            fclose(stdoutFile)
            try? input.fileHandleForWriting.close()
        }

        let exitCode = try await AppExtensionService.shared.call(
            args: ["node", "-e", script], t_stdin: stdinFile, t_stdout: stdoutFile)

        fflush(stdoutFile)
        rewind(stdoutFile)
        // Decode only once everything is read, so that no character is split between two reads.
        var bytes: [UInt8] = []
        var buffer = [UInt8](repeating: 0, count: 4096)
        while true {
            let count = fread(&buffer, 1, buffer.count, stdoutFile)
            if count == 0 { break }
            bytes += buffer[..<count]
        }
        let output = String(decoding: bytes, as: UTF8.self)
        print("node output: \(output.prefix(200))")
        return (exitCode, output)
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
