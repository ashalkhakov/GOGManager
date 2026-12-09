# Porting magog

GOGManager is [magog](https://github.com/skeeto/magog) (public domain)
rewritten in Objective-C on the gnustep-patches stack, split into a
server and a desktop app. Not a literal clone: magog's behaviour is kept
(what it downloads, where, how it checks and never loses a file), its
structure is not. Foundation does what magog wrote itself (JSON, HTTP,
threads, files), and the library lives in Core Data rather than in
magog's cache of JSON files.

Ported from magog d148757.

## Architecture

    Core/      GMCore: Foundation and Core Data only. The GOG client, the
               library in Core Data, the folder scan, the view (what each
               file is to the user), downloads, finalizing, the engine
               that runs syncs, scans and downloads on queues.
    Model/     GOGManager.xcdatamodeld: the one model of the library, the
               folder, the settings and the downloads.
    Server/    gogmanager-server: the store served by ODataKit
               (HTTPServerKit), the engine running beside it, its
               operations as OData actions; sign-in optional (JWT, as
               LogBook's).
    Tool/      gogmanager: the command line over a store of its own
               (magog's commands: login, sync, scan, status, fetch,
               install, run...).
    AppKit/    GOGManager.app: the desktop app, a client of a server
               (ODataIncrementalStore over the same model); GOG sign-in
               through the browser and the clipboard, handed to the server;
               games installed on the machine it runs on, their installers
               fetched from the server.
    Docker/    the server's image, FROM scratch, /data a volume holding
               the store, the token and the installers folder.

## magog's modules, and where they went

| magog | GOGManager | status |
|---|---|---|
| base.cpp, json.cpp, md5.cpp | GMBase; NSJSONSerialization; GMMD5 (magog's, portable) | done |
| gog.cpp: URLs, sign-in, token | GMBase, GMSession (token.json in the data folder), GMHTTP (NSURLSession) | done |
| gog.cpp: cached API, resolve, CDN | GMGOG, GMChecksum (no response cache: the store keeps when details were fetched) | done |
| library.cpp | GMLibrary: details into Game/Product/GameFile, sets, name index | done |
| scan.cpp | GMScan, GMFolder: the folder against the store; Galaxy's .state | done |
| view.cpp | GMView: categories, views, counts, old verdicts | done |
| langs.cpp | GMLanguages: languages of extras from their names | done |
| sync.cpp | GMSync: the stages, marks, owned products, rolling refresh | done |
| transfer.cpp | GMTransfer: ranged downloads, checked per chunk, Galaxy partials | done |
| finalize.cpp, safefs.cpp | GMFinalize, GMSafeFS (every change in a library checked and logged) | done |
| trash.cpp (recycling old installers) | GMRecycle (its games checked with GOG first) | done |
| engine.cpp, mailbox.cpp, jobs.cpp, queue.cpp | GMQueue on GCD; QueueItem and Download entities | done |
| sched.cpp, place.cpp (ImGui frames, window placement) | not needed: AppKit | |
| config.cpp | Settings, Library, Alias, Ignore entities; GMEngine | done |
| installs.cpp | GMInstalls, GMInstalled, GMRegistry: what is installed here (GOG's registrations on Windows, GOGManager's record elsewhere); GMInstall, GMMachine: each machine's installs, reported to the server | done |
| install.cpp | GMInstallPlan, GMInstallTask: install, uninstall, upgrade, reinstall; GMServerSource: the installers from the server; GMProcess: a setup and what it starts (a job object on Windows) | done |
| commands.cpp, cli.cpp | Tool/GMTool.m: `gogmanager` (Tests/cli-check.sh) | done |
| gui*.cpp, ui.cpp, theme, fonts, image, wuffs | AppKit/ with XIBs (the install dialog: GMInstallSheetController; GMInstaller behind it) (written by Scripts/xibgen.py, checked against the 2014 HIG by Tests/hig-check.py), a library window with a sidebar, over the server (Tests/app-check.sh) | done |
| jobs.cpp: icons (JOB_ICON) | AppKit/GMIconCache: each game's icon, from GOG's image servers only, kept in the user's caches folder; GMIconTitleCell draws it beside the title | done |
| faults.cpp, fixture.cpp, selftest.cpp, test/*.cpp | Tests/: GMCoreTests.m (XCTest), serve-check.py, the fake GOG (fake-gog.py) | done |

## Kept from magog, on purpose

- Sign-in as GOG Galaxy's client, the code taken from the address of
  GOG's landing page (the desktop app watches the clipboard).
- The token is never sent outside embed.gog.com and api.gog.com.
- A reissue under the same name moves the old file into
  `<game>/old/<date>/`; nothing is replaced or deleted unless asked.
- Galaxy's partial-download layout (`!Temp/<slug>/<file>.download` and
  `.state`), so either can continue the other's download.
- Each 10 MiB chunk checked against GOG's checksum XML; extras by the
  CDN's ETag, which is the file's MD5.
- The rolling refresh (a thirtieth of records each sync) and the update
  marks (docs/gog-notes.md).

## Not as magog, on purpose

- Installers are fetched from the server (`GET /files/<id>`, with the
  app's sign-in) and checked against GOG's MD5 as they arrive: the app
  need not see the installers folder.
- Each machine reports its installs to the server (ReportInstalls), so
  every machine shows where a game is installed.
- Off Windows, a game installs only from a native installer, unpacked:
  Linux's `.sh`, macOS's `.pkg` and `.dmg`. On Linux, a game with only
  Windows installers can be handed to Lutris instead: its community
  installer for GOG's, found by the GOG id as Lutris's own GOG service
  finds games, with GOGManager's installers linked into Lutris's cache as
  the files it asks for; else a Wine prefix running GOG's setups. Either
  carries a version naming no store, so that Lutris doesn't fetch the files
  from its own GOG service.

## Not ported (yet)

- magog's fault injection (faults.cpp) and its platform self-test
  (selftest.cpp): the checks run against a fake GOG instead.
- The Recycle Bin's free-space and path-length checks of Windows
  (trash.cpp's TF_TOOBIG, TF_TOOLONG): a file the bin refuses is kept,
  and the refusal said.
