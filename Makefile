# Makefile for FileSync macOS App

.PHONY: all build run restart clean help archive export init-export-plist copy-app zip

# Build parameters
SCHEME = FileSync
CONFIGURATION = Debug
DEVELOPER_DIR = /Applications/Xcode.app/Contents/Developer

# Archive and Export parameters
ARCHIVE_PATH = build/FileSync.xcarchive
EXPORT_PATH = build/Export
EXPORT_OPTIONS_PLIST = exportOptions.plist
SIGNING_IDENTITY = Developer ID Application: PEI YAO HSU (F5QNUA96GU)

# Dynamically locate the built app path inside DerivedData
APP_PATH := $(shell ls -td ~/Library/Developer/Xcode/DerivedData/FileSync-*/Build/Products/$(CONFIGURATION)/FileSync.app 2>/dev/null | head -n 1)

# Default target
all: build restart

help:
	@echo "FileSync Make Control Interface"
	@echo "==============================="
	@echo "Available commands:"
	@echo "  make build             - Compile the project using xcodebuild (Debug)"
	@echo "  make run               - Launch the compiled FileSync app (Debug)"
	@echo "  make restart           - Force close and relaunch the application (Debug)"
	@echo "  make archive           - Archive the app in Release configuration"
	@echo "  make export            - Export the archived app using exportOptions.plist"
	@echo "  make copy-app          - Copy the Release app from Archive without signing check"
	@echo "  make zip               - Compress the exported App into a ZIP file for notarization"
	@echo "  make init-export-plist - Create a template exportOptions.plist file"
	@echo "  make clean             - Clean Xcode build artifacts and local build outputs"

build:
	@echo "🔨 Building FileSync app (Configuration: $(CONFIGURATION))..."
	DEVELOPER_DIR=$(DEVELOPER_DIR) xcodebuild -scheme $(SCHEME) -configuration $(CONFIGURATION) build

run:
	@if [ -z "$(APP_PATH)" ]; then \
		echo "❌ Error: Could not locate built FileSync.app. Please run 'make build' first."; \
		exit 1; \
	fi
	@echo "🚀 Launching FileSync from: $(APP_PATH)"
	open "$(APP_PATH)"

restart:
	@echo "🛑 Stopping FileSync..."
	@killall FileSync 2>/dev/null || true
	@sleep 1
	@if [ -z "$(APP_PATH)" ]; then \
		echo "❌ Error: Could not locate built FileSync.app. Please run 'make build' first."; \
		exit 1; \
	fi
	@echo "🚀 Restarting FileSync..."
	open "$(APP_PATH)"

archive:
	@echo "📦 Archiving FileSync app (Configuration: Release)..."
	@mkdir -p build
	DEVELOPER_DIR=$(DEVELOPER_DIR) xcodebuild -scheme $(SCHEME) \
		-archivePath $(ARCHIVE_PATH) \
		-configuration Release \
		archive

export:
	@if [ ! -d "$(ARCHIVE_PATH)" ]; then \
		echo "❌ Error: Archive not found at $(ARCHIVE_PATH). Please run 'make archive' first."; \
		exit 1; \
	fi
	@if [ ! -f "$(EXPORT_OPTIONS_PLIST)" ]; then \
		echo "❌ Error: $(EXPORT_OPTIONS_PLIST) not found."; \
		echo "💡 Please run 'make init-export-plist' first, then set your Team ID."; \
		exit 1; \
	fi
	@echo "🚀 Exporting FileSync app..."
	DEVELOPER_DIR=$(DEVELOPER_DIR) xcodebuild -exportArchive \
		-archivePath $(ARCHIVE_PATH) \
		-exportPath $(EXPORT_PATH) \
		-exportOptionsPlist $(EXPORT_OPTIONS_PLIST)
	@echo "✍️ Signing embedded helper binaries with Hardened Runtime..."
	@if [ -f "$(EXPORT_PATH)/FileSync.app/Contents/Resources/rsync" ]; then \
		codesign --force --options runtime --timestamp --sign "$(SIGNING_IDENTITY)" "$(EXPORT_PATH)/FileSync.app/Contents/Resources/rsync"; \
	fi
	@if [ -f "$(EXPORT_PATH)/FileSync.app/Contents/Helpers/rsync" ]; then \
		codesign --force --options runtime --timestamp --sign "$(SIGNING_IDENTITY)" "$(EXPORT_PATH)/FileSync.app/Contents/Helpers/rsync"; \
	fi
	@echo "✍️ Signing main application with Entitlements and Hardened Runtime..."
	codesign --force --options runtime --timestamp --entitlements FileSync/FileSync.entitlements --sign "$(SIGNING_IDENTITY)" "$(EXPORT_PATH)/FileSync.app"
	@echo "✅ Signing and Exporting completed successfully!"

