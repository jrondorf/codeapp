//
//  LSPFrameAdaptor.swift
//  extension
//
//  Created by Ken Chung on 14/08/2024.
//

import Foundation

/// Converts between WebSocket messages (plain JSON) and the framed messages of a language server's stdio.
class LSPFrameAdaptor {
    var onSendToWebSocket: ((String) -> Void)?
    var onWriteToStdin: ((String) -> Void)?
    
    private static let lengthField = Data("Content-Length:".utf8)
    private static let headerEnd = Data("\r\n\r\n".utf8)
    
    /// Received bytes that have not been sent or skipped yet.
    private var buffer = Data()
    /// The length of the message at the start of `buffer`, or nil while its header has not been read.
    private var contentLength: Int?
    
    func receiveWebSocket(data: String){
        let message = "Content-Length: \(String(data.utf8.count))\r\n\r\n\(data)"
        onWriteToStdin?(message)
    }
    
    /// Accepts stdout split at any point, and sends each message once it is complete.
    /// Text outside of messages, such as log lines printed before a header, is skipped.
    func receiveStdout(data: String){
        buffer.append(contentsOf: data.utf8)
        while let message = nextMessage() {
            onSendToWebSocket?(message)
        }
    }
    
    /// Removes the first message from the buffer, if it is complete.
    private func nextMessage() -> String? {
        if contentLength == nil {
            contentLength = readHeader()
        }
        guard let length = contentLength, buffer.count >= length else { return nil }
        let message = String(decoding: buffer.prefix(length), as: UTF8.self)
        buffer = Data(buffer.dropFirst(length))
        contentLength = nil
        return message
    }
    
    /// Removes everything up to the end of the first header from the buffer and returns its content length.
    private func readHeader() -> Int? {
        while let end = buffer.range(of: Self.headerEnd) {
            let header = Data(buffer[..<end.lowerBound])
            buffer = Data(buffer[end.upperBound...])
            if let length = Self.contentLength(inHeader: header) {
                return length
            }
        }
        // Skip the text that can't belong to a header, keeping a field name that may have been split
        if let field = buffer.range(of: Self.lengthField, options: .backwards) {
            buffer = Data(buffer[field.lowerBound...])
        } else {
            buffer = Data(buffer.suffix(Self.lengthField.count - 1))
        }
        return nil
    }
    
    /// Reads the last `Content-Length` field, because `header` starts with any text printed before it.
    /// Other fields, such as `Content-Type`, are ignored.
    private static func contentLength(inHeader header: Data) -> Int? {
        guard let field = header.range(of: lengthField, options: .backwards) else { return nil }
        let value = String(decoding: header[field.upperBound...], as: UTF8.self)
            .components(separatedBy: "\r\n")[0]
            .trimmingCharacters(in: .whitespaces)
        guard let length = Int(value), length >= 0 else { return nil }
        return length
    }
}
