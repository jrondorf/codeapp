# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

Code App is a VS Code-like editor for iPad/iPhone (Swift 5, SwiftUI, iOS 27+). It wraps a Monaco editor in a web view and ships on-device runtimes: Python, Node, clang/WebAssembly and PHP.

## Build, lint, test

Building and testing require macOS with Xcode (CI uses Xcode 27.2). On Linux, only editing and, if installed, `swift-format` are possible.

```sh
./downloadFrameworks.sh   # required before the first build; deletes and re-downloads ./Resources and SwiftGit2/Clibgit2.xcframework (gitignored)

# Lint exactly as CI does; -s makes any warning a failure
swift-format lint -r -s ./CodeApp ./Extensions ./CodeUITests
swift-format format -i -r ./CodeApp ./Extensions ./CodeUITests

# All tests / one test (simulator)
xcodebuild test -project Code.xcodeproj -scheme "Code UI" -destination 'platform=iOS Simulator,name=<device>'
xcodebuild test ... -only-testing:CodeUITests/CodeUITests/testAppendAndFocusNewEditor
```

- `xcode27.yml` runs the tests and a device build for every push to a branch; `test.yml` only lints pull requests. GitHub cancels jobs that got no Mac within 15 minutes, so requeue those.
- App builds run `swift-format format -i` on the source tree when it is installed, so building can modify files. `NodeExtension/` is not formatted or linted.
- Despite its name, `CodeUITests` is a unit test bundle (`@testable import CodeUI`). All tests are in `CodeUITests/CodeUITests.swift`.
- Xcode Cloud builds the app for TestFlight. Its workflow has to use Xcode 27 or later. It runs `ci_scripts/ci_post_clone.sh` before building, which downloads the frameworks and sets the signing team.

### Targets

- **Code** (scheme "Code App"): the full app, for devices.
- **CodeUI** (scheme "Code UI"): the same Swift sources without most language runtimes (no Python library, clang/LLVM, PHP or `lg2`), so it runs on the simulator. Tests run against it.
- **extension** (`NodeExtension/`): app extension that runs Node and the language server out of process.

The project uses explicit file references, not synchronized folders. A new Swift file must be added to `Code.xcodeproj/project.pbxproj` in the Sources phase of **both** Code and CodeUI. Code shared with the extension (e.g. `CodeApp/Types/Shared`, `CodeApp/Utilities/Shared`) also goes in the `extension` target.

## Architecture

### App state

`MainApp` (`CodeApp/Managers/MainApp.swift`) is the central `ObservableObject`, one per scene, created in `MainScene` and injected as `@EnvironmentObject var App: MainApp`. It owns the open editors, git state, `WorkSpaceStorage`, `TerminalManager` and `ExtensionManager`, plus small managers for alerts, sheets and pickers. It forwards their `objectWillChange` by hand with Combine sinks; a new nested observable needs the same or its changes won't refresh the UI. Process-wide setup (environment variables, command replacement, C SDK creation, local servers) is in `CodeApp/CodeApp.swift`.

`CodeApp/Containers` holds the top-level screens and sidebars; `CodeApp/Views` holds their components.

### Built-in extensions

Features in `Extensions/` subclass `CodeAppExtension` and, in `onInitialize(app:contribution:)`, register panels, toolbar items, editor providers (by file extension), status bar items or activity bar items. An extension is only active if it is listed in `ExtensionManager.extensions`. Prefer this over adding features to `MainApp`. These are unrelated to the `NodeExtension` app extension.

### Editor

`EditorImplementation` is the protocol; `MonacoImplementation` (WKWebView) is its only implementation. `MainApp.monacoInstance` holds the one instance, which all text tabs share by switching models by URL.

Monaco's web bundle is built from `Monaco/` (TypeScript, Vite, `@codingame/monaco-vscode-api`: Monaco with the services and extensions of VS Code) and downloaded into `Resources/` as a release of this repository, so a change there reaches the app only after a new release and a new URL in `downloadFrameworks.sh`:

- `cd Monaco && npm ci --ignore-scripts && npm run build && npm test` works on Linux. The test runs the calls of `MonacoImplementation.swift` in a browser, so extend both together. `monaco.yml` also runs it in WebKit, and tests the app with the new bundle; `publish-monaco.yml` publishes it.
- All `@codingame` packages must have the same version. `window.editor` is the visible editor, which in the diff view is the one with the changed text.

Swift drives it by evaluating JS and receives events by name in `userContentController`. Some event names are misspelled (`"Crusor Position changed"`) and must match the bundle.

`EditorOptions` and `TerminalOptions` are persisted as JSON: new fields must be optional or existing users' settings fail to decode.

### Files, git and remotes

