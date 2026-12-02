# GOGManager on GNUstep: the server, the command line, the desktop app,
# and their checks.
#
# clang, libobjc2, gnustep-make and -base (and -gui for the app),
# FreeCoreData (its momc too), GCDWebServer and ODataKit installed: the
# releases .github/pins.env names (gnustep-release-actions' scripts/deps.sh
# linux unpacks them into /opt/gnustep):
#
#   . /path/to/GNUstep.sh
#   make                     obj/gogmanager-server and obj/gogmanager, with
#                            GOGManager.momd beside them; GOGManager.app
#   make check               the core's XCTest suites (Tests/GNUmakefile,
#                            tools-xctest) against a fake GOG
#                            (Tests/fake-gog.py): signing in, syncing,
#                            scanning, downloading; the server run, and
#                            driven over HTTP as the app drives it
#   make GM_SERVER_ONLY=yes  the server and the command line alone, on
#                            Foundation only
#
# In docker: .tools/gnustep.sh make check
# macOS: Makefile.apple.
#
# This is free and unencumbered software released into the public domain.

ifeq ($(GNUSTEP_MAKEFILES),)
$(error Set GNUSTEP_MAKEFILES (source GNUstep.sh). macOS: make -f Makefile.apple)
endif

include $(GNUSTEP_MAKEFILES)/common.make

CC = clang
OBJC = clang

GM_FLAGS = -fobjc-arc -fblocks -fobjc-runtime=gnustep-2.0 -fconstant-string-class=NSConstantString \
	-fobjc-exceptions -Wall -Wno-unused-parameter
