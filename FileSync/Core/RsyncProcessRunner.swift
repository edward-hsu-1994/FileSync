//
//  RsyncProcessRunner.swift
//  FileSync
//
//  Created by Edward Hsu on 2026/6/18.
//

import Foundation
import Synchronization

/// Errors produced during `rsync` preflight validation, launch, or execution.
nonisolated enum SyncExecutionError: Error, Sendable, Equatable {
    case sourceInvalid(String)
    case destinationInvalid(String)
    case rsyncHelperNotFound(String)
    case partialTransfer(stderr: String)
    case processFailed(exitCode: Int32, stderr: String)
    case launchFailed(String)

    /// User-facing localized error description using `L10n`.
    var localizedMessage: String {
        switch self {
        case .sourceInvalid(let path):
            return L10n.errorSourceInvalid(path)
        case .destinationInvalid(let path):
            return L10n.errorDestinationInvalid(path)
        case .rsyncHelperNotFound(let path):
            return L10n.errorRsyncNotFound(path)
        case .partialTransfer(let stderr):
            let trimmed = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? L10n.errorSyncPartialTransfer : "\(L10n.errorSyncPartialTransfer)\n\(trimmed)"
        case .processFailed(let exitCode, let stderr):
            let trimmed = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                return trimmed
            }
            return exitCode == 23 ? L10n.errorSyncPartialTransfer : L10n.errorSyncExitCode(exitCode)
        case .launchFailed(let reason):
            return L10n.errorLaunchRsync(reason)
        }
    }
}

/// Streamed execution events emitted by `SyncProcessRunning`.
nonisolated enum SyncExecutionEvent: Sendable, Equatable {
    case progress(Double)
    case syncingFile(String)
    case sourceBookmarkRefreshed(bookmark: Data, path: String?)
    case targetBookmarkRefreshed(bookmark: Data, path: String?)
    case completed
    case completedWithWarning(String)
    case stopped
    case failed(SyncExecutionError)
}

/// Input parameters required to execute a single `rsync` run.
nonisolated struct SyncExecutionRequest: Sendable {
    let taskId: UUID
    let runToken: UUID
    let source: SyncTaskPath
    let target: SyncTaskPath
    let isIncremental: Bool
    let executableURL: URL

    init(
        taskId: UUID,
        runToken: UUID = UUID(),
        source: SyncTaskPath,
        target: SyncTaskPath,
        isIncremental: Bool,
        executableURL: URL = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/rsync")
    ) {
        self.taskId = taskId
        self.runToken = runToken
        self.source = source
        self.target = target
        self.isIncremental = isIncremental
        self.executableURL = executableURL
    }
}

/// Abstraction over `rsync` process execution to allow deterministic mocking in tests.
nonisolated protocol SyncProcessRunning: Sendable {
    func run(request: SyncExecutionRequest, onEvent: @escaping @Sendable (SyncExecutionEvent) -> Void) async
    func cancel(runToken: UUID)
    func clearCancellation(runToken: UUID)
}

nonisolated extension SyncProcessRunning {
    func clearCancellation(runToken: UUID) {}
}

