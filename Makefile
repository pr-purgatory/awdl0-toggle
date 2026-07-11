# AWDL Toggle — Makefile
# Builds the menubar app and creates a proper .app bundle

APP_NAME = AWDLToggle
APP_DISPLAY_NAME = AWDL Toggle
BUNDLE_ID = com.chriscowan.awdl-toggle
APP_DIR = build/$(APP_NAME).app
CONTENTS_DIR = $(APP_DIR)/Contents
MACOS_DIR = $(CONTENTS_DIR)/MacOS
RESOURCES_DIR = $(CONTENTS_DIR)/Resources
SOURCE_DIR = Sources/AWDLToggle
RESOURCE_DIR = Resources
SWIFT_SOURCES = $(wildcard $(SOURCE_DIR)/*.swift)

# Swift compiler flags
SWIFT_FLAGS = \
	-sdk $(shell xcrun --show-sdk-path) \
	-target arm64-apple-macosx13.0 \
	-O \
	-framework AppKit \
	-framework ServiceManagement \
	-framework Foundation

.PHONY: all clean run install build-only

all: $(APP_DIR)

# Compile Swift sources into a single executable
$(MACOS_DIR)/$(APP_NAME): $(SWIFT_SOURCES)
	@echo "Compiling Swift sources..."
	@mkdir -p $(MACOS_DIR)
	swiftc $(SWIFT_FLAGS) $(SWIFT_SOURCES) -o $(MACOS_DIR)/$(APP_NAME)

# Build the .app bundle
$(APP_DIR): $(MACOS_DIR)/$(APP_NAME)
	@echo "Building app bundle..."
	@mkdir -p $(RESOURCES_DIR)
	cp $(RESOURCE_DIR)/Info.plist $(CONTENTS_DIR)/Info.plist
	cp $(RESOURCE_DIR)/AppIcon.icns $(RESOURCES_DIR)/AppIcon.icns

# Ad-hoc code sign the app
sign: $(APP_DIR)
	@echo "Code signing (ad-hoc)..."
	codesign --force --deep --sign - $(APP_DIR)
	@echo "Done. App at: $(APP_DIR)"

# Run the app
run: sign
	@echo "Launching..."
	open $(APP_DIR)

# Install to /Applications
install: sign
	@echo "Installing to /Applications..."
	rm -rf /Applications/$(APP_NAME).app
	cp -R $(APP_DIR) /Applications/
	@echo "Installed to /Applications/$(APP_NAME).app"

# Build only (no sign, no install — for CI)
build-only: $(APP_DIR)

# Clean build artifacts
clean:
	rm -rf build

# Quick rebuild + run
dev: clean all sign run