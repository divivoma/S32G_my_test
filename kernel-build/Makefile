# Makefile for building S32G3 kernel .deb packages
# Cross-compiles NXP S32CC kernel for ARM64

SHELL := /bin/bash

# Directories
KERNEL_SRC := $(realpath ../linux)
BUILD_DIR := $(CURDIR)/build
OUTPUT_DIR := $(CURDIR)/output

# Cross-compilation settings
ARCH := arm64
CROSS_COMPILE := aarch64-linux-gnu-
LOCALVERSION := -s32g3-ros2

# Kernel configuration
DEFCONFIG := s32cc_defconfig

# Number of parallel jobs (adjust based on host CPU)
JOBS := $(shell nproc)

# Required disk space in MB
REQUIRED_SPACE_MB := 2000

.PHONY: all check-deps check-space menuconfig build deb clean distclean help

all: check-deps check-space build

help:
	@echo "S32G3 Kernel Build System"
	@echo "========================="
	@echo ""
	@echo "Targets:"
	@echo "  all          - Build kernel .deb packages (default)"
	@echo "  check-deps   - Check build dependencies"
	@echo "  check-space  - Verify disk space"
	@echo "  defconfig    - Configure kernel with s32cc_defconfig"
	@echo "  menuconfig   - Interactive kernel configuration"
	@echo "  build        - Build kernel image and modules"
	@echo "  deb          - Create .deb packages"
	@echo "  clean        - Clean build artifacts"
	@echo "  distclean    - Remove all build files and output"
	@echo ""
	@echo "Variables:"
	@echo "  JOBS=$(JOBS)  - Parallel build jobs"
	@echo "  KERNEL_SRC=$(KERNEL_SRC)"
	@echo ""
	@echo "Output: $(OUTPUT_DIR)/"

check-deps:
	@echo "Checking build dependencies..."
	@command -v $(CROSS_COMPILE)gcc >/dev/null 2>&1 || { \
		echo "ERROR: Cross-compiler not found: $(CROSS_COMPILE)gcc"; \
		echo "Install with: sudo apt-get install gcc-aarch64-linux-gnu"; \
		exit 1; \
	}
	@command -v make >/dev/null 2>&1 || { echo "ERROR: make not found"; exit 1; }
	@command -v bc >/dev/null 2>&1 || { echo "ERROR: bc not found"; exit 1; }
	@command -v flex >/dev/null 2>&1 || { echo "ERROR: flex not found"; exit 1; }
	@command -v bison >/dev/null 2>&1 || { echo "ERROR: bison not found"; exit 1; }
	@[ -d "$(KERNEL_SRC)" ] || { echo "ERROR: Kernel source not found at $(KERNEL_SRC)"; exit 1; }
	@echo "All dependencies satisfied"

check-space:
	@echo "Checking disk space..."
	@available=$$(df -m $(CURDIR) | tail -1 | awk '{print $$4}'); \
	if [ "$$available" -lt "$(REQUIRED_SPACE_MB)" ]; then \
		echo "ERROR: Need $(REQUIRED_SPACE_MB)MB, only $${available}MB available"; \
		echo ""; \
		echo "Options:"; \
		echo "  1. Free up disk space"; \
		echo "  2. Build on a machine with more space"; \
		echo "  3. Use 'make build-minimal' for smaller build"; \
		exit 1; \
	fi
	@echo "Disk space OK: $$(df -m $(CURDIR) | tail -1 | awk '{print $$4}')MB available"

$(BUILD_DIR):
	mkdir -p $(BUILD_DIR)

$(OUTPUT_DIR):
	mkdir -p $(OUTPUT_DIR)

