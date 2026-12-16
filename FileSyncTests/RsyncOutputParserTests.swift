//
//  RsyncOutputParserTests.swift
//  FileSyncTests
//

import Foundation
import Testing
@testable import FileSync

struct RsyncOutputParserTests {
    @Test(
        arguments: [
            ("      1,024   0%    0.00kB/s    0:00:00 (xfr#1, to-chk=10/11)", 0.0),
            ("     42,000  42%  120.50kB/s    0:00:02", 0.42),
            ("    100,000 100%   1.23MB/s    0:00:05 (xfr#10, to-chk=0/10)", 1.0),
            ("    200,000 150%   9.99MB/s    0:00:01", 1.0),
            ("    100,000  75%  500.00kB/s    0:00:01 (xfr#3, to-chk=1/4)", 0.75)
        ]
    )
    func parsesAndClampsProgressPercentages(line: String, expectedProgress: Double) {
        let parsed = RsyncOutputParser.parseLine(line)
        #expect(parsed.progress == expectedProgress)
        #expect(parsed.fileMessage == nil)
    }

    @Test
    func extractsLinesAcrossCRAndLFChunkBoundaries() {
        var buffer: [UInt8] = []

        let chunk1 = Data("documents/re".utf8)
        let lines1 = RsyncOutputParser.extractLines(from: &buffer, appending: chunk1)
        #expect(lines1.isEmpty)

        let chunk2 = Data("port.pdf\r    512  50%    1.00kB/s\n\r\nphotos/img.png\npartial_tail".utf8)
        let lines2 = RsyncOutputParser.extractLines(from: &buffer, appending: chunk2)
        #expect(lines2 == [
            "documents/report.pdf",
            "    512  50%    1.00kB/s",
            "photos/img.png"
        ])

        let emptyAppend = RsyncOutputParser.extractLines(from: &buffer, appending: Data())
        #expect(emptyAppend.isEmpty)

        let flushed = RsyncOutputParser.flushRemainingLine(from: &buffer)
        #expect(flushed == "partial_tail")
        #expect(RsyncOutputParser.flushRemainingLine(from: &buffer) == nil)
    }

    @Test(
        arguments: [
            "",
            "   \t  ",
            "./",
            "building file list ... done",
            "sending incremental file list",
            "sent 1,234 bytes  received 56 bytes  2,580.00 bytes/sec",
            "total size is 1,048,576  speedup is 812.85",
            "xfr#1, to-chk=0/5",
            "xfr#2, ir-chk=3/10",
            "    512  50%    1.00kB/s    0:00:00"
        ]
    )
    func filtersRsyncMetadataAndBlankLines(line: String) {
        let parsed = RsyncOutputParser.parseLine(line)
        #expect(parsed.fileMessage == nil)
    }

    @Test
    func extractsTrimmedFilePathMessages() {
        let parsed = RsyncOutputParser.parseLine("  subfolder/archive.zip  ")
        #expect(parsed.progress == nil)
        #expect(parsed.fileMessage == "subfolder/archive.zip")
    }

    @Test(
        arguments: [
            ("report_50%.pdf", "report_50%.pdf"),
            ("100% done.txt", "100% done.txt"),
            ("notes/sent items/summary.txt", "notes/sent items/summary.txt"),
            ("sent items/doc.txt", "sent items/doc.txt"),
            ("docs/total size is small.md", "docs/total size is small.md"),
            ("  subfolder/100% archive.zip  ", "subfolder/100% archive.zip"),
            ("123 50% report.pdf", "123 50% report.pdf"),
            ("2026 100% bonus.xlsx", "2026 100% bonus.xlsx"),
            ("foo to-chk=1.txt", "foo to-chk=1.txt")
        ]
    )
    func preservesFilenamesContainingPercentagesOrMetadataSubstrings(line: String, expectedFilename: String) {
        let parsed = RsyncOutputParser.parseLine(line)
        #expect(parsed.progress == nil)
        #expect(parsed.fileMessage == expectedFilename)
    }
}
