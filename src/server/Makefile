# Makefile for Shavian Spell Server
#
# Builds an NSSpellServer service that provides English spell-checking
# with support for both Latin and Shavian scripts.

# Configuration
SERVICE_NAME = Shaw-Spell
BUNDLE_NAME = $(SERVICE_NAME).service
INSTALL_DIR = $(HOME)/Library/Services

# Code signing configuration
REPO_ROOT = ../..
ENTITLEMENTS = Shaw-Spell.entitlements
include $(REPO_ROOT)/src/signing.mk

# Get VERSION from parent (set by build-rules/common.mk)
VERSION ?= $(shell cat $(REPO_ROOT)/current-version | tr -d '\n')
export VERSION

# The spelling engine, and the tries it builds from its own data submodule
ENGINE_DIR = $(REPO_ROOT)/external/shaw-spell-engine
TRIES = $(ENGINE_DIR)/Resources/shavian-trie.bin $(ENGINE_DIR)/Resources/latin-trie.bin

# Build directory structure (use top-level build directory)
BUILD_DIR = ../../build
BUNDLE_DIR = $(BUILD_DIR)/$(BUNDLE_NAME)
CONTENTS_DIR = $(BUNDLE_DIR)/Contents
MACOS_DIR = $(CONTENTS_DIR)/MacOS
OBJECTS_DIR = $(BUILD_DIR)/server-objects

SWIFT_BUILD_FLAGS = -c release --arch arm64 --arch x86_64 --scratch-path $(OBJECTS_DIR)

.PHONY: all clean install uninstall test FORCE

# Target is the actual executable inside the bundle
all: $(MACOS_DIR)/$(SERVICE_NAME)

# Build the complete spell server bundle atomically
$(MACOS_DIR)/$(SERVICE_NAME): $(BUILD_DIR)/$(SERVICE_NAME) $(TRIES) Info.plist.template $(ENTITLEMENTS) $(REPO_ROOT)/current-version
	@echo "Building spell server service bundle..."
	@TEMP=$$(mktemp -d) && \
	TEMP_BUNDLE="$$TEMP/$(BUNDLE_NAME)" && \
	TEMP_CONTENTS="$$TEMP_BUNDLE/Contents" && \
	TEMP_MACOS="$$TEMP_CONTENTS/MacOS" && \
	TEMP_RESOURCES="$$TEMP_CONTENTS/Resources" && \
	mkdir -p "$$TEMP_MACOS" "$$TEMP_RESOURCES" && \
	echo "  Generating Info.plist from template..." && \
	$(REPO_ROOT)/src/tools/interpolate_template.py Info.plist.template "$$TEMP_CONTENTS/Info.plist" VERSION="$(VERSION)" && \
	echo "  Copying executable..." && \
	cp "$(BUILD_DIR)/$(SERVICE_NAME)" "$$TEMP_MACOS/" && \
	echo "  Copying dictionaries..." && \
	cp $(TRIES) "$$TEMP_RESOURCES/" && \
	echo "  Code signing..." && \
	$(REPO_ROOT)/src/tools/sign-bundle.sh library "$$TEMP_MACOS/$(SERVICE_NAME)" && \
	$(REPO_ROOT)/src/tools/sign-bundle.sh bundle "$$TEMP_BUNDLE" $(ENTITLEMENTS) && \
	echo "  Moving to final location..." && \
	rm -rf "$(BUNDLE_DIR)" && \
	mv "$$TEMP_BUNDLE" "$(BUILD_DIR)/" && \
	rm -rf "$$TEMP" && \
	touch "$(MACOS_DIR)/$(SERVICE_NAME)" && \
	echo "✓ Spell server service bundle created at $(BUNDLE_DIR)"

# SwiftPM and the engine's Makefile each know when their output is stale, so
# always ask them. Neither an unchanged executable nor an unchanged trie gets a
# new timestamp, so neither rebuilds the bundle.
$(BUILD_DIR)/$(SERVICE_NAME): FORCE | $(BUILD_DIR)
	swift build $(SWIFT_BUILD_FLAGS)
	@BUILT="$$(swift build $(SWIFT_BUILD_FLAGS) --show-bin-path)/$(SERVICE_NAME)" && \
	{ cmp -s "$$BUILT" $@ || cp "$$BUILT" $@; }

$(TRIES): engine-tries ;

.PHONY: engine-tries
engine-tries:
	@$(MAKE) -C $(ENGINE_DIR) tries

FORCE:

$(BUILD_DIR):
	@mkdir -p $(BUILD_DIR)

# The debug build has its own directory: the two would otherwise rebuild each other.
test: engine-tries
	swift test --scratch-path $(OBJECTS_DIR)-test
	./test_install_service.sh
	./test_service_version.sh

clean:
	@echo "Cleaning build artifacts..."
	@rm -rf $(BUNDLE_DIR) $(BUILD_DIR)/$(SERVICE_NAME) $(OBJECTS_DIR) $(OBJECTS_DIR)-test

install: all
	@./install-service.sh $(BUNDLE_DIR) io.joro.Shaw-Spell.plist
	@echo "Updating services..."
	@/System/Library/CoreServices/pbs -update
	@echo ""
	@echo "Installation complete!"
	@echo "The spell server is now running and will start automatically on login."
	@echo ""
	@echo "To use the spell server:"
	@echo "1. Restart any applications that use spell-checking"
	@echo "2. In System Settings > Keyboard > Text Input > Edit..."
	@echo "3. Look for 'Shaw-Spell' spell checkers in the list"
	@echo ""
	@echo "Logs: $(HOME)/Library/Logs/Shaw-Spell.log"

uninstall:
	@echo "Uninstalling from $(INSTALL_DIR)..."
	@echo "Stopping LaunchAgent..."
	@launchctl unload $(HOME)/Library/LaunchAgents/io.joro.Shaw-Spell.plist 2>/dev/null || true
	@rm -f $(HOME)/Library/LaunchAgents/io.joro.Shaw-Spell.plist
	@rm -rf $(INSTALL_DIR)/$(BUNDLE_NAME)
	@/System/Library/CoreServices/pbs -update
	@echo "Uninstallation complete!"
	@echo ""
	@echo "Note: You may want to remove the log file:"
	@echo "  rm $(HOME)/Library/Logs/Shaw-Spell.log"