/// Thread-safe accumulator for `Pipe` stdout/stderr chunks backed by `Synchronization.Mutex`.
nonisolated final class PipeOutputCollector: Sendable {
    static let maxBufferedBytes = 8192
    static let maxSummaryLines = 20
    static let maxSummaryBytes = 4096
    static let truncationMarker = "... (earlier stderr truncated)\n"

    private struct PipeAccumulator {
        var stdoutBuffer: [UInt8] = []
        var stderrBuffer: [UInt8] = []
        var didTruncateStderr = false
    }

    private let state = Mutex(PipeAccumulator())

    func appendStdout(_ data: Data) -> [RsyncOutputParser.ParsedLine] {
        state.withLock { accumulator in
            let lines = RsyncOutputParser.extractLines(from: &accumulator.stdoutBuffer, appending: data)
            return lines.map { RsyncOutputParser.parseLine($0) }
        }
    }

    func flushRemainingStdout() -> RsyncOutputParser.ParsedLine? {
        state.withLock { accumulator in
            guard let line = RsyncOutputParser.flushRemainingLine(from: &accumulator.stdoutBuffer) else {
                return nil
            }
            return RsyncOutputParser.parseLine(line)
        }
    }

    func appendStderr(_ data: Data) {
        guard !data.isEmpty else { return }
        state.withLock { accumulator in
            if data.count >= Self.maxBufferedBytes {
                if !accumulator.stderrBuffer.isEmpty || data.count > Self.maxBufferedBytes {
                    accumulator.didTruncateStderr = true
                }
                accumulator.stderrBuffer = Self.trimLeadingContinuationBytes(
                    Array(data.suffix(Self.maxBufferedBytes))
                )
                return
            }

            accumulator.stderrBuffer.append(contentsOf: data)
            if accumulator.stderrBuffer.count > Self.maxBufferedBytes {
                accumulator.didTruncateStderr = true
                let excess = accumulator.stderrBuffer.count - Self.maxBufferedBytes
                var startIndex = excess
                while startIndex < accumulator.stderrBuffer.count,
                      (accumulator.stderrBuffer[startIndex] & 0xC0) == 0x80 {
                    startIndex += 1
                }
                accumulator.stderrBuffer.removeFirst(startIndex)
            }
        }
    }

    func errorSummary() -> String {
        let (buffer, didTruncateBuffer) = state.withLock { accumulator in
            (accumulator.stderrBuffer, accumulator.didTruncateStderr)
        }

        let decoded = String(decoding: buffer, as: UTF8.self)
        let trimmed = decoded.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }

        var lines = trimmed.components(separatedBy: "\n")
        var wasTruncated = didTruncateBuffer

        if lines.count > Self.maxSummaryLines {
            lines = Array(lines.suffix(Self.maxSummaryLines))
            wasTruncated = true
        }

        let markerByteCount = Self.truncationMarker.utf8.count
        let initialBudget = wasTruncated ? max(0, Self.maxSummaryBytes - markerByteCount) : Self.maxSummaryBytes

        var joined = lines.joined(separator: "\n")
        if joined.utf8.count > initialBudget {
            wasTruncated = true
            let truncatedBudget = max(0, Self.maxSummaryBytes - markerByteCount)
            while lines.count > 1 && lines.joined(separator: "\n").utf8.count > truncatedBudget {
                lines.removeFirst()
            }
            joined = lines.joined(separator: "\n")
            if joined.utf8.count > truncatedBudget {
                let tailBytes = Self.trimLeadingContinuationBytes(Array(joined.utf8.suffix(truncatedBudget)))
                joined = String(decoding: tailBytes, as: UTF8.self)
            }
        }

        if wasTruncated {
            return Self.truncationMarker + joined
        }
        return joined
    }

    private static func trimLeadingContinuationBytes(_ bytes: [UInt8]) -> [UInt8] {
        var startIndex = 0
        while startIndex < bytes.count, (bytes[startIndex] & 0xC0) == 0x80 {
            startIndex += 1
        }
        return startIndex == 0 ? bytes : Array(bytes[startIndex...])
    }
}

