# Makefile for FileSync macOS App

.PHONY: all build run restart clean help

# Build parameters
SCHEME = FileSync
CONFIGURATION = Debug
DEVELOPER_DIR = /Applications/Xcode.app/Contents/Developer

# Dynamically locate the built app path inside DerivedData
APP_PATH := $(shell ls -td ~/Library/Developer/Xcode/DerivedData/FileSync-*/Build/Products/$(CONFIGURATION)/FileSync.app 2>/dev/null | head -n 1)

# Default target
all: build restart

help:
	@echo "FileSync Make Control Interface"
	@echo "==============================="
	@echo "Available commands:"
	@echo "  make build    - Compile the project using xcodebuild"
	@echo "  make run      - Launch the compiled FileSync app"
	@echo "  make restart  - Force close and relaunch the application"
	@echo "  make clean    - Clean Xcode build artifacts"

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

clean:
	@echo "🧹 Cleaning project..."
	DEVELOPER_DIR=$(DEVELOPER_DIR) xcodebuild -scheme $(SCHEME) -configuration $(CONFIGURATION) clean
