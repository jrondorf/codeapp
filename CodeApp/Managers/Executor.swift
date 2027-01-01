//
//  executor.swift
//  Code App
//
//  Created by Ken Chung on 12/12/2020.
//

import SwiftUI
import ios_system

/// Finds the end of the output of a command, which arrives in chunks of any length.
struct CommandOutputReader {
    /// Written after the output, because the end of file is only reported once all threads of the
    /// command have closed the pipe.
    static let endOfTransmission: UInt8 = 4

    private var decoder = UTF8ChunkDecoder()

    /// - Parameter isFinished: Whether the command has finished. The character is part of the output
    ///   before that.
    mutating func read(_ chunk: Data, isFinished: Bool) -> (text: String, isAtEnd: Bool) {
        var output = chunk
        let end = isFinished ? output.lastIndex(of: Self.endOfTransmission) : nil
        if let end {
            output.remove(at: end)
        }
        let isAtEnd = chunk.isEmpty || end != nil
        let text = decoder.decode(output)
        return (isAtEnd ? text + decoder.finish() : text, isAtEnd)
    }
}

/// Receives the output of a command on another thread than the one that runs the command.
private final class CommandOutput {
    private let lock = NSLock()
    private var reader = CommandOutputReader()
    private var isFinished = false
    private let reachedEnd = DispatchSemaphore(value: 0)
    private let onText: (String) -> Void

    init(onText: @escaping (String) -> Void) {
        self.onText = onText
    }

    func receive(from handle: FileHandle) {
        let data = handle.availableData
        lock.lock()
        let (text, isAtEnd) = reader.read(data, isFinished: isFinished)
        lock.unlock()
        if !text.isEmpty {
            onText(text)
        }
        if isAtEnd {
            handle.readabilityHandler = nil
            reachedEnd.signal()
        }
    }

    /// Call this before writing `CommandOutputReader.endOfTransmission`.
    func commandDidFinish() {
        lock.lock()
        isFinished = true
        lock.unlock()
    }

    func waitForEnd(timeout: DispatchTimeInterval) -> Bool {
        reachedEnd.wait(timeout: .now() + timeout) == .success
    }
}

class Executor {

    enum State {
        case idle
        case running
        case interactive
    }

    /// The identifiers of all terminals start with this one.
    static let defaultSessionIdentifier = "com.thebaselab.terminal"

    private let persistentIdentifier: String
    /// `ios_system` finds a session by the address of its identifier and may read it at any time, so
    /// this is never freed.
    private let sessionIdentifier: UnsafeMutablePointer<CChar>

    private var stdin_file_input: FileHandle? = nil

    private var receivedStdout: ((_ data: Data) -> Void)
    private var receivedStderr: ((_ data: Data) -> Void)
    private var requestInput: ((_ prompt: String) -> Void)
    private var lastCommand: String? = nil

    var currentWorkingDirectory: URL
    var state: State = .idle
    private var isEvaluatingCommands = false
    var prompt: String

    /// True while a command is running, and between two commands of `evaluateCommands`.
    var isBusy: Bool {
        state != .idle || isEvaluatingCommands
    }

    func setNewWorkingDirectory(url: URL) {
        currentWorkingDirectory = url
        prompt = Self.prompt(for: url)
    }

    private static func prompt(for directory: URL) -> String {
        "\(directory.lastPathComponent) $ "
    }

    /// Commands of all sessions share the working directory of the process. This changes it to the one
    /// of this session, if another session was active.
    private func activateSession() {
        // A new session copies the working directory, which crashes if that folder was deleted
        if FileManager.default.currentDirectoryPath.isEmpty {
            FileManager.default.changeCurrentDirectoryPath(NSHomeDirectory())
        }
        ios_switchSession(sessionIdentifier)
    }

    init(
        root: URL,
        sessionIdentifier: String = Executor.defaultSessionIdentifier,
        onStdout: @escaping ((_ data: Data) -> Void),
        onStderr: @escaping ((_ data: Data) -> Void),
        onRequestInput: @escaping ((_ prompt: String) -> Void)
    ) {
        persistentIdentifier = sessionIdentifier
        self.sessionIdentifier = strdup(sessionIdentifier)
        currentWorkingDirectory = root
        prompt = Self.prompt(for: root)
        receivedStdout = onStdout
        receivedStderr = onStderr
        requestInput = onRequestInput
    }

