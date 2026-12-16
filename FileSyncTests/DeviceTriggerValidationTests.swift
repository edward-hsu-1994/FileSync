//
//  DeviceTriggerValidationTests.swift
//  FileSyncTests
//

import Foundation
import Testing
@testable import FileSync

struct DeviceTriggerValidationTests {
    @Test(
        arguments: [
            ("/Volumes/USB", "/Volumes/USB", true),
            ("/Volumes/USB/Photos", "/Volumes/USB", true),
            ("/Volumes/USB/Photos/", "/Volumes/USB/", true),
            ("/Volumes/USB2", "/Volumes/USB", false),
            ("/Volumes/USB2/Photos", "/Volumes/USB", false),
            ("/Volumes/US", "/Volumes/USB", false),
            ("", "/Volumes/USB", false),
            ("/Volumes/USB/Photos", "", false),
            ("/Volumes/USB/Photos", "/", true)
        ]
    )
    func validatesVolumeContainmentWithoutPrefixCollisions(path: String, volumePath: String, expected: Bool) {
        #expect(TaskValidation.isPath(path, insideVolume: volumePath) == expected)
    }

    @Test(
        arguments: [
            ("/Volumes/USB", "/Volumes/USB/Src", "/Users/me/Backup", true),
            ("/Volumes/USB", "/Users/me/Docs", "/Volumes/USB/Backup", true),
            ("/Volumes/USB", "/Users/me/Docs", "/Volumes/USB2/Backup", false),
            ("", "/Volumes/USB/Src", "/Users/me/Backup", false),
            ("   ", "/Volumes/USB/Src", "/Users/me/Backup", false),
            ("/Volumes/USB", "", "", false)
        ]
    )
    func validatesDevicePathAcrossSourceAndDestination(
        triggerDevicePath: String,
        sourcePath: String,
        destinationPath: String,
        expected: Bool
    ) {
        let valid = TaskValidation.isDevicePathValid(
            triggerDevicePath: triggerDevicePath,
            sourcePath: sourcePath,
            destinationPath: destinationPath
        )
        #expect(valid == expected)
    }

    @Test
    func checksPathDifferenceAndTrimsTaskName() {
        #expect(TaskValidation.isPathDifferent(sourcePath: "/tmp/a", destinationPath: "/tmp/a/") == false)
        #expect(TaskValidation.isPathDifferent(sourcePath: "/tmp/a", destinationPath: "/tmp/b") == true)
        #expect(TaskValidation.isPathDifferent(sourcePath: "", destinationPath: "") == true)
        #expect(TaskValidation.trimmedTaskName("  \n Backup Job \t ") == "Backup Job")
        #expect(TaskValidation.trimmedTaskName("   \n  ") == "")
    }

    @Test
    func deviceTaskReadyRequiresDeviceSourceAndDestinationAccessibility() {
        let validTask = SyncTaskDataModel(
            id: UUID(),
            name: "USB Sync",
            sourcePath: "/Users/me/Docs",
            sourceBookmark: nil,
            destinationPath: "/Volumes/USB/Backup",
            destinationBookmark: nil,
            isEnabled: true,
            triggerType: .device,
            triggerDevicePath: "/Volumes/USB",
            triggerInterval: nil,
            isIncremental: true
        )

        #expect(BackgroundSyncManager.isDeviceTaskReady(validTask) { _, _ in true } == true)

        // Fails if device path itself is inaccessible
        #expect(BackgroundSyncManager.isDeviceTaskReady(validTask) { path, _ in
            path != "/Volumes/USB"
        } == false)

        // Fails if source is inaccessible
        #expect(BackgroundSyncManager.isDeviceTaskReady(validTask) { path, _ in
            path != "/Users/me/Docs"
        } == false)

        // Fails if destination is inaccessible (even when source is local and accessible!)
        #expect(BackgroundSyncManager.isDeviceTaskReady(validTask) { path, _ in
            path != "/Volumes/USB/Backup"
        } == false)

        // Fails if triggerDevicePath is empty or nil
        validTask.triggerDevicePath = "  "
        #expect(BackgroundSyncManager.isDeviceTaskReady(validTask) { _, _ in true } == false)
        validTask.triggerDevicePath = nil
        #expect(BackgroundSyncManager.isDeviceTaskReady(validTask) { _, _ in true } == false)
    }
}
