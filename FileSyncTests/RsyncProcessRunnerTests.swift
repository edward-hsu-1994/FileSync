//
//  RsyncProcessRunnerTests.swift
//  FileSyncTests
//

import Foundation
import Synchronization
import Testing
@testable import FileSync

struct RsyncProcessRunnerTests {
    private func makeTempExecutionFixtures(scriptBody: String) throws -> (baseURL: URL, srcURL: URL, dstURL: URL, scriptURL: URL) {
        let baseURL = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("FileSyncRunnerTests-\(UUID().uuidString)")
        let srcURL = baseURL.appendingPathComponent("src")
        let dstURL = baseURL.appendingPathComponent("dst")
        let scriptURL = baseURL.appendingPathComponent("dummy_rsync.sh")

        try FileManager.default.createDirectory(at: srcURL, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: dstURL, withIntermediateDirectories: true)
        try scriptBody.write(to: scriptURL, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path)

        return (baseURL, srcURL, dstURL, scriptURL)
    }

    @Test
    func preLaunchCancelEmitsStoppedPromptlyWithoutWaitingForScript() async throws {
        let fixtures = try makeTempExecutionFixtures(scriptBody: "#!/bin/sh\nsleep 5\n")
        defer { try? FileManager.default.removeItem(at: fixtures.baseURL) }

        let runner = RsyncProcessRunner()
        let taskId = UUID()
        let firstRunToken = UUID()
        let request = SyncExecutionRequest(
            taskId: taskId,
            runToken: firstRunToken,
            source: SyncTaskPath(path: fixtures.srcURL.path),
            target: SyncTaskPath(path: fixtures.dstURL.path),
            isIncremental: true,
            executableURL: fixtures.scriptURL
        )

        let events = Mutex<[SyncExecutionEvent]>([])
        let clock = ContinuousClock()
        let start = clock.now

        let runTask = Task {
            await runner.run(request: request) { event in
                events.withLock { $0.append(event) }
            }
        }
        runner.cancel(runToken: firstRunToken)
        await runTask.value

        let elapsed = clock.now - start
        let recorded = events.withLock { $0 }
        #expect(recorded == [.stopped])
        #expect(elapsed < .seconds(2))

        // Subsequent run for the same taskId with a fresh runToken must complete normally using bundled rsync.
        let sampleFile = fixtures.srcURL.appendingPathComponent("hello.txt")
        try "hello".write(to: sampleFile, atomically: true, encoding: .utf8)

        let secondEvents = Mutex<[SyncExecutionEvent]>([])
        await runner.run(
            request: SyncExecutionRequest(
                taskId: taskId,
                runToken: UUID(),
                source: SyncTaskPath(path: fixtures.srcURL.path),
                target: SyncTaskPath(path: fixtures.dstURL.path),
                isIncremental: true
            )
        ) { event in
            secondEvents.withLock { $0.append(event) }
        }
        let secondRecorded = secondEvents.withLock { $0 }
        #expect(secondRecorded.last == .completed)
        #expect(!secondRecorded.contains(.stopped))
        #expect(FileManager.default.fileExists(atPath: fixtures.dstURL.appendingPathComponent("hello.txt").path))
    }

    @Test
    func preflightValidationReportsInvalidSourceDestinationAndMissingHelper() async throws {
        let fixtures = try makeTempExecutionFixtures(scriptBody: "#!/bin/sh\nexit 0\n")
        defer { try? FileManager.default.removeItem(at: fixtures.baseURL) }

        let runner = RsyncProcessRunner()
        let missingDir = fixtures.baseURL.appendingPathComponent("missing").path

        // Missing source
        let srcEvents = Mutex<[SyncExecutionEvent]>([])
        await runner.run(
            request: SyncExecutionRequest(
                taskId: UUID(),
                source: SyncTaskPath(path: missingDir),
                target: SyncTaskPath(path: fixtures.dstURL.path),
                isIncremental: true,
                executableURL: fixtures.scriptURL
            )
        ) { event in
            srcEvents.withLock { $0.append(event) }
        }
        #expect(srcEvents.withLock { $0 } == [.failed(.sourceInvalid(missingDir))])

        // Missing destination
        let dstEvents = Mutex<[SyncExecutionEvent]>([])
        await runner.run(
            request: SyncExecutionRequest(
                taskId: UUID(),
                source: SyncTaskPath(path: fixtures.srcURL.path),
                target: SyncTaskPath(path: missingDir),
                isIncremental: true,
                executableURL: fixtures.scriptURL
            )
        ) { event in
            dstEvents.withLock { $0.append(event) }
        }
        #expect(dstEvents.withLock { $0 } == [.failed(.destinationInvalid(missingDir))])

        // Missing helper executable
        let missingHelper = fixtures.baseURL.appendingPathComponent("missing_rsync")
        let helperEvents = Mutex<[SyncExecutionEvent]>([])
        await runner.run(
            request: SyncExecutionRequest(
                taskId: UUID(),
                source: SyncTaskPath(path: fixtures.srcURL.path),
                target: SyncTaskPath(path: fixtures.dstURL.path),
                isIncremental: true,
                executableURL: missingHelper
            )
        ) { event in
            helperEvents.withLock { $0.append(event) }
        }
        #expect(helperEvents.withLock { $0 } == [.failed(.rsyncHelperNotFound(missingHelper.path))])
    }