    func evaluateCommands(_ cmds: [String]) {
        guard !cmds.isEmpty else {
            return
        }
        isEvaluatingCommands = true
        var commands = cmds
        dispatch(
            command: commands.removeFirst(),
            completionHandler: { code in
                if !commands.isEmpty && code == 0 {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                        self.evaluateCommands(commands)
                    }
                } else {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                        self.isEvaluatingCommands = false
                        self.prompt = Self.prompt(for: self.currentWorkingDirectory)
                        self.requestInput(self.prompt)
                    }
                }
            })
    }

    func endOfTransmission() {
        try? stdin_file_input?.close()
    }

    func kill() {
        if isWasmRunning(inSession: persistentIdentifier) {
            cancelWasmExecution()
            return
        }
        activateSession()
        ios_kill()
    }

    func setWindowSize(cols: Int, rows: Int) {
        ios_setWindowSize(Int32(cols), Int32(rows), sessionIdentifier)
    }

    func sendInput(input: String) {
        guard self.state != .idle, let data = input.data(using: .utf8) else {
            return
        }

        // For wasm
        if state == .running, isWasmRunning(inSession: persistentIdentifier) {
            stdinString += input + "\n"
        }

        activateSession()

        stdin_file_input?.write(data)

        if state == .running {
            if let endData = "\n".data(using: .utf8) {
                stdin_file_input?.write(endData)
            }
        }

    }

    private func showOutput(_ text: String) {
        DispatchQueue.main.async {
            // Interactive commands use control characters
            guard self.state == .running,
                !text.contains("\u{8}"), !text.contains("\u{13}"), !text.contains("\r")
            else {
                self.receivedStdout(Data(text.utf8))
                return
            }
            self.requestInput(text)
            if let lastLine = text.components(separatedBy: "\n").last {
                self.prompt = lastLine
            }
        }
    }

    func dispatch(
        command: String, isInteractive: Bool = false, completionHandler: @escaping (Int32) -> Void
    ) {
        guard command != "" else {
            completionHandler(0)
            return
        }

        // Not in the queue below, or another command could start until then and replace the pipes
        state = isInteractive ? .interactive : .running

        var stdin_pipe = Pipe()
        var stdin_file = fdopen(stdin_pipe.fileHandleForReading.fileDescriptor, "r")
        while stdin_file == nil {
            stdin_pipe = Pipe()
            stdin_file = fdopen(stdin_pipe.fileHandleForReading.fileDescriptor, "r")
        }
        stdin_file_input = stdin_pipe.fileHandleForWriting

        var stdout_pipe = Pipe()
        var stdout_file = fdopen(stdout_pipe.fileHandleForWriting.fileDescriptor, "w")
        while stdout_file == nil {
            stdout_pipe = Pipe()
            stdout_file = fdopen(stdout_pipe.fileHandleForWriting.fileDescriptor, "w")
        }
        let output = CommandOutput(onText: self.showOutput)
        stdout_pipe.fileHandleForReading.readabilityHandler = output.receive

        let queue = DispatchQueue(label: "\(command)", qos: .utility)

        // The files belong to this command, even if another one starts before it has finished
        queue.async { [stdin_pipe, stdout_pipe, stdin_file, stdout_file] in
            self.lastCommand = command
            Thread.current.name = command

            waitForCSDK()

            self.activateSession()
            ios_setDirectoryURL(self.currentWorkingDirectory)
            ios_setContext(self.sessionIdentifier)
            ios_setStreams(stdin_file, stdout_file, stdout_file)

            let code = self.run(command: command)

            try? stdin_pipe.fileHandleForReading.close()
            if self.stdin_file_input === stdin_pipe.fileHandleForWriting {
                self.stdin_file_input = nil
            }

            // Wait until all output has been read
            output.commandDidFinish()
            if fcntl(stdout_pipe.fileHandleForWriting.fileDescriptor, F_GETFD) >= 0 {
                stdout_pipe.fileHandleForWriting.write(
                    Data([CommandOutputReader.endOfTransmission]))
                while !output.waitForEnd(timeout: .milliseconds(10)) {
                    fflush(thread_stdout)
                }
            } else {
                // The command closed the pipe
                _ = output.waitForEnd(timeout: .seconds(1))
            }
            stdout_pipe.fileHandleForReading.readabilityHandler = nil
            try? stdout_pipe.fileHandleForReading.close()

            DispatchQueue.main.async {
                self.state = .idle
            }

            self.activateSession()
            var url = URL(fileURLWithPath: FileManager().currentDirectoryPath)

            // Sometimes pip would change the working directory to an inaccesible location,
            // we need to verify that the current directory is readable.
            if (try? FileManager.default.contentsOfDirectory(
                at: url, includingPropertiesForKeys: nil)) == nil
            {
                url = self.currentWorkingDirectory
            }

            ios_setMiniRootURL(url)

            DispatchQueue.main.async {
                self.prompt = Self.prompt(for: url)
                self.currentWorkingDirectory = url
            }

            completionHandler(code)
        }
    }

    private func run(command: String) -> Int32 {
        NSLog("Running command: \(command)")

        // ios_system requires these to be set to nil before command execution
        thread_stdin = nil
        thread_stdout = nil
        thread_stderr = nil

        let pid = ios_fork()
        let returnCode = ios_system(command)
        ios_waitpid(pid)
        ios_releaseThreadId(pid)

        // Flush pipes to make sure all data is read
        fflush(thread_stdout)
        fflush(thread_stderr)

        return returnCode
    }
}

extension Executor.State {
    var displayName: String {
        switch self {
        case .idle:
            return NSLocalizedString("Idle", comment: "Executor state label")
        case .running:
            return NSLocalizedString("Running", comment: "Executor state label")
        case .interactive:
            return NSLocalizedString("Interactive", comment: "Executor state label")
        }
    }
}
