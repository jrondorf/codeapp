//
//  AppExtensionService.swift
//  Code App
//
//  Created by Ken Chung on 02/07/2024.
//

import Dynamic
import Foundation
import ios_system

class AppExtensionService: NSObject {
    static let PORT = 50002
    static let shared = AppExtensionService()

    /// A command from the request until its result, including the wait for the extension.
    private class Call {
        var task: URLSessionWebSocketTask? = nil
        var isCancelled = false
    }

    /// More than one while a command is being rejected because another one is running.
    private var calls: [Call] = []
    private let callsLock = NSLock()

    /// Launches the extension, and launches it again whenever its process ends.
    ///
    /// A launch fails if the system has not finished cleaning up the previous process,
    /// which happens now and then because the extension exits after every command.
    func startServer(failedAttempts: Int = 0) {
        // A failed launch may also be reported as interrupted, but must only be repeated once
        let lock = NSLock()
        var hasEnded = false
        let relaunch = { (delay: TimeInterval, failedAttempts: Int) in
            let isFirst = lock.withLock {
                defer { hasEnded = true }
                return !hasEnded
            }
            guard isFirst else { return }
            DispatchQueue.global().asyncAfter(deadline: .now() + delay) {
                self.startServer(failedAttempts: failedAttempts)
            }
        }

        let BLE: AnyClass = (NSClassFromString("TlNFeHRlbnNpb24=".base64Decoded()!)!)
        let ext = Dynamic(BLE).extensionWithIdentifier(
            Bundle.main.bundleIdentifier! + ".extension", error: nil)
        let frameworkDir = Bundle.main.privateFrameworksPath!
        let frameworkDirBookmark = try! URL(fileURLWithPath: frameworkDir).bookmarkData()
        let pythonLibraryDirBookmark = try? FileManager().url(
            for: .libraryDirectory, in: .userDomainMask, appropriateFor: nil, create: true
        ).appendingPathComponent("lib/python3.9/site-packages").bookmarkData()
        let item = NSExtensionItem()
        item.userInfo = [
            "frameworksDirectoryBookmark": frameworkDirBookmark,
            "port": AppExtensionService.PORT,
        ]
        if let pythonLibraryDirBookmark {
            item.userInfo?["pythonLibraryDirectoryBookmark"] = pythonLibraryDirBookmark
        }
        ext.setRequestInterruptionBlock(
            { uuid in
                print("Extension process ended, starting it again")
                relaunch(0, 0)
            } as RequestInterruptionBlock)

        ext.beginExtensionRequestWithInputItems(
            [item],
            completion: { uuid in
                guard let uuid else {
                    let delay = min(0.25 * pow(2, Double(failedAttempts)), 5)
                    print("Extension failed to start, trying again in \(delay) seconds")
                    relaunch(delay, failedAttempts + 1)
                    return
                }
                let pid = ext.pid(forRequestIdentifier: uuid)
                print("Started extension request: \(uuid). Extension PID is \(pid)")
                print("Extension server listening on 127.0.0.1:\(AppExtensionService.PORT)")
            } as RequestBeginBlock)

    }

    func stopServer() {
        let notificationName = CFNotificationName(
            "com.thebaselab.code.node.stop" as CFString)
        let notificationCenter = CFNotificationCenterGetDarwinNotifyCenter()
        CFNotificationCenterPostNotification(
            notificationCenter, notificationName, nil, nil, false)
    }

    /// Ends the most recent command.
    func terminate() {
        callsLock.withLock {
            guard let call = calls.last else { return }
            call.isCancelled = true
            call.task?.cancel()
        }
    }

    /// Returns once the extension has accepted the request and starts the command.
    ///
    /// The extension exits after every command and is relaunched by the interruption handler.
    /// Until it listens again, connections fail or are closed with `restartingCloseCode`.
    /// The command has not started in these cases, so it is safe to retry.
    private func connect(_ call: Call, request: String) async throws -> URLSessionWebSocketTask {
        let url = URL(string: "ws://127.0.0.1:\(String(AppExtensionService.PORT))/websocket")!
        var attempt = 0
        while true {
            let task = URLSession.shared.webSocketTask(with: url)
            try callsLock.withLock {
                if call.isCancelled { throw CancellationError() }
                call.task = task
            }
            task.resume()
            do {
                try await task.send(.string(request))
                guard case .string(ExtensionServiceReply.accepted) = try await task.receive() else {
                    throw URLError(.badServerResponse)
                }
                return task
            } catch {
                if task.closeCode.rawValue == ExtensionServiceReply.busyCloseCode {
                    throw AppExtensionError.serverBusy
                }
                task.cancel()
                guard attempt < 40 else { throw error }
                attempt += 1
                try await Task.sleep(nanoseconds: 250_000_000)
            }
        }
    }

    func call(
        args: [String],
        t_stdin: UnsafeMutablePointer<FILE>,
        t_stdout: UnsafeMutablePointer<FILE>,
        environment: [String: String] = [:]
    ) async throws -> Int32 {
        let call = Call()
        callsLock.withLock { calls.append(call) }

        defer {
            callsLock.withLock {
                calls.removeAll { $0 === call }
                // Another command may still be running and has to stay interruptible
                if calls.isEmpty { signal(SIGINT, SIG_DFL) }
            }
        }

        let signalCallback: sig_t = { signal in
            // TODO: send real signal instead
            AppExtensionService.shared.terminate()
        }
        signal(SIGINT, signalCallback)

        let frame = ExecutionRequestFrame(
            args: args,
            redirectStderr: true,
            workingDirectoryBookmark: try? URL(
                fileURLWithPath: FileManager.default.currentDirectoryPath
            ).bookmarkData(),
            isLanguageService: false,
            environment: environment
        )

        let task: URLSessionWebSocketTask
        do {
            task = try await connect(call, request: frame.stringRepresentation)
        } catch AppExtensionError.serverBusy {
            fputs("\(AppExtensionError.serverBusy.rawValue)\n", t_stdout)
            return 1
        }

        let handle = FileHandle(fileDescriptor: fileno(t_stdin), closeOnDealloc: false)
        handle.readabilityHandler = { fileHandle in
            if let str = String(data: fileHandle.availableData, encoding: .utf8) {
                Task {
                    try await task.send(.string(str))
                }
            }
        }
        // Otherwise it would take the input of the next command that reads from the same file
        defer { handle.readabilityHandler = nil }

        while let message = try? await task.receive() {
            switch message {
            case .string(let text):
                fputs(text, t_stdout)
            default:
                continue
            }
        }

        return ExtensionServiceReply.exitCode(forCloseCode: task.closeCode.rawValue)
    }
}