defconfig: $(BUILD_DIR)
	@echo "Configuring kernel with $(DEFCONFIG)..."
	$(MAKE) -C $(KERNEL_SRC) O=$(BUILD_DIR) ARCH=$(ARCH) \
		CROSS_COMPILE=$(CROSS_COMPILE) $(DEFCONFIG)
	@echo "Applying local version: $(LOCALVERSION)"
	@echo 'CONFIG_LOCALVERSION="$(LOCALVERSION)"' >> $(BUILD_DIR)/.config
	$(MAKE) -C $(KERNEL_SRC) O=$(BUILD_DIR) ARCH=$(ARCH) \
		CROSS_COMPILE=$(CROSS_COMPILE) olddefconfig

menuconfig: defconfig
	$(MAKE) -C $(KERNEL_SRC) O=$(BUILD_DIR) ARCH=$(ARCH) \
		CROSS_COMPILE=$(CROSS_COMPILE) menuconfig

build: defconfig
	@echo "Building kernel image and modules..."
	$(MAKE) -C $(KERNEL_SRC) O=$(BUILD_DIR) ARCH=$(ARCH) \
		CROSS_COMPILE=$(CROSS_COMPILE) -j$(JOBS) Image modules dtbs
	@echo "Build complete"
	@ls -lh $(BUILD_DIR)/arch/arm64/boot/Image
	@echo "Device trees built:"
	@ls $(BUILD_DIR)/arch/arm64/boot/dts/freescale/s32g*.dtb 2>/dev/null || echo "  (none found)"

deb: build $(OUTPUT_DIR)
	@echo "Creating .deb packages..."
	$(MAKE) -C $(KERNEL_SRC) O=$(BUILD_DIR) ARCH=$(ARCH) \
		CROSS_COMPILE=$(CROSS_COMPILE) -j$(JOBS) bindeb-pkg
	@mv $(KERNEL_SRC)/../linux-*.deb $(OUTPUT_DIR)/ 2>/dev/null || \
		mv $(BUILD_DIR)/../linux-*.deb $(OUTPUT_DIR)/ 2>/dev/null || true
	@echo ""
	@echo "Packages created in $(OUTPUT_DIR):"
	@ls -lh $(OUTPUT_DIR)/*.deb 2>/dev/null || echo "  (packages may be in parent directory)"

# Build only essential components to save space
build-minimal: defconfig
	@echo "Building minimal kernel (image only, no modules)..."
	$(MAKE) -C $(KERNEL_SRC) O=$(BUILD_DIR) ARCH=$(ARCH) \
		CROSS_COMPILE=$(CROSS_COMPILE) -j$(JOBS) Image
	@echo "Building device trees..."
	$(MAKE) -C $(KERNEL_SRC) O=$(BUILD_DIR) ARCH=$(ARCH) \
		CROSS_COMPILE=$(CROSS_COMPILE) -j$(JOBS) dtbs
	@echo "Minimal build complete"
	@ls -lh $(BUILD_DIR)/arch/arm64/boot/Image

# Copy artifacts without creating packages
install-local: build
	@echo "Copying kernel artifacts to $(OUTPUT_DIR)..."
	mkdir -p $(OUTPUT_DIR)/boot
	cp $(BUILD_DIR)/arch/arm64/boot/Image $(OUTPUT_DIR)/boot/
	cp $(BUILD_DIR)/arch/arm64/boot/dts/freescale/s32g399a-rdb3.dtb $(OUTPUT_DIR)/boot/ 2>/dev/null || true
	cp $(BUILD_DIR)/arch/arm64/boot/dts/freescale/s32g3*.dtb $(OUTPUT_DIR)/boot/ 2>/dev/null || true
	@echo "Installing modules..."
	$(MAKE) -C $(KERNEL_SRC) O=$(BUILD_DIR) ARCH=$(ARCH) \
		CROSS_COMPILE=$(CROSS_COMPILE) INSTALL_MOD_PATH=$(OUTPUT_DIR) modules_install
	@echo ""
	@echo "Artifacts installed to $(OUTPUT_DIR)/"
	@du -sh $(OUTPUT_DIR)

clean:
	@echo "Cleaning build directory..."
	rm -rf $(BUILD_DIR)

distclean: clean
	@echo "Removing all output..."
	rm -rf $(OUTPUT_DIR)
