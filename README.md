# FileSync

[![macOS](https://img.shields.io/badge/platform-macOS%2015.0%2B-blue.svg)](https://developer.apple.com/macos/)
[![Swift](https://img.shields.io/badge/Swift-6.0-orange.svg)](https://swift.org)
[![SwiftUI](https://img.shields.io/badge/UI-SwiftUI-red.svg)](https://developer.apple.com/xcode/swiftui/)
[![License](https://img.shields.io/badge/license-MIT-green.svg)](LICENSE)

FileSync is a lightweight, high-performance, and native macOS menu bar file synchronization tool. Designed with **SwiftUI** and powered by **SwiftData**, it offers an elegant, distraction-free interface to manage and orchestrate automated folder-to-folder replication tasks efficiently under the strict constraints of the macOS App Sandbox.

By leveraging **Security-Scoped Bookmarks**, FileSync persists permission scopes across system restarts and USB mounts, ensuring reliable backup pipelines without user intervention.

---

## ✨ Key Features

- **Menu Bar Resident (Status Bar App)**: Resides unobtrusively in your macOS status bar, accessible in one click without cluttering your Dock.
- **Strict Sandbox Compatibility**: Fully compliant with Mac App Sandbox requirements. Persists folder permissions across launches recursively using security-scoped bookmarks.
- **Comprehensive Sync Triggers**:
  - **Manual Trigger**: Run synchronization tasks on-demand.
  - **USB Device Trigger**: Detects external disk mounting/unmounting events instantly and executes designated tasks automatically.
  - **Real-Time Monitoring**: Watches directories via macOS `FSEvents` and triggers instant synchronization when files are updated, created, or deleted.
  - **Scheduled Interval**: Triggers runs on a recurring cron-like schedule (e.g., every few minutes/hours).
- **Metadata Protection & Exclusions**: Avoids backup pollution by excluding platform metadata like AppleDouble files (`._*`) during deletion passes.
- **Dynamic Localization**: Instantly switch languages (Traditional Chinese, English, Simplified Chinese, Japanese) directly inside preferences without restarting the application.
- **Fluent UI & Interactive States**: Fine-tuned components with smooth transition animations, dedicated history timelines, clipboard copies, and tooltip helpers.

---

## 🏗️ Architecture

FileSync coordinates user interface components, persistence database layers, and daemon triggers asynchronously:

```mermaid
graph TD
    App[FileSyncApp.swift] --> |Initialize SwiftData| Data[SyncTaskDataModel]
    App --> |Register Menu Item| Bar[StatusBarManager.swift]
    Bar --> |Displays View| Main[ContentView.swift]
    Main --> |File Dialogs / Create Bookmarks| Form[TaskFormView.swift]
    Main --> |User Language Config| Prefs[PreferencesView.swift]
    Main --> |Translate Keys| Lang[LanguageManager]
    Main --> |Schedule / FSEvents| BackgroundSync[BackgroundSyncManager.swift]
    BackgroundSync --> |Executes Rsync| ShellTask[SyncTask.swift]
```

### Module Descriptions

- **`FileSyncApp.swift`**: Bootstraps the application, configures the SwiftData storage container, and initializes the menu bar status manager.
- **`StatusBarManager.swift`**: Handles the system status bar icon, controls popover behaviors, and manages window focus events.
- **`BackgroundSyncManager.swift`**: The orchestrator of background execution. It runs file watchers (`FSEventStream`) for real-time mode and configures timer scheduling.
- **`SyncTask.swift`**: Represents the domain business logic and rsync subprocess execution wrapper. Inspects paths validity before running, resolves sandbox URLs via security-scoped bookmarks, and streams progress updates.
- **`TaskFormView.swift`**: Interactive modal for creating and updating tasks. Calls standard macOS `NSOpenPanel` to secure directory read-write scopes.

---

## 🛠️ Build and Installation

### System Requirements

- **Operating System**: macOS 15.0 or later.
- **Development Tooling**: Xcode 16.0 or later.

### Makefile Automation

A `Makefile` is provided to simplify development workflows. You can execute:

- **`make`** (or `make all`): Compiles the application, terminates any running instance, and relaunches the fresh build.
- **`make build`**: Compiles the project using `xcodebuild`.
- **`make run`**: Dynamically locates and launches the compiled `FileSync.app` from `DerivedData`.
- **`make restart`**: Force-stops any active FileSync process and relaunches the application.
- **`make clean`**: Cleans up Xcode build artifacts.

### Manual Compilation

Alternatively, you can build manually using the commands below:

```bash
# 1. Kill any existing FileSync instances to avoid database locking
killall FileSync 2>/dev/null || true

# 2. Build the Debug scheme targeting macOS
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild -scheme FileSync -configuration Debug build

# 3. Launch the compiled application
open ~/Library/Developer/Xcode/DerivedData/FileSync-*/Build/Products/Debug/FileSync.app
```

---

## 🔒 Security & Sandbox Entitlements

To pass App Store verification and run securely under Sandbox constraints, the application claims the following entitlements inside `FileSync.entitlements`:

```xml
<!-- FileSync.entitlements snippet -->
<key>com.apple.security.app-sandbox</key>
<true/>
<key>com.apple.security.files.user-selected.read-write</key>
<true/>
<key>com.apple.security.files.volumes.removable-client-default</key>
<true/>
<key>com.apple.security.files.volumes.network-client-default</key>
<true/>
```

---

## 🤝 Contributing

Contributions make the open-source community an amazing place to learn, inspire, and create. Any contributions you make are **greatly appreciated**.

1. Fork the Project
2. Create your Feature Branch (`git checkout -b feature/AmazingFeature`)
3. Commit your Changes (`git commit -m 'Add some AmazingFeature'`)
4. Push to the Branch (`git push origin feature/AmazingFeature`)
5. Open a Pull Request

---

## 📄 License

Distributed under the MIT License. See `LICENSE` for more information.

---

## 👤 Author

- **Edward Hsu** - [edward_hsu_1994@outlook.com](mailto:edward_hsu_1994@outlook.com)
