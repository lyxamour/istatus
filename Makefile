.PHONY: install clean

BUILD_DIR ?= $(CURDIR)/build/release
INSTALL_DIR ?= /Applications
BUILD_SCRIPT ?= $(CURDIR)/Scripts/build-release.sh

install:
	@"$(BUILD_SCRIPT)" "$(BUILD_DIR)"
	@"$(CURDIR)/Scripts/install-local.sh" "$(BUILD_DIR)/DerivedData/Build/Products/Release/istatus.app" "$(INSTALL_DIR)"

clean:
	rm -rf -- "$(CURDIR)/build/release" "$(CURDIR)/.scratch/build" "$(CURDIR)/IstatusCore/.build" $(foreach module,CPU RAM Net Load Disk GPU Probe,"$(CURDIR)/Modules/$(module)/.build")
