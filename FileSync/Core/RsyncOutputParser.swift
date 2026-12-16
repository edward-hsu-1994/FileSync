//
//  RsyncOutputParser.swift
//  FileSync
//
//  Created by Edward Hsu on 2026/6/18.
//

import Foundation

/// Pure parser for `rsync --info=progress2` stdout chunks and line output.
nonisolated enum RsyncOutputParser: Sendable {
    /// Result of parsing a single complete output line from `rsync`.
    struct ParsedLine: Sendable, Equatable {
        let progress: Double?
        let fileMessage: String?
    }

    /// Appends `data` to `buffer`, splits on CR (`\r`, 13) or LF (`\n`, 10),
    /// decodes non-empty UTF-8 lines, and leaves any incomplete trailing bytes in `buffer`.
    static func extractLines(from buffer: inout [UInt8], appending data: Data) -> [String] {
        guard !data.isEmpty else { return [] }

        var lines: [String] = []
        for byte in data {
            if byte == 10 || byte == 13 {
                if !buffer.isEmpty {
                    let line = String(decoding: buffer, as: UTF8.self)
                    lines.append(line)
                    buffer.removeAll(keepingCapacity: true)
                }
            } else {
                buffer.append(byte)
            }
        }
        return lines
    }

    /// Flushes any remaining bytes in `buffer` that did not end with a CR/LF terminator.
    static func flushRemainingLine(from buffer: inout [UInt8]) -> String? {
        guard !buffer.isEmpty else { return nil }
        let line = String(decoding: buffer, as: UTF8.self)
        buffer.removeAll(keepingCapacity: false)
        return line
    }

    /// Parses a single `rsync` line into a clamped progress value (`0.0...1.0`) and/or a file message.
    static func parseLine(_ line: String) -> ParsedLine {
        var progress: Double?
        if let match = line.firstMatch(of: #/^\s*[\d,]+\s+(\d+)%\s+[\d.]+(?:[kMGTPE]?i?B\/s)\s+\d+:\d{2}:\d{2}(?:\s|$)/#),
           let percentValue = Double(match.1) {
            progress = min(max(percentValue / 100.0, 0.0), 1.0)
        }

        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        let isMetadataLine = trimmed.hasPrefix("building file list")
            || trimmed.hasPrefix("sending incremental file list")
            || trimmed.wholeMatch(of: #/^sent [\d,]+ bytes\b.*/#) != nil
            || trimmed.hasPrefix("total size is ")
            || trimmed.contains(#/\bxfr#\d+,\s*(?:to|ir)-chk=\d+\/\d+\b/#)

        let fileMessage: String?
        if !trimmed.isEmpty,
           trimmed != "./",
           progress == nil,
           !isMetadataLine {
            fileMessage = trimmed
        } else {
            fileMessage = nil
        }

        return ParsedLine(progress: progress, fileMessage: fileMessage)
    }
}
