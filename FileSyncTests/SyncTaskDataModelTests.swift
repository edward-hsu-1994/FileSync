//
//  SyncTaskDataModelTests.swift
//  FileSyncTests
//

import Foundation
import Testing
@testable import FileSync

struct SyncTaskDataModelTests {
    private enum TriggerKind: CaseIterable {
        case manual
        case device
        case realtime
        case interval

        func makeTrigger() -> any SyncTaskTrigger {
            switch self {
            case .manual:
                return ManualTrigger()
            case .device:
                return DeviceTrigger(devicePath: "/Volumes/BackupDrive")
            case .realtime:
                return RealtimeTrigger()
            case .interval:
                return IntervalTrigger(interval: 15)
            }
        }
    }

    @Test
    func roundTripsAllTriggerTypesBookmarksAndConfig() {
        let sourceBookmark = Data([0x01, 0x02, 0x03])
        let targetBookmark = Data([0x0A, 0x0B, 0x0C])
        let endTime = Date(timeIntervalSince1970: 1_700_000_120)
        let run = SyncRun(
            id: UUID(),
            status: .success,
            startTime: Date(timeIntervalSince1970: 1_700_000_000),
            endTime: endTime,
            message: "Done",
            progress: 1.0
        )

        for kind in TriggerKind.allCases {
            let task = SyncTask(
                id: UUID(),
                name: "Task-\(kind)",
                sourcePath: SyncTaskPath(path: "/tmp/source", bookmark: sourceBookmark),
                targetPath: SyncTaskPath(path: "/tmp/target", bookmark: targetBookmark),
                isEnabled: false,
                trigger: kind.makeTrigger(),
                config: SyncTaskConfig(isIncremental: false),
                runs: [run]
            )

            let model = SyncTaskDataModel.fromSyncTask(task)
            #expect(model.lastRunStatus == .success)
            #expect(model.lastRunMessage == "Done")
            #expect(model.lastSyncedTime == endTime)
            #expect(model.sourceBookmark == sourceBookmark)
            #expect(model.destinationBookmark == targetBookmark)
            #expect(model.isIncremental == false)
            #expect(model.isEnabled == false)

            let roundTripped = model.toSyncTask()
            #expect(roundTripped.id == task.id)
            #expect(roundTripped.name == task.name)
            #expect(roundTripped.sourcePath == task.sourcePath)
            #expect(roundTripped.targetPath == task.targetPath)
            #expect(roundTripped.isEnabled == task.isEnabled)
            #expect(roundTripped.config == task.config)
            #expect(roundTripped.runs == task.runs)

            switch kind {
            case .manual:
                #expect(roundTripped.trigger is ManualTrigger)
                #expect(model.triggerDevicePath == nil)
                #expect(model.triggerInterval == nil)
            case .device:
                let deviceTrigger = roundTripped.trigger as? DeviceTrigger
                #expect(deviceTrigger?.devicePath == "/Volumes/BackupDrive")
                #expect(model.triggerInterval == nil)
            case .realtime:
                #expect(roundTripped.trigger is RealtimeTrigger)
                #expect(model.triggerDevicePath == nil)
                #expect(model.triggerInterval == nil)
            case .interval:
                let intervalTrigger = roundTripped.trigger as? IntervalTrigger
                #expect(intervalTrigger?.interval == 15)
                #expect(model.triggerDevicePath == nil)
            }
        }
    }