# The core: Foundation and Core Data only, in every target.
GM_CORE = $(sort $(wildcard Core/*.m))
GM_CORE_LIBS = -lCoreData -ldispatch
ifneq ($(filter mingw% windows%,$(GNUSTEP_TARGET_OS)),)
GM_CORE_LIBS += -lshell32
endif

TOOL_NAME = gogmanager-server gogmanager
# The server: the engine, served as OData.
gogmanager-server_OBJC_FILES = Server/GMServer.m $(GM_CORE)
gogmanager-server_INCLUDE_DIRS = -ICore $(ODATASERVICE_INCLUDE_DIRS)
gogmanager-server_OBJCFLAGS = $(GM_FLAGS)
gogmanager-server_TOOL_LIBS += $(ODATASERVICE_LIBS) $(GM_CORE_LIBS)
# The server opens FreeCoreData's SQL stores with dlopen: dlfcn-win32 on
# Windows, which names their DLLs its own way.
ifneq ($(filter mingw% windows%,$(GNUSTEP_TARGET_OS)),)
gogmanager-server_TOOL_LIBS += -ldl
gogmanager-server_CPPFLAGS += '-DGM_STORE_LIBRARY_FORMAT=@"%@-0.dll"'
endif

# The command line: the engine in its own process, a store of its own.
gogmanager_OBJC_FILES = Tool/GMTool.m $(GM_CORE)
gogmanager_INCLUDE_DIRS = -ICore
gogmanager_OBJCFLAGS = $(GM_FLAGS)
gogmanager_TOOL_LIBS += $(GM_CORE_LIBS)

# The desktop app, a client of a server: its windows and menus the XIBs;
# signed in to a server by ODataSync's ODataSignIn. GOGManagerInfo.plist
# is what its About panel shows.
ifneq ($(GM_SERVER_ONLY),yes)
APP_NAME = GOGManager
VERSION = 0.0.0
# The updater's GNUstep half (AppKit/GMUpdater.h); the Apple half is Makefile.apple's.
GOGManager_OBJC_FILES = $(filter-out AppKit/GMUpdater-Apple.m,$(wildcard AppKit/*.m)) $(GM_CORE)
GOGManager_INCLUDE_DIRS = -ICore -IAppKit $(ODATASYNC_INCLUDE_DIRS)
GOGManager_OBJCFLAGS = $(GM_FLAGS)
# GSUpdater, the stack's: the app's updates (AppKit/GMUpdater-GNUstep.m).
GOGManager_GUI_LIBS += $(ODATASYNC_LIBS) $(GM_CORE_LIBS) -lGSUpdater
GOGManager_RESOURCE_FILES = $(wildcard AppKit/*.xib) Icons/GOGManager.png
GOGManager_MAIN_MODEL_FILE = MainMenu.xib
GOGManager_APPLICATION_ICON = GOGManager.png
endif

# The model, and its classes' generated properties
GM_MODEL_TARGETS = gogmanager-server gogmanager $(if $(filter yes,$(GM_SERVER_ONLY)),,GOGManager)
$(foreach t,$(GM_MODEL_TARGETS),$(eval $(t)_XCDATAMODELD_FILES = Model/GOGManager.xcdatamodeld)$(eval $(t)_COREDATA_CODEGEN = yes))
include $(GNUSTEP_MAKEFILES)/coredata-model.make

-include GNUmakefile.preamble
ifneq ($(GM_SERVER_ONLY),yes)
include $(GNUSTEP_MAKEFILES)/application.make
endif
include $(GNUSTEP_MAKEFILES)/tool.make
-include GNUmakefile.postamble

# The model, compiled beside the tools, where they find it; and in the
# app's resources.
after-all::
	rm -rf obj/GOGManager.momd && momc Model/GOGManager.xcdatamodeld obj/GOGManager.momd
	if [ -d GOGManager.app ]; then rm -rf GOGManager.app/Resources/GOGManager.momd && cp -R obj/GOGManager.momd GOGManager.app/Resources/; fi

# Installed, the tools find it beside themselves too.
after-install::
	@server=$$(find "$(GNUSTEP_TOOLS)" -type f \( -name gogmanager-server -o -name gogmanager-server.exe \) -perm -u+x | head -n 1); \
	  [ -n "$$server" ] || { echo "install: no gogmanager-server under $(GNUSTEP_TOOLS)"; exit 1; }; \
	  rm -rf "$$(dirname "$$server")/GOGManager.momd" && cp -R obj/GOGManager.momd "$$(dirname "$$server")/"
# Windows: the app's launcher in Tools (a shell script) is gogmanager.exe's
# name to MSYS, which writes one over the other; the app starts from its
# shortcut, so the launcher goes.
ifneq ($(filter mingw% windows%,$(GNUSTEP_TARGET_OS)),)
	@rm -f "$(GNUSTEP_TOOLS)/GOGManager"
	@[ "$$(head -c 2 "$(GNUSTEP_TOOLS)/gogmanager.exe" 2>/dev/null)" = MZ ] \
	  || { echo "install: $(GNUSTEP_TOOLS)/gogmanager.exe is missing or not a program"; exit 1; }
endif

# The fake GOG, on a port of its own for the run.
GM_FAKE = Tests/with-fake-gog.sh

check:: all
	python3 Tests/hig-check.py AppKit/*.xib
	$(MAKE) -C Tests
	GM_MOMD=$(CURDIR)/obj/GOGManager.momd $(GM_FAKE) xctest Tests/GMCoreTests.bundle
	$(GM_FAKE) python3 Tests/serve-check.py obj/gogmanager-server
	$(GM_FAKE) Tests/cli-check.sh obj/gogmanager
ifneq ($(GM_SERVER_ONLY),yes)
	$(GM_FAKE) $(XVFB) Tests/app-check.sh obj/gogmanager-server GOGManager.app/GOGManager
	GM_CHECK_OIDC=1 $(GM_FAKE) $(XVFB) Tests/app-check.sh obj/gogmanager-server GOGManager.app/GOGManager
endif

# The app, under X: xvfb-run where there is no display.
XVFB = $(if $(DISPLAY),,$(shell command -v xvfb-run >/dev/null 2>&1 && echo xvfb-run -a))

after-clean::
	$(MAKE) -C Tests clean
