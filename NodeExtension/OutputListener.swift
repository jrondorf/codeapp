//
//  OutputListener.swift
//  extension
//
//  Created by Ken Chung on 02/07/2024.
//

import Foundation

/// Decodes a UTF-8 stream that arrives in chunks, which can end in the middle of a character.
struct UTF8ChunkDecoder {
    /// The start of a character whose remaining bytes have not arrived yet, at most 3 bytes.
    private var pending = Data()
    
    /// Returns the text up to the last complete character and keeps an incomplete one for the next call.
    /// Invalid bytes are replaced with U+FFFD.
    mutating func decode(_ chunk: Data) -> String {
        let data = pending + chunk
        let incompleteCount = Self.incompleteSuffixCount(of: data)
        pending = Data(data.suffix(incompleteCount))
        return String(decoding: data.dropLast(incompleteCount), as: UTF8.self)
    }
    
    /// Returns what is left at the end of the stream, where an incomplete character is invalid.
    mutating func finish() -> String {
        defer { pending = Data() }
        return String(decoding: pending, as: UTF8.self)
    }
    
    /// The number of bytes at the end of `data` that start a character without completing it.
    private static func incompleteSuffixCount(of data: Data) -> Int {
        for (index, byte) in data.suffix(3).reversed().enumerated() {
            let characterLength: Int
            switch byte {
            case 0x80...0xBF: continue // Continuation byte: the character starts further back
            case 0xC2...0xDF: characterLength = 2
            case 0xE0...0xEF: characterLength = 3
            case 0xF0...0xF4: characterLength = 4
            default: return 0 // ASCII or never valid
            }
            let availableCount = index + 1
            return availableCount < characterLength ? availableCount : 0
        }
        return 0
    }
}

class OutputListener {
    private let inputPipe = Pipe()
    private let outputPipe = Pipe()
    private let inputErrorPipe = Pipe()
    private let outputErrorPipe = Pipe()
    private let stdinPipe = Pipe()
    private let stdoutFileDescriptor = FileHandle.standardOutput.fileDescriptor
    private let stderrFileDescriptor = FileHandle.standardError.fileDescriptor
    private let stdinFileDescriptor = FileHandle.standardInput.fileDescriptor
    private let coordinator = NSFileCoordinator(filePresenter: nil)
    /// Signaled once per intercepted stream, when everything written to it has been read.
    private let streamDrained = DispatchSemaphore(value: 0)
    
    public var onStdout: ((String) -> Void)? = nil
    public var onStderr: ((String) -> Void)? = nil
    
    init() {
        forward(inputPipe, to: outputPipe) { $0.onStdout }
        forward(inputErrorPipe, to: outputErrorPipe) { $0.onStderr }
    }
    
    /// Passes everything written to `source` to the callback and on to `destination`, until end of file.
    private func forward(_ source: Pipe, to destination: Pipe, callback: @escaping (OutputListener) -> ((String) -> Void)?) {
        let streamDrained = self.streamDrained
        // A thread of its own, so that the output keeps flowing while the dispatch queues are busy
        let thread = Thread { [weak self] in
            var decoder = UTF8ChunkDecoder()
            func send(_ text: String) {
                if let self, !text.isEmpty {
                    callback(self)?(text)
                }
            }
            while true {
                let availableData = source.fileHandleForReading.availableData
                if availableData.isEmpty { break }
                send(decoder.decode(availableData))
                // Write input back to stdout
                destination.fileHandleForWriting.write(availableData)
            }
            send(decoder.finish())
            streamDrained.signal()
        }
        thread.qualityOfService = .userInitiated
        thread.start()
    }
    
    deinit {
        NSLog("OutputListener deinit")
    }
    
    public func write(text: String){
        if let data = text.data(using: .utf8) {
            stdinPipe.fileHandleForWriting.write(data)
        }
    }
    
    /// Sets up the "tee" of piped output, intercepting stdout then passing it through.
    public func openConsolePipe() {
        // Copy STDOUT file descriptor to outputPipe for writing strings back to STDOUT
        dup2(stdoutFileDescriptor, outputPipe.fileHandleForWriting.fileDescriptor)
        dup2(stderrFileDescriptor, outputErrorPipe.fileHandleForWriting.fileDescriptor)
        
        // Intercept STDOUT with inputPipe
        dup2(inputPipe.fileHandleForWriting.fileDescriptor, STDOUT_FILENO)
        dup2(inputErrorPipe.fileHandleForWriting.fileDescriptor, STDERR_FILENO)
        
        dup2(stdinPipe.fileHandleForReading.fileDescriptor, stdinFileDescriptor)
    }
    
    /// Tears down the "tee" of piped output, and waits until all output has been passed to the callbacks.
    /// Must not be called from the callbacks.
    public func closeConsolePipe() {
        fflush(stdout)
        fflush(stderr)
        
        // Restoring the original descriptors and closing our write ends makes the readers reach end of file
        dup2(outputPipe.fileHandleForWriting.fileDescriptor, STDOUT_FILENO)
        dup2(outputErrorPipe.fileHandleForWriting.fileDescriptor, STDERR_FILENO)
        inputPipe.fileHandleForWriting.closeFile()
        inputErrorPipe.fileHandleForWriting.closeFile()
        
        // The timeout only matters if something else still holds a write end
        let deadline = DispatchTime.now() + 10
        for _ in 0..<2 {
            _ = streamDrained.wait(timeout: deadline)
        }
    }
    
}
