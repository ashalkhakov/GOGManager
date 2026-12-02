# Porting magog

GOGManager is [magog](https://github.com/skeeto/magog) (public domain)
rewritten in Objective-C on the gnustep-patches stack, split into a
server and a desktop app. Not a literal clone: magog's behaviour is kept
(what it downloads, where, how it checks and never loses a file), its
structure is not. Foundation does what magog wrote itself (JSON, HTTP,
threads, files), and the library lives in Core Data rather than in
magog's cache of JSON files.

Level with magog at 6bb09c9 (2026-12-02). The port began from 706149d
(2026-11-30); of the 37 commits since, those that change what magog
does were taken (see "Taken from later magog" below); the rest are
about its C++ (arenas, i686, the compiler), its Dear ImGui window, or
its JSON-file cache and queue.json, which the store replaces.

## Architecture

    Core/      GMCore: Foundation and Core Data only. The GOG client, the
               library in Core Data, the folder scan, the view (what each
               file is to the user), downloads, finalizing, the engine
               that runs syncs, scans and downloads on queues.
    Model/     GOGManager.xcdatamodeld: the one model of the library, the
               folder, the settings and the downloads. A change is a new
               version (.xccurrentversion), so stores migrate as they open.
               Each entity is Category/Extension: momc generates its
               stored properties as the build goes (Xcode's, FreeCoreData's
               coredata-model.make), and its class, with its rules (what a
               file, a set or a queue item is and may do), is Core's
               (Core/GMGame.m, GMQueueItem.m, ...; GMModel.h names them).
    Server/    gogmanager-server: the store served by ODataKit
               (HTTPServerKit), the engine running beside it, its
               operations as OData actions; sign-in optional (JWT, as
               LogBook's).
    Tool/      gogmanager: the command line over a store of its own
               (magog's commands: login, sync, scan, status, fetch...).
    AppKit/    GOGManager.app: the desktop app, a client of a server
               (ODataIncrementalStore over the same model); GOG sign-in
               through the browser and the clipboard, handed to the server.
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
| commands.cpp, cli.cpp | Tool/GMTool.m: `gogmanager` (Tests/cli-check.sh) | done |
| gui*.cpp, ui.cpp, theme, fonts, image, wuffs | AppKit/ with XIBs (written by Scripts/xibgen.py, checked against the 2014 HIG by Tests/hig-check.py), a library window with a sidebar, over the server (Tests/app-check.sh) | done |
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

## Taken from later magog

- a97c646: sync falls back to a game's first language, as the view
  does (GMFallbackLanguage), so a game listed only in German is resolved
  under an English filter.
- 2bbd582, 7ba78d5 #13: a listing page that names no page count, or
  isn't JSON, fails the sync rather than dropping games; at most 1000
  pages.
- 4e6d6d9 #98: no platform checked wants no installers.
- 32ba6b5: a finished item stops refusing its set once its files are
  gone from the game folder.
- a3367cd: a game whose only old files are in `old/<date>/` is in the
  Old view; the Old count is what the view lists.
- ce57c34, 737a928: a network failure while rechecking, or a staged
  file that can't be hashed while reconciling, holds the item instead of
  failing it or forgetting the file.
- 406e054 #70, #75: a rewritten `.state` is cut to its length; an
  answer from GOG, and Resume, end the network hold.
- 7ba78d5 #15: Retry-After and expires_in bounded before multiplying.
- 406e054 #64: recycling matches a path's exact name before one that
  differs only in case.
- 4dd4b7a: adding sets indexes the queue once per batch.
- 2611c6d: a placed download's folder scan waits while the queue works
  (four times the last scan, 5 to 60 s).
- 406e054 #78: an item that leaves a file to another (the same file at
  the same name, fetched once) records that item (QueueItem.shares, the
  model's second version); removing it blocks this one, saying so,
  instead of letting it finish without the file. Nothing is left to an
  item being removed.

## Not ported (yet)

- magog's fault injection (faults.cpp) and its platform self-test
  (selftest.cpp): the checks run against a fake GOG instead.
- The Recycle Bin's free-space and path-length checks of Windows
  (trash.cpp's TF_TOOBIG, TF_TOOLONG): a file the bin refuses is kept,
  and the refusal said.