/// Concrete `SyncProcessRunning` implementation that resolves security-scoped bookmarks,
/// runs the bundled `rsync` binary, and streams parsed output events safely under Swift 6.
nonisolated final class RsyncProcessRunner: SyncProcessRunning, Sendable {
    private struct RunnerState {
        var activeProcesses: [UUID: Process] = [:]
        var cancelledRunTokens: Set<UUID> = []
    }

    private let state = Mutex(RunnerState())
    private let eofDrainTimeout: Duration

    internal init(eofDrainTimeout: Duration = .seconds(2)) {
        self.eofDrainTimeout = eofDrainTimeout
    }

    internal var cancelledRunTokenCount: Int {
        state.withLock { $0.cancelledRunTokens.count }
    }

    internal var configuredEofDrainTimeout: Duration {
        eofDrainTimeout
    }

    func run(request: SyncExecutionRequest, onEvent: @escaping @Sendable (SyncExecutionEvent) -> Void) async {
        // If cancellation arrived before run() started, stop immediately without launching.
        if consumeCancelled(runToken: request.runToken) {
            onEvent(.stopped)
            return
        }

        // Resolve security-scoped bookmarks and begin scoped access for both source and target.
        let sourceAccess = SecurityScopedBookmarkResolver.resolveAndStartAccess(
            path: request.source.path,
            bookmark: request.source.bookmark
        )
        defer { SecurityScopedBookmarkResolver.stopAccess(sourceAccess) }

        if let refreshed = sourceAccess.refreshedBookmark {
            onEvent(.sourceBookmarkRefreshed(bookmark: refreshed, path: sourceAccess.url.path))
        }

        let targetAccess = SecurityScopedBookmarkResolver.resolveAndStartAccess(
            path: request.target.path,
            bookmark: request.target.bookmark
        )
        defer { SecurityScopedBookmarkResolver.stopAccess(targetAccess) }

        if let refreshed = targetAccess.refreshedBookmark {
            onEvent(.targetBookmarkRefreshed(bookmark: refreshed, path: targetAccess.url.path))
        }

        // Verify source directory validity using resolved URL path.
        let resolvedSourcePath = sourceAccess.url.path
        var isDirSrc: ObjCBool = false
        let hasValidSourceInput = !request.source.path.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || sourceAccess.didResolveFromBookmark
        guard hasValidSourceInput,
              FileManager.default.fileExists(atPath: resolvedSourcePath, isDirectory: &isDirSrc),
              isDirSrc.boolValue else {
            if consumeCancelled(runToken: request.runToken) {
                onEvent(.stopped)
                return
            }
            let displayPath = sourceAccess.didResolveFromBookmark ? resolvedSourcePath : request.source.path
            onEvent(.failed(.sourceInvalid(displayPath)))
            return
        }

        // Verify destination directory validity using resolved URL path.
        let resolvedTargetPath = targetAccess.url.path
        var isDirDst: ObjCBool = false
        let hasValidTargetInput = !request.target.path.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || targetAccess.didResolveFromBookmark
        guard hasValidTargetInput,
              FileManager.default.fileExists(atPath: resolvedTargetPath, isDirectory: &isDirDst),
              isDirDst.boolValue else {
            if consumeCancelled(runToken: request.runToken) {
                onEvent(.stopped)
                return
            }
            let displayPath = targetAccess.didResolveFromBookmark ? resolvedTargetPath : request.target.path
            onEvent(.failed(.destinationInvalid(displayPath)))
            return
        }

        // Verify bundled rsync helper binary exists.
        guard FileManager.default.fileExists(atPath: request.executableURL.path) else {
            if consumeCancelled(runToken: request.runToken) {
                onEvent(.stopped)
                return
            }
            onEvent(.failed(.rsyncHelperNotFound(request.executableURL.path)))
            return
        }

        let process = Process()
        process.executableURL = request.executableURL

        // Standardize resolved directory paths with trailing slashes so rsync syncs folder contents.
        var src = resolvedSourcePath
        if !src.hasSuffix("/") {
            src += "/"
        }
        var dst = resolvedTargetPath
        if !dst.hasSuffix("/") {
            dst += "/"
        }

        var arguments = ["-av", "--info=progress2", "--outbuf=N"]
        if !request.isIncremental {
            arguments.append("--delete")
            arguments.append("--exclude=._*")
        }
        arguments.append(src)
        arguments.append(dst)
        process.arguments = arguments

        let outputPipe = Pipe()
        let errorPipe = Pipe()
        process.standardOutput = outputPipe
        process.standardError = errorPipe

        let outputHandle = outputPipe.fileHandleForReading
        let errorHandle = errorPipe.fileHandleForReading
        let stdoutReader = PipeReadState(handle: outputHandle)
        let stderrReader = PipeReadState(handle: errorHandle)
        let collector = PipeOutputCollector()
        let stdoutEOF = PipeEOFSignal()
        let stderrEOF = PipeEOFSignal()

        outputHandle.readabilityHandler = { _ in
            switch stdoutReader.readNextChunk() {
            case .alreadyClosed:
                return
            case .eof:
                stdoutEOF.markEOF()
            case .data(let data):
                let parsedLines = collector.appendStdout(data)
                Self.emitParsedLines(parsedLines, onEvent: onEvent)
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

        defer {
            stdoutReader.forceClose()
            stderrReader.forceClose()
            stdoutEOF.markEOF()
            stderrEOF.markEOF()
            state.withLock { state in
                _ = state.activeProcesses.removeValue(forKey: request.runToken)
                _ = state.cancelledRunTokens.remove(request.runToken)
            }
        }

        let terminationState = Mutex<(continuation: CheckedContinuation<Int32, Never>?, status: Int32?)>((nil, nil))
        process.terminationHandler = { terminatedProcess in
            let status = terminatedProcess.terminationStatus
            let continuation = terminationState.withLock { state -> CheckedContinuation<Int32, Never>? in
                if let existingContinuation = state.continuation {
                    state.continuation = nil
                    return existingContinuation
                } else {
                    state.status = status
                    return nil
                }
            }
            continuation?.resume(returning: status)
        }

        // Atomically check whether cancel arrived before launch and register process if not cancelled.
        let cancelledBeforeLaunch = state.withLock { state -> Bool in
            if state.cancelledRunTokens.contains(request.runToken) {
                state.cancelledRunTokens.remove(request.runToken)
                return true
            }
            state.activeProcesses[request.runToken] = process
            return false
        }

        if cancelledBeforeLaunch {
            try? outputPipe.fileHandleForWriting.close()
            try? errorPipe.fileHandleForWriting.close()
            process.terminationHandler = nil
            onEvent(.stopped)
            return
        }

        do {
            try process.run()

            // Close parent write ends immediately so readabilityHandler observes EOF cleanly on child exit.
            try? outputPipe.fileHandleForWriting.close()
            try? errorPipe.fileHandleForWriting.close()

            // Handle any cancel(runToken:) that raced between process registration and process.run().
            let cancelledDuringLaunch = state.withLock { state in
                state.cancelledRunTokens.contains(request.runToken)
            }
            if cancelledDuringLaunch && process.isRunning {
                process.terminate()
            }

            let exitStatus = await withCheckedContinuation { continuation in
                let completedStatus = terminationState.withLock { state -> Int32? in
                    if let status = state.status {
                        state.status = nil
                        return status
                    } else {
                        state.continuation = continuation
                        return nil
                    }
                }
                if let completedStatus {
                    continuation.resume(returning: completedStatus)
                }
            }

            // Await both pipe EOFs concurrently under a single bounded timeout so lingering
            // descendant processes holding inherited fds cannot stall completion indefinitely.
            await Self.awaitPipeEOFs(
                stdoutReader: stdoutReader,
                stderrReader: stderrReader,
                stdoutEOF: stdoutEOF,
                stderrEOF: stderrEOF,
                timeout: eofDrainTimeout
            )

            if let trailingLine = collector.flushRemainingStdout() {
                Self.emitParsedLines([trailingLine], onEvent: onEvent)
            }

            let isCancelled = consumeCancelled(runToken: request.runToken)
            onEvent(
                Self.terminalEvent(
                    exitStatus: exitStatus,
                    isCancelled: isCancelled,
                    stderrSummary: collector.errorSummary()
                )
            )
        } catch {
            try? outputPipe.fileHandleForWriting.close()
            try? errorPipe.fileHandleForWriting.close()
            stdoutReader.forceClose()
            stderrReader.forceClose()
            stdoutEOF.markEOF()
            stderrEOF.markEOF()
            process.terminationHandler = nil

            if consumeCancelled(runToken: request.runToken) {
                onEvent(.stopped)
            } else {
                onEvent(.failed(.launchFailed(error.localizedDescription)))
            }
        }
    }

    func cancel(runToken: UUID) {
        let activeProcess = state.withLock { state -> Process? in
            state.cancelledRunTokens.insert(runToken)
            return state.activeProcesses.removeValue(forKey: runToken)
        }

        if let activeProcess, activeProcess.isRunning {
            activeProcess.terminate()
        }
    }

    func clearCancellation(runToken: UUID) {
        state.withLock { state in
            _ = state.cancelledRunTokens.remove(runToken)
        }
    }

    internal static func awaitPipeEOFs(
        stdoutReader: PipeReadState,
        stderrReader: PipeReadState,
        stdoutEOF: PipeEOFSignal,
        stderrEOF: PipeEOFSignal,
        timeout: Duration
    ) async {
        let drainTimeoutTask = Task {
            try? await Task.sleep(for: timeout, clock: .continuous)
            guard !Task.isCancelled else { return }
            stdoutReader.forceClose()
            stderrReader.forceClose()
            stdoutEOF.markEOF()
            stderrEOF.markEOF()
        }
        defer { drainTimeoutTask.cancel() }

        async let outEOF: Void = stdoutEOF.wait()
        async let errEOF: Void = stderrEOF.wait()
        _ = await (outEOF, errEOF)
    }

    internal static func terminalEvent(
        exitStatus: Int32,
        isCancelled: Bool,
        stderrSummary: @autoclosure () -> String
    ) -> SyncExecutionEvent {
        if exitStatus == 0 {
            return .completed
        } else if exitStatus == 24 {
            return .completedWithWarning(L10n.syncCompletedVanishedFiles)
        } else if isCancelled {
            return .stopped
        } else if exitStatus == 23 {
            return .failed(.partialTransfer(stderr: stderrSummary()))
        } else {
            return .failed(.processFailed(exitCode: exitStatus, stderr: stderrSummary()))
        }
    }

    private func consumeCancelled(runToken: UUID) -> Bool {
        state.withLock { state in
            state.cancelledRunTokens.remove(runToken) != nil
        }
    }

    private static func emitParsedLines(
        _ parsedLines: [RsyncOutputParser.ParsedLine],
        onEvent: @Sendable (SyncExecutionEvent) -> Void
    ) {
        for parsed in parsedLines {
            if let progress = parsed.progress {
                onEvent(.progress(progress))
            }
            if let fileMessage = parsed.fileMessage {
                onEvent(.syncingFile(fileMessage))
            }
        }
    }
}

internal nonisolated final class PipeReadState: Sendable {
    enum ReadResult {
        case alreadyClosed
        case eof
        case data(Data)
    }

    private struct State {
        let handle: FileHandle
        var isClosed = false
    }

    private let state: Mutex<State>

    internal var isClosed: Bool {
        state.withLock { $0.isClosed }
    }

    init(handle: FileHandle) {
        self.state = Mutex(State(handle: handle))
    }

    func readNextChunk() -> ReadResult {
        state.withLock { state in
            guard !state.isClosed else { return .alreadyClosed }
            let data = state.handle.availableData
            if data.isEmpty {
                state.isClosed = true
                state.handle.readabilityHandler = nil
                try? state.handle.close()
                return .eof
            }
            return .data(data)
        }
    }

    func forceClose() {
        state.withLock { state in
            guard !state.isClosed else { return }
            state.isClosed = true
            state.handle.readabilityHandler = nil
            try? state.handle.close()
        }
    }
}

internal nonisolated final class PipeEOFSignal: Sendable {
    private struct State {
        var continuation: CheckedContinuation<Void, Never>?
        var isEOF = false
    }

    private let state = Mutex(State())

    internal var isEOF: Bool {
        state.withLock { $0.isEOF }
    }

    func markEOF() {
        let continuation = state.withLock { state -> CheckedContinuation<Void, Never>? in
            guard !state.isEOF else { return nil }
            state.isEOF = true
            let existing = state.continuation
            state.continuation = nil
            return existing
        }
        continuation?.resume()
    }

    func wait() async {
        await withCheckedContinuation { continuation in
            let alreadyEOF = state.withLock { state -> Bool in
                if state.isEOF {
                    return true
                }
                state.continuation = continuation
                return false
            }
            if alreadyEOF {
                continuation.resume()
            }
        }
    }
}