    @Test
    func terminalEventPrefersCompletedWhenExitStatusIsZeroEvenIfCancelled() {
        #expect(
            RsyncProcessRunner.terminalEvent(exitStatus: 0, isCancelled: true, stderrSummary: "ignored") == .completed
        )
        #expect(
            RsyncProcessRunner.terminalEvent(exitStatus: 1, isCancelled: true, stderrSummary: "terminated") == .stopped
        )
        #expect(
            RsyncProcessRunner.terminalEvent(exitStatus: 1, isCancelled: false, stderrSummary: "boom")
                == .failed(.processFailed(exitCode: 1, stderr: "boom"))
        )
    }

    @Test
    func postExitCancelOnZeroExitRunEmitsCompletedAndAllowsSubsequentRun() async throws {
        let baseURL = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("FileSyncRunnerTests-\(UUID().uuidString)")
        let srcURL = baseURL.appendingPathComponent("src")
        let dstURL = baseURL.appendingPathComponent("dst")
        try FileManager.default.createDirectory(at: srcURL, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: dstURL, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: baseURL) }

        try "first".write(to: srcURL.appendingPathComponent("file1.txt"), atomically: true, encoding: .utf8)

        let runner = RsyncProcessRunner()
        let taskId = UUID()
        let firstRunToken = UUID()
        let firstEvents = Mutex<[SyncExecutionEvent]>([])

        await runner.run(
            request: SyncExecutionRequest(
                taskId: taskId,
                runToken: firstRunToken,
                source: SyncTaskPath(path: srcURL.path),
                target: SyncTaskPath(path: dstURL.path),
                isIncremental: true
            )
        ) { event in
            firstEvents.withLock { $0.append(event) }
        }

        // Simulate cancel(runToken:) arriving after the process exited 0.
        runner.cancel(runToken: firstRunToken)
        #expect(firstEvents.withLock { $0 }.last == .completed)
        #expect(!firstEvents.withLock { $0 }.contains(.stopped))

        // Subsequent run for the same taskId with a fresh runToken must still succeed.
        try "second".write(to: srcURL.appendingPathComponent("file2.txt"), atomically: true, encoding: .utf8)
        let secondEvents = Mutex<[SyncExecutionEvent]>([])
        await runner.run(
            request: SyncExecutionRequest(
                taskId: taskId,
                runToken: UUID(),
                source: SyncTaskPath(path: srcURL.path),
                target: SyncTaskPath(path: dstURL.path),
                isIncremental: true
            )
        ) { event in
            secondEvents.withLock { $0.append(event) }
        }

        let secondRecorded = secondEvents.withLock { $0 }
        #expect(secondRecorded.last == .completed)
        #expect(!secondRecorded.contains(.stopped))
        #expect(FileManager.default.fileExists(atPath: dstURL.appendingPathComponent("file2.txt").path))
    }

    @Test
    func drainsAllMultiChunkStdoutLinesStrictlyBeforeCompletedEvent() async throws {
        let baseURL = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("FileSyncRunnerTests-\(UUID().uuidString)")
        let srcURL = baseURL.appendingPathComponent("src")
        let dstURL = baseURL.appendingPathComponent("dst")
        try FileManager.default.createDirectory(at: srcURL, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: dstURL, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: baseURL) }

        let fileCount = 120
        let payload = String(repeating: "a", count: 512)
        for index in 1...fileCount {
            let name = String(format: "item-%03d.txt", index)
            try payload.write(to: srcURL.appendingPathComponent(name), atomically: true, encoding: .utf8)
        }

        let runner = RsyncProcessRunner()
        let events = Mutex<[SyncExecutionEvent]>([])

        await runner.run(
            request: SyncExecutionRequest(
                taskId: UUID(),
                runToken: UUID(),
                source: SyncTaskPath(path: srcURL.path),
                target: SyncTaskPath(path: dstURL.path),
                isIncremental: true
            )
        ) { event in
            events.withLock { $0.append(event) }
        }

        let recorded = events.withLock { $0 }
        #expect(recorded.last == .completed)
        #expect(recorded.count(where: { $0 == .completed }) == 1)

        let syncedFiles = Set(recorded.compactMap { event -> String? in
            if case .syncingFile(let name) = event {
                return name
            }
            return nil
        })
        for index in 1...fileCount {
            let expectedName = String(format: "item-%03d.txt", index)
            #expect(syncedFiles.contains(expectedName))
            #expect(FileManager.default.fileExists(atPath: dstURL.appendingPathComponent(expectedName).path))
        }
    }

    @Test
    func drainsStdoutAndStderrBeforeEmittingFailureOnUnreadableFiles() async throws {
        let baseURL = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("FileSyncRunnerTests-\(UUID().uuidString)")
        let srcURL = baseURL.appendingPathComponent("src")
        let dstURL = baseURL.appendingPathComponent("dst")
        try FileManager.default.createDirectory(at: srcURL, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: dstURL, withIntermediateDirectories: true)

        var lockedURLs: [URL] = []
        defer {
            for url in lockedURLs {
                try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: url.path)
            }
            try? FileManager.default.removeItem(at: baseURL)
        }

        for index in 1...30 {
            let okURL = srcURL.appendingPathComponent(String(format: "readable-%02d.txt", index))
            try "ok-\(index)".write(to: okURL, atomically: true, encoding: .utf8)
        }
        for index in 1...15 {
            let lockedURL = srcURL.appendingPathComponent(String(format: "locked-%02d.txt", index))
            try "secret-\(index)".write(to: lockedURL, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: lockedURL.path)
            lockedURLs.append(lockedURL)
        }

        let runner = RsyncProcessRunner()
        let events = Mutex<[SyncExecutionEvent]>([])

        await runner.run(
            request: SyncExecutionRequest(
                taskId: UUID(),
                runToken: UUID(),
                source: SyncTaskPath(path: srcURL.path),
                target: SyncTaskPath(path: dstURL.path),
                isIncremental: true
            )
        ) { event in
            events.withLock { $0.append(event) }
        }

        let recorded = events.withLock { $0 }
        guard case .failed(.partialTransfer(let stderr)) = recorded.last else {
            Issue.record("Expected terminal .failed(.partialTransfer), got \(String(describing: recorded.last))")
            return
        }
        #expect(stderr.localizedCaseInsensitiveContains("permission denied"))
        #expect(stderr.contains("locked-01.txt"))
        #expect(stderr.contains("locked-15.txt"))

        let syncedFiles = Set(recorded.compactMap { event -> String? in
            if case .syncingFile(let name) = event {
                return name
            }
            return nil
        })
        #expect(syncedFiles.contains("readable-01.txt"))
        #expect(syncedFiles.contains("readable-30.txt"))
    }

    @Test
    func pipeOutputCollectorPreservesSmallStderrVerbatim() {
        let collector = PipeOutputCollector()
        collector.appendStderr(Data("  rsync: warning line 1\n".utf8))
        collector.appendStderr(Data("rsync: error line 2\n  ".utf8))

        #expect(collector.errorSummary() == "rsync: warning line 1\nrsync: error line 2")
    }

    @Test
    func pipeOutputCollectorBoundsHugeMultiByteStderrAndPreservesValidUTF8Tail() {
        let collector = PipeOutputCollector()
        let fullPayload = (1...2500)
            .map { String(format: "錯誤訊息-%04d-中文測試內容", $0) }
            .joined(separator: "\n") + "\n"
        let bytes = Array(fullPayload.utf8)
        #expect(bytes.count > 64 * 1024)

        // Feed in small prime-sized chunks to split multi-byte UTF-8 characters across chunk boundaries.
        var offset = 0
        let chunkSize = 13
        while offset < bytes.count {
            let end = min(offset + chunkSize, bytes.count)
            collector.appendStderr(Data(bytes[offset..<end]))
            offset = end
        }

        let summary = collector.errorSummary()
        #expect(summary.hasPrefix(PipeOutputCollector.truncationMarker))
        #expect(summary.utf8.count <= PipeOutputCollector.maxSummaryBytes)
        #expect(!summary.contains("\u{FFFD}"))
        #expect(summary.contains("錯誤訊息-2500-中文測試內容"))
        #expect(!summary.contains("錯誤訊息-0001-中文測試內容"))

        let bodyLines = summary
            .dropFirst(PipeOutputCollector.truncationMarker.count)
            .components(separatedBy: "\n")
        #expect(bodyLines.count <= PipeOutputCollector.maxSummaryLines)

        // Single huge line with multi-byte UTF-8 characters must also stay bounded cleanly.
        let singleLineCollector = PipeOutputCollector()
        let hugeLine = String(repeating: "漢", count: 4000)
        singleLineCollector.appendStderr(Data(hugeLine.utf8))
        let singleSummary = singleLineCollector.errorSummary()
        #expect(singleSummary.hasPrefix(PipeOutputCollector.truncationMarker))
        #expect(singleSummary.utf8.count <= PipeOutputCollector.maxSummaryBytes)
        #expect(!singleSummary.contains("\u{FFFD}"))
    }

    @Test
    func boundsHugeStderrFromFailingRsyncProcess() async throws {
        let baseURL = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("FileSyncRunnerTests-\(UUID().uuidString)")
        let srcURL = baseURL.appendingPathComponent("src")
        let dstURL = baseURL.appendingPathComponent("dst")
        try FileManager.default.createDirectory(at: srcURL, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: dstURL, withIntermediateDirectories: true)

        var lockedURLs: [URL] = []
        defer {
            for url in lockedURLs {
                try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: url.path)
            }
            try? FileManager.default.removeItem(at: baseURL)
        }

        let longSuffix = String(repeating: "x", count: 140)
        for index in 1...80 {
            let lockedURL = srcURL.appendingPathComponent(String(format: "unreadable-%03d-%@.txt", index, longSuffix))
            try "locked".write(to: lockedURL, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: lockedURL.path)
            lockedURLs.append(lockedURL)
        }

        let runner = RsyncProcessRunner()
        let events = Mutex<[SyncExecutionEvent]>([])

        await runner.run(
            request: SyncExecutionRequest(
                taskId: UUID(),
                runToken: UUID(),
                source: SyncTaskPath(path: srcURL.path),
                target: SyncTaskPath(path: dstURL.path),
                isIncremental: true
            )
        ) { event in
            events.withLock { $0.append(event) }
        }

        let recorded = events.withLock { $0 }
        guard case .failed(.partialTransfer(let stderr)) = recorded.last else {
            Issue.record("Expected terminal .failed(.partialTransfer), got \(String(describing: recorded.last))")
            return
        }
        #expect(stderr.hasPrefix(PipeOutputCollector.truncationMarker))
        #expect(stderr.utf8.count <= PipeOutputCollector.maxSummaryBytes)
        #expect(!stderr.contains("unreadable-001-"))

        let bodyLines = stderr
            .dropFirst(PipeOutputCollector.truncationMarker.count)
            .components(separatedBy: "\n")
        #expect(bodyLines.count <= PipeOutputCollector.maxSummaryLines)
    }

    @Test
    func terminalEventDistinguishesExitCodes23And24AndLocalizedMessages() {
        // Exit 24 (vanished source files) emits .completedWithWarning even if cancel raced after exit.
        #expect(
            RsyncProcessRunner.terminalEvent(exitStatus: 24, isCancelled: false, stderrSummary: "vanished")
                == .completedWithWarning(L10n.syncCompletedVanishedFiles)
        )
        #expect(
            RsyncProcessRunner.terminalEvent(exitStatus: 24, isCancelled: true, stderrSummary: "vanished")
                == .completedWithWarning(L10n.syncCompletedVanishedFiles)
        )

        // Exit 23 (partial transfer) emits .failed(.partialTransfer) when not cancelled, or .stopped when cancelled.
        #expect(
            RsyncProcessRunner.terminalEvent(exitStatus: 23, isCancelled: false, stderrSummary: "permission denied")
                == .failed(.partialTransfer(stderr: "permission denied"))
        )
        #expect(
            RsyncProcessRunner.terminalEvent(exitStatus: 23, isCancelled: true, stderrSummary: "permission denied")
                == .stopped
        )

        // Localized messages for partialTransfer and processFailed(23, empty stderr)
        #expect(
            SyncExecutionError.partialTransfer(stderr: "  ").localizedMessage == L10n.errorSyncPartialTransfer
        )
        #expect(
            SyncExecutionError.partialTransfer(stderr: "rsync: read error\n").localizedMessage
                == "\(L10n.errorSyncPartialTransfer)\nrsync: read error"
        )
        #expect(
            SyncExecutionError.processFailed(exitCode: 23, stderr: "  ").localizedMessage
                == L10n.errorSyncPartialTransfer
        )
        #expect(
            SyncExecutionError.processFailed(exitCode: 23, stderr: "permission denied").localizedMessage
                == "permission denied"
        )
    }

    @Test
    func awaitPipeEOFsTimesOutWhenWriteEndsStayOpenAndDrainsPreTimeoutOutput() async throws {
        #expect(RsyncProcessRunner().configuredEofDrainTimeout == .seconds(2))
        #expect(RsyncProcessRunner(eofDrainTimeout: .milliseconds(200)).configuredEofDrainTimeout == .milliseconds(200))

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        defer {
            try? stdoutPipe.fileHandleForWriting.close()
            try? stderrPipe.fileHandleForWriting.close()
        }

        let outputHandle = stdoutPipe.fileHandleForReading
        let errorHandle = stderrPipe.fileHandleForReading
        let stdoutReader = PipeReadState(handle: outputHandle)
        let stderrReader = PipeReadState(handle: errorHandle)
        let collector = PipeOutputCollector()
        let stdoutEOF = PipeEOFSignal()
        let stderrEOF = PipeEOFSignal()

        defer {
            stdoutReader.forceClose()
            stderrReader.forceClose()
            stdoutEOF.markEOF()
            stderrEOF.markEOF()
        }

        let drainedMessages = Mutex<[String]>([])
        let startedState = Mutex<(ready: Bool, continuation: CheckedContinuation<Void, Never>?)>((false, nil))

        outputHandle.readabilityHandler = { _ in
            switch stdoutReader.readNextChunk() {
            case .alreadyClosed:
                return
            case .eof:
                stdoutEOF.markEOF()
            case .data(let data):
                let parsedLines = collector.appendStdout(data)
                let messages = parsedLines.compactMap(\.fileMessage)
                if !messages.isEmpty {
                    drainedMessages.withLock { $0.append(contentsOf: messages) }
                    if messages.contains("started") {
                        let cont = startedState.withLock { state -> CheckedContinuation<Void, Never>? in
                            guard !state.ready else { return nil }
                            state.ready = true
                            let existing = state.continuation
                            state.continuation = nil
                            return existing
                        }
                        cont?.resume()
                    }
                }
            }
        }

        errorHandle.readabilityHandler = { _ in
            switch stderrReader.readNextChunk() {
            case .alreadyClosed:
                return
            case .eof:
                stderrEOF.markEOF()
            case .data(let data):
                collector.appendStderr(data)
            }
        }

        // Write pre-timeout stdout data while keeping BOTH write ends open to simulate a lingering descendant.
        try stdoutPipe.fileHandleForWriting.write(contentsOf: Data("started\n".utf8))

        await withCheckedContinuation { continuation in
            let alreadyReady = startedState.withLock { state -> Bool in
                if state.ready { return true }
                state.continuation = continuation
                return false
            }
            if alreadyReady {
                continuation.resume()
            }
        }

        let clock = ContinuousClock()
        let start = clock.now
        await RsyncProcessRunner.awaitPipeEOFs(
            stdoutReader: stdoutReader,
            stderrReader: stderrReader,
            stdoutEOF: stdoutEOF,
            stderrEOF: stderrEOF,
            timeout: .milliseconds(200)
        )
        let elapsed = clock.now - start

        #expect(elapsed >= .milliseconds(200))
        #expect(elapsed < .seconds(2))
        #expect(stdoutReader.isClosed == true)
        #expect(stderrReader.isClosed == true)
        #expect(stdoutEOF.isEOF == true)
        #expect(stderrEOF.isEOF == true)
        #expect(drainedMessages.withLock { $0 }.contains("started"))
    }

    @Test
    func awaitPipeEOFsReturnsImmediatelyWhenWriteEndsClosePromptly() async throws {
        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()

        let outputHandle = stdoutPipe.fileHandleForReading
        let errorHandle = stderrPipe.fileHandleForReading
        let stdoutReader = PipeReadState(handle: outputHandle)
        let stderrReader = PipeReadState(handle: errorHandle)
        let collector = PipeOutputCollector()
        let stdoutEOF = PipeEOFSignal()
        let stderrEOF = PipeEOFSignal()

        defer {
            try? stdoutPipe.fileHandleForWriting.close()
            try? stderrPipe.fileHandleForWriting.close()
            stdoutReader.forceClose()
            stderrReader.forceClose()
            stdoutEOF.markEOF()
            stderrEOF.markEOF()
        }

        let drainedMessages = Mutex<[String]>([])

        outputHandle.readabilityHandler = { _ in
            switch stdoutReader.readNextChunk() {
            case .alreadyClosed:
                return
            case .eof:
                stdoutEOF.markEOF()
            case .data(let data):
                let parsedLines = collector.appendStdout(data)
                let messages = parsedLines.compactMap(\.fileMessage)
                if !messages.isEmpty {
                    drainedMessages.withLock { $0.append(contentsOf: messages) }
                }
            }
        }

        errorHandle.readabilityHandler = { _ in
            switch stderrReader.readNextChunk() {
            case .alreadyClosed:
                return
            case .eof:
                stderrEOF.markEOF()
            case .data(let data):
                collector.appendStderr(data)
            }
        }

        try stdoutPipe.fileHandleForWriting.write(contentsOf: Data("done\n".utf8))
        try stdoutPipe.fileHandleForWriting.close()
        try stderrPipe.fileHandleForWriting.close()

        let clock = ContinuousClock()
        let start = clock.now
        await RsyncProcessRunner.awaitPipeEOFs(
            stdoutReader: stdoutReader,
            stderrReader: stderrReader,
            stdoutEOF: stdoutEOF,
            stderrEOF: stderrEOF,
            timeout: .seconds(5)
        )
        let elapsed = clock.now - start

        #expect(elapsed < .seconds(1))
        #expect(stdoutReader.isClosed == true)
        #expect(stderrReader.isClosed == true)
        #expect(stdoutEOF.isEOF == true)
        #expect(stderrEOF.isEOF == true)
        #expect(drainedMessages.withLock { $0 }.contains("done"))
    }

    @Test
    func clearCancellationAndPreLaunchCancelRunLeaveNoLingeringTokens() async throws {
        let baseURL = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("FileSyncRunnerTests-\(UUID().uuidString)")
        let srcURL = baseURL.appendingPathComponent("src")
        let dstURL = baseURL.appendingPathComponent("dst")
        try FileManager.default.createDirectory(at: srcURL, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: dstURL, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: baseURL) }

        try "hello".write(to: srcURL.appendingPathComponent("sample.txt"), atomically: true, encoding: .utf8)

        let runner = RsyncProcessRunner()
        #expect(runner.cancelledRunTokenCount == 0)

        let clearedToken = UUID()
        runner.cancel(runToken: clearedToken)
        #expect(runner.cancelledRunTokenCount == 1)

        runner.clearCancellation(runToken: clearedToken)
        #expect(runner.cancelledRunTokenCount == 0)

        let clearedRunEvents = Mutex<[SyncExecutionEvent]>([])
        await runner.run(
            request: SyncExecutionRequest(
                taskId: UUID(),
                runToken: clearedToken,
                source: SyncTaskPath(path: srcURL.path),
                target: SyncTaskPath(path: dstURL.path),
                isIncremental: true
            )
        ) { event in
            clearedRunEvents.withLock { $0.append(event) }
        }
        #expect(clearedRunEvents.withLock { $0 }.last == .completed)
        #expect(runner.cancelledRunTokenCount == 0)
        #expect(FileManager.default.fileExists(atPath: dstURL.appendingPathComponent("sample.txt").path))

        let preCancelledToken = UUID()
        runner.cancel(runToken: preCancelledToken)
        #expect(runner.cancelledRunTokenCount == 1)

        let cancelledRunEvents = Mutex<[SyncExecutionEvent]>([])
        await runner.run(
            request: SyncExecutionRequest(
                taskId: UUID(),
                runToken: preCancelledToken,
                source: SyncTaskPath(path: srcURL.path),
                target: SyncTaskPath(path: dstURL.path),
                isIncremental: true
            )
        ) { event in
            cancelledRunEvents.withLock { $0.append(event) }
        }
        #expect(cancelledRunEvents.withLock { $0 } == [.stopped])
        #expect(runner.cancelledRunTokenCount == 0)
    }
}
