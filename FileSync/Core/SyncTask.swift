//
//  SyncTask.swift
//  FileSync
//
//  Created by Edward Hsu on 2026/6/18.
//

import Foundation

/// Represents a file synchronization task, encapsulating source and target paths, trigger rules, and backup settings.
class SyncTask {
    /// Unique identifier for the synchronization task.
    var id: UUID
    /// The display name of the synchronization task.
    var name: String
    /// The source folder path and its security scoped permission bookmark.
    var sourcePath: SyncTaskPath
    /// The destination folder path and its security scoped permission bookmark.
    var targetPath: SyncTaskPath
    /// Indicates whether this sync task is enabled.
    var isEnabled: Bool
    /// The trigger rule that controls when this task will be executed.
    var trigger: SyncTaskTrigger
    /// Detailed behavior configuration for the sync task execution.
    var config: SyncTaskConfig
    /// The maximum number of execution runs to retain in history.
    private static let runsLimit = 50
    
    /// A lock used to prevent concurrent execution of the same task.
    private let runLock = NSLock()
    /// A flag indicating whether the task is currently running.
    private var isRunning = false
    /// A regular expression used to parse progress percentage from rsync output.
    private static let percentRegex = try? NSRegularExpression(pattern: #"(\d+)%"#, options: [])
    
    /// A thread-safe global store of active processes mapped by task ID to support cancellation.
    private static var activeProcesses: [UUID: Process] = [:]
    /// A lock protecting the global activeProcesses dictionary.
    private static let processesLock = NSLock()
    
    /// A set of task IDs that were manually cancelled.
    private static var cancelledTaskIds: Set<UUID> = []
    /// A lock protecting the cancelledTaskIds set.
    private static let cancelledLock = NSLock()
    
    /// Registers a task ID as manually cancelled.
    private static func registerCancel(taskId: UUID) {
        cancelledLock.lock()
        cancelledTaskIds.insert(taskId)
        cancelledLock.unlock()
    }
    
    /// Clears the cancelled state for a task ID.
    private static func clearCancel(taskId: UUID) {
        cancelledLock.lock()
        cancelledTaskIds.remove(taskId)
        cancelledLock.unlock()
    }
    
    /// Checks if a task was manually cancelled and clears its cancel state.
    private static func checkAndClearCancel(taskId: UUID) -> Bool {
        cancelledLock.lock()
        defer { cancelledLock.unlock() }
        if cancelledTaskIds.contains(taskId) {
            cancelledTaskIds.remove(taskId)
            return true
        }
        return false
    }
    
    /// The collection of execution runs for this synchronization task.
    /// To prevent unbounded history growth, this list is capped at `runsLimit` (50) entries.
    /// When new runs are appended and this limit is exceeded, older runs are automatically discarded.
    var runs: [SyncRun] = [] {
        didSet {
            if runs.count > Self.runsLimit {
                runs.removeFirst(runs.count - Self.runsLimit)
            }
        }
    }
    
    /// The latest execution run for this synchronization task, or `nil` if it has not been run yet.
    var lastRun: SyncRun? {
        return runs.last
    }
    
    /// Initializes a new file synchronization task.
    /// - Parameters:
    ///   - id: Unique identifier, defaults to a newly generated UUID.
    ///   - name: Display name of the task.
    ///   - sourcePath: Source directory path information.
    ///   - targetPath: Target directory path information.
    ///   - isEnabled: Whether the task is enabled by default, defaults to `true`.
    ///   - trigger: The trigger rule, defaults to `ManualTrigger()`.
    ///   - config: The sync options configuration, defaults to `SyncTaskConfig()`.
    init(id: UUID = UUID(), name: String, sourcePath: SyncTaskPath, targetPath: SyncTaskPath, isEnabled: Bool = true, trigger: SyncTaskTrigger = ManualTrigger(), config: SyncTaskConfig = SyncTaskConfig()) {
        self.id = id
        self.name = name
        self.sourcePath = sourcePath
        self.targetPath = targetPath
        self.isEnabled = isEnabled
        self.trigger = trigger
        self.config = config
    }
    
    private func tryStart() -> Bool {
        runLock.lock()
        defer { runLock.unlock() }
        if isRunning {
            return false
        }
        isRunning = true
        return true
    }
    
    private func finish() {
        runLock.lock()
        defer { runLock.unlock() }
        isRunning = false
    }
    
    private func registerProcess(_ process: Process) {
        Self.processesLock.lock()
        Self.activeProcesses[self.id] = process
        Self.processesLock.unlock()
    }
    
    private func unregisterProcess() {
        Self.processesLock.lock()
        Self.activeProcesses[self.id] = nil
        Self.processesLock.unlock()
    }
    
    /// Runs the synchronization task asynchronously by launching the system `rsync` binary.
    /// - Parameter onStateChange: A callback executed whenever the run status is updated, allowing persistence layers to save changes.
    func run(onStateChange: @escaping () -> Void = {}) async {
        guard isEnabled else { return }
        guard tryStart() else { return }
        
        defer {
            unregisterProcess()
            finish()
        }
        
        Self.clearCancel(taskId: self.id)
        
        let run = SyncRun(status: .syncing, startTime: Date(), message: "Preparing sync...")
        self.runs.append(run)
        onStateChange()
        
        // Start accessing security-scoped resources to satisfy Sandbox directory access constraints
        var sourceURL: URL? = nil
        var targetURL: URL? = nil
        var isAccessingSource = false
        var isAccessingTarget = false
        
        if let bookmarkData = sourcePath.bookmark {
            var isStale = false
            sourceURL = try? URL(resolvingBookmarkData: bookmarkData, options: .withSecurityScope, relativeTo: nil, bookmarkDataIsStale: &isStale)
            isAccessingSource = sourceURL?.startAccessingSecurityScopedResource() ?? false
        }
        
        if let bookmarkData = targetPath.bookmark {
            var isStale = false
            targetURL = try? URL(resolvingBookmarkData: bookmarkData, options: .withSecurityScope, relativeTo: nil, bookmarkDataIsStale: &isStale)
            isAccessingTarget = targetURL?.startAccessingSecurityScopedResource() ?? false
        }
        
        defer {
            if isAccessingSource { sourceURL?.stopAccessingSecurityScopedResource() }
            if isAccessingTarget { targetURL?.stopAccessingSecurityScopedResource() }
        }
        
        // Verify source directory validity (must exist and be a directory)
        let finalSourceURL = sourceURL ?? URL(fileURLWithPath: sourcePath.path)
        var isDirSrc: ObjCBool = false
        guard FileManager.default.fileExists(atPath: finalSourceURL.path, isDirectory: &isDirSrc), isDirSrc.boolValue else {
            run.status = .error
            run.endTime = Date()
            run.message = "Source directory does not exist or is invalid: \(sourcePath.path)"
            onStateChange()
            return
        }
        
        // Verify target directory validity (must exist and be a directory)
        let finalTargetURL = targetURL ?? URL(fileURLWithPath: targetPath.path)
        var isDirDst: ObjCBool = false
        guard FileManager.default.fileExists(atPath: finalTargetURL.path, isDirectory: &isDirDst), isDirDst.boolValue else {
            run.status = .error
            run.endTime = Date()
            run.message = "Destination directory does not exist or is invalid: \(targetPath.path)"
            onStateChange()
            return
        }

        // Locate the code-signed custom rsync binary inside Contents/Helpers by manual path construction
        let executableURL = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/rsync")
        
        // Double check existence via FileManager to throw a safe informative error if missing
        guard FileManager.default.fileExists(atPath: executableURL.path) else {
            run.status = .error
            run.endTime = Date()
            run.message = "Failed to locate the bundled rsync executable helper inside App Bundle (searched: \(executableURL.path))."
            onStateChange()
            return
        }
        
        let process = Process()
        process.executableURL = executableURL
        
        // Standardise directories to have trailing slashes so rsync syncs their contents properly
        var src = sourcePath.path
        if !src.hasSuffix("/") {
            src += "/"
        }
        var dst = targetPath.path
        if !dst.hasSuffix("/") {
            dst += "/"
        }
        
        // Configure arguments:
        // -a: archive mode (retains permissions, symlinks, modification times, etc.)
        // -v: verbose output (displays file names being synchronized)
        // --delete: delete extraneous files on destination if incremental option is disabled
        // --info=progress2: output overall transfer progress details for parsing
        var arguments = ["-av", "--info=progress2", "--outbuf=N"]
        if !config.isIncremental {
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
        
        var errorOutput = ""
        
        var stdoutBuffer = [UInt8]()
        let bufferLock = NSLock()
        let errorLock = NSLock()
        
        outputHandle.readabilityHandler = { handle in
            let data = handle.availableData
            guard !data.isEmpty else { return }
            
            bufferLock.lock()
            defer { bufferLock.unlock() }
            
            for byte in data {
                if byte == 10 || byte == 13 {
                    if !stdoutBuffer.isEmpty {
                        if let line = String(bytes: stdoutBuffer, encoding: .utf8) {
                            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
                            
                            let percentRegex = Self.percentRegex
                            var progressUpdate: Double? = nil
                            var messageUpdate: String? = nil
                            
                            // 1. Parse progress percentage
                            if let regex = percentRegex {
                                let nsString = line as NSString
                                let results = regex.matches(in: line, options: [], range: NSRange(location: 0, length: nsString.length))
                                if let match = results.last {
                                    let percentString = nsString.substring(with: match.range(at: 1))
                                    if let percentValue = Double(percentString) {
                                        progressUpdate = percentValue / 100.0
                                    }
                                }
                            }
                            
                            // 2. Parse file path/status message
                            if !trimmed.isEmpty && trimmed != "./" && 
                               !trimmed.contains("building file list") && 
                               !trimmed.contains("sent ") && 
                               !trimmed.contains("total size is") && 
                               !trimmed.contains("to-chk=") && 
                               !trimmed.contains("%") {
                                messageUpdate = "Syncing: \(trimmed)"
                            }
                            
                            if progressUpdate != nil || messageUpdate != nil {
                                DispatchQueue.main.async {
                                    if let progress = progressUpdate {
                                        run.progress = progress
                                    }
                                    if let msg = messageUpdate {
                                        run.message = msg
                                    }
                                    onStateChange()
                                }
                            }
                        }
                        stdoutBuffer.removeAll(keepingCapacity: true)
                    }
                } else {
                    stdoutBuffer.append(byte)
                }
            }
        }
        
        errorHandle.readabilityHandler = { handle in
            let data = handle.availableData
            guard !data.isEmpty else { return }
            if let line = String(data: data, encoding: .utf8) {
                errorLock.lock()
                errorOutput += line
                errorLock.unlock()
            }
        }
        
        defer {
            outputHandle.readabilityHandler = nil
            errorHandle.readabilityHandler = nil
        }
        
        do {
            registerProcess(process)
            
            try process.run()
            
            // Wait for execution to finish asynchronously without blocking Swift concurrency threadpool
            let exitStatus = await withCheckedContinuation { continuation in
                process.terminationHandler = { p in
                    continuation.resume(returning: p.terminationStatus)
                }
            }
            
            // Remove handlers and drain remaining data
            outputHandle.readabilityHandler = nil
            errorHandle.readabilityHandler = nil
            
            if let remainingStdout = try? outputHandle.readToEnd(), !remainingStdout.isEmpty {
                bufferLock.lock()
                for byte in remainingStdout {
                    if byte == 10 || byte == 13 {
                        if !stdoutBuffer.isEmpty {
                            if let line = String(bytes: stdoutBuffer, encoding: .utf8) {
                                let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
                                if !trimmed.isEmpty && trimmed != "./" && 
                                   !trimmed.contains("building file list") && 
                                   !trimmed.contains("sent ") && 
                                   !trimmed.contains("total size is") && 
                                   !trimmed.contains("to-chk=") && 
                                   !trimmed.contains("%") {
                                    run.message = "Syncing: \(trimmed)"
                                }
                            }
                            stdoutBuffer.removeAll(keepingCapacity: true)
                        }
                    } else {
                        stdoutBuffer.append(byte)
                    }
                }
                bufferLock.unlock()
            }
            
            if let remainingStderr = try? errorHandle.readToEnd(), !remainingStderr.isEmpty {
                if let str = String(data: remainingStderr, encoding: .utf8) {
                    errorOutput += str
                }
            }
            
            let isCancelled = Self.checkAndClearCancel(taskId: self.id)
            
            // Verify execution context remains valid and wasn't aborted or manipulated externally
            guard self.lastRun?.id == run.id && (self.lastRun?.status == .syncing || isCancelled) else { return }
            
            run.endTime = Date()
            if isCancelled {
                run.status = .stopped
                run.message = "Sync stopped."
            } else if exitStatus == 0 {
                run.status = .success
                run.message = "Sync completed successfully."
            } else {
                run.status = .error
                let trimmedError = errorOutput.trimmingCharacters(in: .whitespacesAndNewlines)
                run.message = trimmedError.isEmpty ? "Sync failed with exit code \(exitStatus)." : trimmedError
            }
            onStateChange()
            
        } catch {
            outputHandle.readabilityHandler = nil
            errorHandle.readabilityHandler = nil
            
            let isCancelled = Self.checkAndClearCancel(taskId: self.id)
            
            guard self.lastRun?.id == run.id && (self.lastRun?.status == .syncing || isCancelled) else { return }
            
            run.endTime = Date()
            if isCancelled {
                run.status = .stopped
                run.message = "Sync stopped."
            } else {
                run.status = .error
                run.message = "Failed to launch rsync: \(error.localizedDescription)"
            }
            onStateChange()
        }
    }
    
    /// Terminates the active process associated with the specified task ID, if it is running.
    /// - Parameter taskId: The unique identifier of the task to cancel.
    static func cancel(taskId: UUID) {
        registerCancel(taskId: taskId)
        
        processesLock.lock()
        let process = activeProcesses[taskId]
        activeProcesses[taskId] = nil
        processesLock.unlock()
        
        if let active = process, active.isRunning {
            active.terminate()
        }
    }
}
