#
#  Dye —— 抖音 UI 增强插件（模块化 hook 框架）
#

TARGET = iphone:clang:latest:14.0
ARCHS = $(if $(DYKILLER_SELFSIGN_ARCH),$(DYKILLER_SELFSIGN_ARCH),arm64 arm64e)

INSTALL_TARGET_PROCESSES = Aweme

DK_VERSION := $(shell awk -F': *' '$$1 == "Version" { print $$2; exit }' control)
DYKILLER_PACKAGE_SCHEME ?= $(if $(THEOS_PACKAGE_SCHEME),$(THEOS_PACKAGE_SCHEME),rootful)

ifeq ($(strip $(DK_VERSION)),)
$(error Missing Version in control)
endif

ifeq ($(DYKILLER_PACKAGE_SCHEME),rootful)
unexport THEOS_PACKAGE_SCHEME
DYKILLER_PACKAGE_SUFFIX = arm-rootful
else ifeq ($(DYKILLER_PACKAGE_SCHEME),rootless)
export THEOS_PACKAGE_SCHEME = rootless
DYKILLER_PACKAGE_SUFFIX = arm64-rootless
else ifeq ($(DYKILLER_PACKAGE_SCHEME),roothide)
export THEOS_PACKAGE_SCHEME = roothide
DYKILLER_PACKAGE_SUFFIX = arm64e-roothide
else
$(error Unsupported DYKILLER_PACKAGE_SCHEME: $(DYKILLER_PACKAGE_SCHEME))
endif

# Capture the explicit request before Theos defines its default DEBUG value.
Dye_ENABLE_DIAGNOSTICS := $(if $(filter test,$(GITHUB_REF_NAME)),1,$(if $(filter 1,$(DEBUG)),1,0))
ifeq ($(Dye_ENABLE_DIAGNOSTICS),0)
# Page and audio export are local tools. The external provider remains test-only.
Dye_SOURCE_EXCLUSIONS = -path src/Debug/DKFlexKingDebugProvider.xm -prune -o
endif

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = Dye
Dye_FILES := $(shell find src $(Dye_SOURCE_EXCLUSIONS) -type f \( -name '*.m' -o -name '*.mm' -o -name '*.x' -o -name '*.xm' -o -name '*.c' -o -name '*.cc' -o -name '*.cpp' \) -print | sort)
Dye_INCLUDE_DIRS := $(shell find src -type d | sort)
Dye_CFLAGS = -fobjc-arc -w -Os -fvisibility=hidden -ffunction-sections -fdata-sections \
	-fmodules-cache-path=$(CURDIR)/debug/details/cache/module-cache \
	$(addprefix -I,$(Dye_INCLUDE_DIRS)) -DDK_VERSION=@\"$(DK_VERSION)\" -DDK_ENABLE_DIAGNOSTICS=$(Dye_ENABLE_DIAGNOSTICS)

ifeq ($(GITHUB_REF_NAME),test)
Dye_CFLAGS += -DDK_TEST_BUILD=1
endif

Dye_FRAMEWORKS = UIKit Foundation QuartzCore CoreGraphics CoreImage CoreText Photos PhotosUI ImageIO UniformTypeIdentifiers AudioToolbox MediaPlayer AVFAudio AVFoundation CoreMedia CoreVideo CoreMotion MediaToolbox Accelerate Network MetricKit
Dye_LDFLAGS += -lz -Wl,-dead_strip -Wl,-x
Dye_LOGOS_DEFAULT_GENERATOR = internal

ifneq ($(DYKILLER_SELFSIGN_ARCH),)
Dye_INSTALL_PATH = @rpath
Dye_LDFLAGS += -Wl,-headerpad,0x400
ifeq ($(DYKILLER_SELFSIGN_ARCH),arm64)
Dye_LDFLAGS += -Wl,-no_fixup_chains
else
Dye_LDFLAGS += -Wl,-fixup_chains
endif
endif

export THEOS_STRICT_LOGOS = 0
export ERROR_ON_WARNINGS = 0
export LOGOS_DEFAULT_GENERATOR = internal

include $(THEOS_MAKE_PATH)/tweak.mk

clean::
	@rm -rf .theos packages

package-rootful::
	@rm -rf .theos
	@$(MAKE) all package DYKILLER_PACKAGE_SCHEME=rootful FINALPACKAGE=1

package-rootless::
	@rm -rf .theos
	@$(MAKE) all package DYKILLER_PACKAGE_SCHEME=rootless FINALPACKAGE=1

package-roothide::
	@if [ -d "$(THEOS_VENDOR_MODULE_PATH)/roothide" ] || [ -d "$(THEOS_MODULE_PATH)/roothide" ]; then \
		rm -rf .theos; \
		$(MAKE) all package DYKILLER_PACKAGE_SCHEME=roothide FINALPACKAGE=1; \
	elif [ "$$GITHUB_ACTIONS" = "true" ]; then \
		echo "error: roothide Theos package scheme is required in CI."; \
		exit 1; \
	else \
		echo "warning: roothide Theos package scheme not found; skipped roothide package."; \
	fi

all-packages::
	@rm -rf packages
	@mkdir -p packages
	@$(MAKE) package-rootful FINALPACKAGE=1
	@$(MAKE) package-rootless FINALPACKAGE=1
	@$(MAKE) package-roothide FINALPACKAGE=1
	@$(MAKE) selfsign-arm64 FINALPACKAGE=1
	@$(MAKE) selfsign-arm64e FINALPACKAGE=1

.PHONY: selfsign-arm64 selfsign-arm64e
selfsign-arm64 selfsign-arm64e: selfsign-%:
	@rm -rf .theos
	@$(MAKE) all DYKILLER_PACKAGE_SCHEME=rootful DYKILLER_SELFSIGN_ARCH=$* FINALPACKAGE=1

ifneq ($(DYKILLER_SELFSIGN_ARCH),)
after-all:: internal-all
	@mkdir -p packages
	@cp "$(THEOS_OBJ_DIR)/$(TWEAK_NAME).dylib" "packages/$(TWEAK_NAME)_$(DK_VERSION)_$(DYKILLER_SELFSIGN_ARCH).dylib"
endif

before-package::
ifneq ($(THEOS_PACKAGE_INSTALL_PREFIX),)
	@mkdir -p "$(_THEOS_SCHEME_STAGE)"
endif

after-package::
	@mkdir -p packages
	@DEB=$$(cat "$(_THEOS_LOCAL_DATA_DIR)/last_package" 2>/dev/null || true); \
	 OUT="packages/$(TWEAK_NAME)_$(DK_VERSION)_$(DYKILLER_PACKAGE_SUFFIX).deb"; \
	 if [ -n "$$DEB" ] && [ -f "$$DEB" ]; then mv -f "$$DEB" "$$OUT"; fi
	@echo "==> 成品: packages/$(TWEAK_NAME)_$(DK_VERSION)_$(DYKILLER_PACKAGE_SUFFIX).deb"
