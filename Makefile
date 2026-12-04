.PHONY: install clean build test

BUILD_DIR ?= $(CURDIR)/build/release
INSTALL_DIR ?= /Applications
BUILD_SCRIPT ?= $(CURDIR)/Scripts/build-release.sh

# Debug 构建：复用 build-release.sh 的 xcodebuild 参数（ad-hoc 签名），仅换 Debug 配置
BUILD_DEBUG_DIR ?= $(CURDIR)/build/debug
MODULES := CPU RAM Net Load Disk GPU Probe Brightness KeepAwake

build:
	CONFIGURATION=Debug "$(BUILD_SCRIPT)" "$(BUILD_DEBUG_DIR)"

test:
	@if grep -rnE 'suiteName( *=|:) *"[^"]' IstatusCore/Tests Modules/*/Tests; then \
		echo "error: test UserDefaults suite names must start with NSTemporaryDirectory(); see .claude/rules/host-and-ci-gotchas.md" >&2; exit 1; \
	fi
	@set -e; \
	swift test --package-path "$(CURDIR)/IstatusCore"; \
	for module in $(MODULES); do \
		if [ "$$module" = "Load" ]; then \
			swift test --package-path "$(CURDIR)/Modules/$$module" --enable-xctest; \
		else \
			swift test --package-path "$(CURDIR)/Modules/$$module"; \
		fi; \
	done

install:
	@"$(BUILD_SCRIPT)" "$(BUILD_DIR)"
	@"$(CURDIR)/Scripts/install-local.sh" "$(BUILD_DIR)/DerivedData/Build/Products/Release/istatus.app" "$(INSTALL_DIR)"

clean:
	rm -rf -- "$(CURDIR)/build/release" "$(CURDIR)/.scratch/build" "$(CURDIR)/IstatusCore/.build" $(foreach module,$(MODULES),"$(CURDIR)/Modules/$(module)/.build")