`WorkSpaceStorage` routes file operations by URL scheme to a `FileSystemProvider` (local, SFTP, FTP). A provider can optionally expose git, search, terminal and port-forward services. Go through `workSpaceStorage` rather than `FileManager` for workspace files, since the workspace may be remote. `MainApp.loadFolder` closes all editors without asking, so UI code must use `confirmAndLoadFolder` or `confirmClosingAllEditors`, which offer to save unsaved text. SSH sessions must check the key of the server with `SSHHostKeyVerifier` before they log in. `SSHServerTests` need the servers of `.github/scripts/start-ssh-servers.sh` and are skipped without them. Local git uses the vendored `SwiftGit2/` package (libgit2). SFTP only deletes empty folders and has no recursive delete; use `removeRemoteItem`.

### Terminal and command execution

`TerminalManager` (main thread only) holds up to 10 `TerminalInstance`s, each an xterm.js web view (`Dependencies/terminal.bundle`) with its own `Executor`. `Executor` runs commands in process through `ios_system`, which emulates fork, sessions and streams with threads. Built-in commands must use `thread_stdin`/`thread_stdout`/`thread_stderr`, not the process-wide streams.

- `ios_system` finds sessions by the address of their identifier, so pass the same C string every time. All sessions share the working directory of the process: read it only after switching to the session.
- `node`, `npm`, `npx` and `wasm` are `@_cdecl` functions in `CodeApp/Utilities/node.swift` and `wasm.swift`, registered with `replaceCommand` in `CodeApp.swift`. Framework-backed commands are declared in `commandDictionary.plist` and `extraCommandsDictionary.plist`.
- iOS allows neither child processes nor JIT: Node runs with `--jitless`, so it has no `WebAssembly`, and packages can't use native programs or `.node` add-ons. `npm-cli.js` therefore skips the install scripts of packages, and `runPackageScript` in `node.swift` runs `npm run` without a shell.
- Text goes into the terminal page through `TerminalInstance.javaScript(_:)`, never inside of a JavaScript string, because folder names can contain quotes.
- curl, ssh, SFTP (NMSSH) and libgit2 share one OpenSSL version. `.github/scripts/build-openssl.sh` builds them, `openssl-libraries.yml` tests the app with them, and `downloadFrameworks.sh` gets them from a release of this repository. Python has its own, older OpenSSL. `cacert.pem` is the list from certifi.
- `ENABLE_DEBUG_DYLIB = NO` must stay set, or `ios_system` can't find the `@_cdecl` commands in debug builds.
- **Node**: `AppExtensionService` starts the app extension and talks to it over a WebSocket on port 50002 (server: vendored `SwiftWS/`). The first message is an `ExecutionRequestFrame`; the extension answers a command with `ExtensionServiceReply.accepted`, and after that, messages carry stdin/stdout. The extension exits after each command and is relaunched, and a non-zero Node exit code comes back as WebSocket close code `4000 + code`. A command that arrives while another one runs is rejected with close code 4000; one that arrives while the extension exits is retried.
- **Language servers** (only Python; configured in `LanguageService.swift`) use that same extension, which handles one request at a time. Any new request (a command or another language server) therefore stops the active language server, but a language server can't connect while a command runs.
- **C/C++**: clang compiles to `a.out` as WebAssembly, and `wasm` runs it in a hidden web view with a worker (`LanguageResources/ClangLib/wasm-worker.html`, `worker.js`), served by `WASMService` on port 20233. Only one program runs at a time; `wasm.swift` remembers which terminal started it, so that input and Ctrl+C of others do not reach it. Swift and these JS files form one protocol, so change them together.
- The run button's per-language commands are in `Extensions/LocalExecution/LocalExecutionExtension.swift`.

## Conventions

- **Localization**: strings are in `CodeApp/Localization/*.lproj/Localizable.strings` (9 languages). Two key styles coexist: English text as the key (not listed in `en`) and symbolic keys such as `errors.fs.unknown`, which must be defined in `en`. Add new keys to every language.
- **Version bump**: change `MARKETING_VERSION` for Code, CodeUI and `extension` (6 entries in `project.pbxproj`; Apple reports ITMS-90473 if the extension's version differs from the app's) and the version in `"Welcome Message"` in every language. Release notes go in `"Changelog.message"`.
- **Themes**: VS Code theme JSON files in `Themes/` load automatically, but need top-level `name`, `type` and `colors`, and must be strict JSON (no comments). Themes that users import are converted by `ThemeManager.normalizedTheme` and stored in Application Support.
- **App identity**: bundle ID, app group and signing team are set only in `Signing.xcconfig`. Code reads the app group through `ExtensionCommunicationHelper.appGroupIdentifier`.
- **Vendored content**: `LanguageResources/` and `Dependencies/` make up nearly all of the ~15,000 tracked files. Exclude them from searches. The files maintained here are `Dependencies/terminal.bundle/index.html`, `Dependencies/npm.bundle/npm-cli.js` (adapts the unmodified npm in `node_modules` to the app extension) and the wasm HTML/JS in `LanguageResources/ClangLib/`.
- **Commits**: mostly `fix:`, `feat(scope):`, `chore:` prefixes.
