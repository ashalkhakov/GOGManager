# The core's XCTest suites on GNUstep (tools-xctest,
# https://github.com/gnustep/tools-xctest): GMCoreTests.bundle, the core
# built into it. The top GNUmakefile's check builds and runs it:
#
#   GM_MOMD=$PWD/obj/GOGManager.momd Tests/with-fake-gog.sh xctest Tests/GMCoreTests.bundle
#
# This is free and unencumbered software released into the public domain.

ifeq ($(GNUSTEP_MAKEFILES),)
$(error Set GNUSTEP_MAKEFILES (source GNUstep.sh).)
endif

include $(GNUSTEP_MAKEFILES)/common.make

CC = clang
OBJC = clang

GM_CORE = $(sort $(wildcard ../Core/*.m))
GM_CORE_LIBS = -lCoreData -ldispatch
ifneq ($(filter mingw% windows%,$(GNUSTEP_TARGET_OS)),)
GM_CORE_LIBS += -lshell32
endif

BUNDLE_NAME = GMCoreTests
GMCoreTests_NEEDS_GUI = no
GMCoreTests_OBJC_FILES = GMCoreTests.m $(GM_CORE)
GMCoreTests_INCLUDE_DIRS = -I../Core
GMCoreTests_OBJCFLAGS = -fobjc-arc -fblocks -fobjc-runtime=gnustep-2.0 -fconstant-string-class=NSConstantString \
	-fobjc-exceptions -Wall -Wno-unused-parameter
GMCoreTests_OBJC_LIBS += $(GM_CORE_LIBS) -lXCTest
# The model's classes' generated properties (FreeCoreData's momc)
GMCoreTests_XCDATAMODELD_FILES = ../Model/GOGManager.xcdatamodeld
GMCoreTests_COREDATA_CODEGEN = yes
include $(GNUSTEP_MAKEFILES)/coredata-model.make

-include GNUmakefile.preamble
include $(GNUSTEP_MAKEFILES)/bundle.make
-include GNUmakefile.postamble
