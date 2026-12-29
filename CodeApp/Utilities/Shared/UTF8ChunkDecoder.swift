//
//  UTF8ChunkDecoder.swift
//  Code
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
            case 0x80...0xBF: continue  // Continuation byte: the character starts further back
            case 0xC2...0xDF: characterLength = 2
            case 0xE0...0xEF: characterLength = 3
            case 0xF0...0xF4: characterLength = 4
            default: return 0  // ASCII or never valid
            }
            let availableCount = index + 1
            return availableCount < characterLength ? availableCount : 0
        }
        return 0
    }
}