init-export-plist:
	@if [ ! -f "$(EXPORT_OPTIONS_PLIST)" ]; then \
		echo "📝 Generating $(EXPORT_OPTIONS_PLIST) template..."; \
		echo '<?xml version="1.0" encoding="UTF-8"?>' > $(EXPORT_OPTIONS_PLIST); \
		echo '<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">' >> $(EXPORT_OPTIONS_PLIST); \
		echo '<plist version="1.0">' >> $(EXPORT_OPTIONS_PLIST); \
		echo '<dict>' >> $(EXPORT_OPTIONS_PLIST); \
		echo '	<key>destination</key>' >> $(EXPORT_OPTIONS_PLIST); \
		echo '	<string>export</string>' >> $(EXPORT_OPTIONS_PLIST); \
		echo '	<key>method</key>' >> $(EXPORT_OPTIONS_PLIST); \
		echo '	<string>developer-id</string>' >> $(EXPORT_OPTIONS_PLIST); \
		echo '	<key>signingStyle</key>' >> $(EXPORT_OPTIONS_PLIST); \
		echo '	<string>automatic</string>' >> $(EXPORT_OPTIONS_PLIST); \
		echo '	<key>teamID</key>' >> $(EXPORT_OPTIONS_PLIST); \
		echo '	<string>YOUR_TEAM_ID_HERE</string>' >> $(EXPORT_OPTIONS_PLIST); \
		echo '</dict>' >> $(EXPORT_OPTIONS_PLIST); \
		echo '</plist>' >> $(EXPORT_OPTIONS_PLIST); \
		echo "⚠️  Please open $(EXPORT_OPTIONS_PLIST) and replace 'YOUR_TEAM_ID_HERE' with your Apple Developer Team ID."; \
	else \
		echo "✅ $(EXPORT_OPTIONS_PLIST) already exists."; \
	fi

copy-app:
	@if [ ! -d "$(ARCHIVE_PATH)" ]; then \
		echo "❌ Error: Archive not found at $(ARCHIVE_PATH). Please run 'make archive' first."; \
		exit 1; \
	fi
	@echo "📦 Copying Release app from Archive..."
	@mkdir -p build
	@rm -rf build/FileSync.app
	cp -R $(ARCHIVE_PATH)/Products/Applications/FileSync.app build/FileSync.app
	@echo "✅ Successfully copied to build/FileSync.app"

zip:
	@if [ ! -d "$(EXPORT_PATH)/FileSync.app" ]; then \
		echo "❌ Error: Exported app not found at $(EXPORT_PATH)/FileSync.app. Please run 'make export' first."; \
		exit 1; \
	fi
	@echo "🗜️  Compressing FileSync.app to FileSync.zip..."
	ditto -c -k --sequesterRsrc $(EXPORT_PATH)/FileSync.app $(EXPORT_PATH)/FileSync.zip
	@echo "✅ Successfully compressed to $(EXPORT_PATH)/FileSync.zip"

clean:
	@echo "🧹 Cleaning project..."
	DEVELOPER_DIR=$(DEVELOPER_DIR) xcodebuild -scheme $(SCHEME) -configuration $(CONFIGURATION) clean
	rm -rf build