    @Test
    func updateClearsObsoleteTriggerFieldsAndSyncsSummary() {
        let successTime = Date(timeIntervalSince1970: 1_700_000_050)
        let initialTask = SyncTask(
            name: "Initial",
            sourcePath: SyncTaskPath(path: "/tmp/a", bookmark: Data([1])),
            targetPath: SyncTaskPath(path: "/tmp/b", bookmark: Data([2])),
            isEnabled: true,
            trigger: DeviceTrigger(devicePath: "/Volumes/USB"),
            config: SyncTaskConfig(isIncremental: true),
            runs: [
                SyncRun(status: .success, endTime: successTime, message: "OK", progress: 1.0)
            ]
        )
        let model = SyncTaskDataModel.fromSyncTask(initialTask)

        let errorEnd = Date(timeIntervalSince1970: 1_700_000_200)
        let updatedTask = SyncTask(
            id: initialTask.id,
            name: "Updated",
            sourcePath: SyncTaskPath(path: "/tmp/c", bookmark: nil),
            targetPath: SyncTaskPath(path: "/tmp/d", bookmark: Data([9])),
            isEnabled: false,
            trigger: IntervalTrigger(interval: 30),
            config: SyncTaskConfig(isIncremental: false),
            runs: [
                SyncRun(status: .success, endTime: successTime, message: "OK", progress: 1.0),
                SyncRun(status: .error, endTime: errorEnd, message: "Failed", progress: 0.0)
            ]
        )
        model.update(with: updatedTask)

        #expect(model.name == "Updated")
        #expect(model.triggerType == .interval)
        #expect(model.triggerDevicePath == nil)
        #expect(model.triggerInterval == 30)
        #expect(model.sourceBookmark == nil)
        #expect(model.destinationBookmark == Data([9]))
        #expect(model.isIncremental == false)
        #expect(model.lastRunStatus == .error)
        #expect(model.lastRunMessage == "Failed")
        #expect(model.lastSyncedTime == successTime)
    }

    @Test
    func enforcesRunsLimitOf50AcrossDomainAndDataModel() {
        let total = 65
        let allRuns = (0..<total).map { idx in
            SyncRun(
                status: .success,
                startTime: Date(timeIntervalSince1970: TimeInterval(idx * 10)),
                endTime: Date(timeIntervalSince1970: TimeInterval(idx * 10 + 5)),
                message: "Run \(idx)",
                progress: 1.0
            )
        }

        // SyncTask.init cap
        var task = SyncTask(
            name: "HistoryCap",
            sourcePath: SyncTaskPath(path: "/tmp/s"),
            targetPath: SyncTaskPath(path: "/tmp/t"),
            runs: allRuns
        )
        #expect(task.runs.count == SyncTask.runsLimit)
        #expect(task.runs.first?.message == "Run 15")
        #expect(task.runs.last?.message == "Run 64")

        // SyncTask.runs didSet cap
        task.runs.append(SyncRun(status: .stopped, message: "Run 65", progress: 0.5))
        #expect(task.runs.count == SyncTask.runsLimit)
        #expect(task.runs.first?.message == "Run 16")
        #expect(task.runs.last?.message == "Run 65")

        // SyncTaskDataModel encodeRuns / decodeRuns / applyCompletedRun / replaceRuns cap
        let encoded = SyncTaskDataModel.encodeRuns(allRuns)
        let decoded = SyncTaskDataModel.decodeRuns(from: encoded)
        #expect(decoded.count == SyncTask.runsLimit)
        #expect(decoded.first?.message == "Run 15")

        let model = SyncTaskDataModel.fromSyncTask(SyncTask(
            name: "ModelCap",
            sourcePath: SyncTaskPath(path: "/tmp/s"),
            targetPath: SyncTaskPath(path: "/tmp/t")
        ))
        model.replaceRuns(allRuns)
        #expect(model.decodedRuns().count == SyncTask.runsLimit)
        #expect(model.decodedRuns().first?.message == "Run 15")
        #expect(model.lastRunStatus == .success)
        #expect(model.lastRunMessage == "Run 64")

        let extraEnd = Date(timeIntervalSince1970: 9_999)
        model.applyCompletedRun(SyncRun(status: .stopped, endTime: extraEnd, message: "Stopped", progress: 0.3))
        let afterAppend = model.decodedRuns()
        #expect(afterAppend.count == SyncTask.runsLimit)
        #expect(afterAppend.first?.message == "Run 16")
        #expect(afterAppend.last?.message == "Stopped")
        #expect(model.lastRunStatus == .stopped)
        #expect(model.lastRunMessage == "Stopped")
        #expect(model.lastSyncedTime == allRuns.last?.endTime)
    }
}
