# Privacy Policy for FileSync

Last updated: June 25, 2026

FileSync is built as a native, lightweight, and offline-first macOS application. Your privacy is of utmost importance to us. This Privacy Policy details how we handle data and permissions within the app.

> [!IMPORTANT]
> **No Network Connections**: FileSync does not require, request, or utilize any network connection or internet permissions. The application operates entirely offline. Your data never leaves your local Mac.

## 1. Zero Data Collection & Sharing
- **No Personal Information**: FileSync does not collect, store, or transmit any personally identifiable information (PII).
- **No Analytics or Tracking**: We do not use any third-party analytics libraries, cookies, or tracking tools.
- **No Remote Servers**: FileSync does not have any backend servers. It runs 100% locally and offline on your Mac.

## 2. File and Directory Data Handling
- **Local Synchronization**: All file synchronization tasks, directory scans, and copy operations are executed entirely on your machine.
- **No Data Uploads**: Your files, directory paths, and metadata never leave your computer and are never shared with any remote servers.

## 3. macOS Sandboxing & Permissions
To function correctly under macOS App Sandbox security policies, FileSync requests the following user-approved permissions:
- **User-Selected Read/Write Scope**: Required to read the files in your source directory and replicate them into your destination directory.
- **Removable/Network Volumes Access**: Required to detect and sync files when you plug in or unplug external storage drives (USB flashes, external SSDs) or network-attached storage (NAS).

All permissions are granted explicitly by you through the standard macOS system file dialogs (`NSOpenPanel`).

## 4. Security-Scoped Bookmarks
- **Local Retention Only**: To prevent you from having to re-select folder permissions every time the application restarts or a drive mounts, FileSync secures permission scope using macOS **Security-Scoped Bookmarks**.
- **Secure Persistence**: These bookmarks are stored securely on your local Mac by the macOS operating system and are only accessible by FileSync. They are never transmitted or shared.

## 5. Contact Info
If you have any questions or feedback regarding this Privacy Policy, please contact:
- **Edward Hsu** - [edward_hsu_1994@outlook.com](mailto:edward_hsu_1994@outlook.com)
