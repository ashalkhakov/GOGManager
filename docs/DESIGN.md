# Design

GOGManager's objects are designed by their responsibilities (Wirfs-Brock and
Wilkerson's Responsibility-Driven Design; Wirfs-Brock and McKean, *Object
Design: Roles, Responsibilities, and Collaborations*). Each responsibility,
something an object knows, does or decides, has one owner: the object that
holds the information it needs. Others ask that object; they do not work it
out again.

## Roles

| Role | Here |
|---|---|
| **Information holder** knows facts and answers questions about them | the model's objects (`Model/GOGManager.xcdatamodeld`, classes in `Core/`): `GMGame`, `GMFileSet`, `GMGameFile`, `GMQueueItem`, `GMSettings`, `GMInstall`; and this machine's `GMInstalled`, `GMMachine` |
| **Structurer** keeps objects and the links between them | `GMStore`, `GMLibrary`, `GMLibraryFolder`, `GMInstalls`, `GMConnection` (the app's) |
| **Service provider** does one kind of work on request | `GMGOG`, `GMHTTP`, `GMSession`, `GMTransfer`, `GMSafeFS`, `GMScan`, `GMMD5`, `GMChecksum`, `GMProcess`, `GMRegistry`, `GMServerSource`, `GMLutris` |
| **Coordinator** runs a process by asking others, deciding little | `GMEngine`, `GMSync`, `GMQueue`, `GMFinalize`, `GMRecycle`, `GMSort`, `GMInstallTask`, `GMInstaller`, the server's actions (`GMServerActions`) |
| **Controller** decides how a screen answers the user | `GMAppDelegate`, `GMMainWindowController`, `GMPreferencesController`, `GMGOGSignInController`, `GMInstallSheetController`; the command line (`Tool/GMTool.m`) |
| **Interfacer** turns objects into what a person sees, and back | `GMIconTitleCell`, `GMIconCache`, the XIBs (`Scripts/xibgen.py`) |

## Where a responsibility goes

- **What an object knows or can work out from what it holds** is a method of
  its class: a file set's key as shown (`GMShownSetKey`), a queue item's
  status, the settings' languages in order, a view's games under a search.
- **What each file is to the user** (wanted, its category, which views list
  a game, the counts) is `GMView`'s, computed into the store once, so the
  server, the command line and the app agree. Nobody works it out again.
- **Making a new object** is its class's (`+[GMSettings inContext:]`,
  `+[GMMachine thisMachine]`). **Finding objects** is the class's too
  (`+[GMQueueItem anyUnfinishedOfGame:in:]`,
  `+[GMInstall machineNamesHaving:among:except:]`).
- **A change in an installers folder** goes through `GMSafeFS` and nothing
  else. **A change to this machine's installs** is a `GMInstallTask`'s,
  from a `GMInstallPlan`.
- **A process across objects** (a sync, the queue, an install) is a
  coordinator's: it asks the objects and the services, and holds no facts of
  its own.
- **A controller** asks the model and the coordinators and shows what they
  answer. It does not create domain objects field by field, write queries
  the model answers, or decide what the model decides.
- **A free C function** is only for what belongs to no object: names and
  paths as file systems take them, sizes and dates in words
  (`GMHumanBytes`, `GMShownPath`), this machine's system (`GMThisOS`).

## Cards

### Engine (`GMEngine`)
- **Knows:** its store, its installers folder, the GOG session.
- **Does:** runs one sync or scan at a time, each an Activity in the store;
  keeps the download queue; works the view out again whenever what it
  depends on changes; finds a file in the library by id for the server's
  `/files/<id>`.
- **Collaborates with:** `GMSync`, `GMScan`, `GMQueue`, `GMView`,
  `GMLibraryFolder`, `GMSession`.

### Game (`GMGame`), file set (`GMFileSet`), file (`GMGameFile`)
- **Knows:** a game's products (the game first, then its DLCs), their sets
  and files as GOG lists them; a file's name at the CDN, size and MD5;
  what the scan found of it in the folder.
- **Decides:** a set's key as shown; which of a game's sets match a search.
- **Collaborates with:** `GMView` (what each is to the user), `GMLibrary`.

### View (`GMView`)
- **Decides:** what each file is to the user, which games each view lists,
  and their counts, under the settings' filter.
- **Finds:** the games in a view, under a search.
- **Collaborates with:** `GMSettings`, `GMIgnore`, `GMAlias`, `GMOldFile`.

### Queue (`GMQueue`), queue item (`GMQueueItem`)
- **Knows:** an item's files, its state, whether it is paused.
- **Decides:** an item's status as shown, whether a game has an unfinished
  item.
- **Does:** starts transfers while there is room, applies their outcomes,
  finalizes an item whose files are all staged.
- **Collaborates with:** `GMTransfer`, `GMFinalize`, `GMSafeFS`, `GMGOG`.

### Settings (`GMSettings`)
- **Knows:** what the views take (systems, languages in order, kinds of
  files), how the server works, whether it may change the folder.

### Install (`GMInstall`)
- **Knows:** a game or DLC installed on one machine, as that machine last
  reported it: its id, its name, its version, whether it is present.
- **Does:** replaces one machine's installs with what it reports.
- **Finds:** the names of the machines that have a game installed.
- **Collaborates with:** the server's `ReportInstalls`, `GMInstaller`.

### This machine (`GMMachine`)
- **Knows:** its id (made once and kept), its name, its system.

### Installed here (`GMInstalls`, `GMInstalled`, `GMProgram`)
- **Knows:** what is installed on this machine: on Windows from GOG's
  registrations, elsewhere from GOGManager's own record; each install's
  folder, version, DLC and programs; the program chosen to play.
- **Decides:** whether a game may be installed fresh, or uninstalled.
- **Does:** records an unpacked install and forgets it; a program starts
  itself.
- **Collaborates with:** `GMRegistry`.

### Install plan (`GMInstallPlan`, `GMInstallRequest`, `GMInstallStep`)
- **Knows:** what an install, uninstall, upgrade or reinstall runs, step by
  step, and where; its notes; why it is refused.
- **Decides:** which set each step installs on this system, the target
  folder, whether an installed game's upgrade is ready.
- **Collaborates with:** `GMGame`, `GMInstalls`, `GMSettings` (the
  languages).

### Install task (`GMInstallTask`)
- **Does:** checks what a plan can't (the queue, the folder, what runs from
  it); fetches each set's parts from a source, checked against GOG's MD5s;
  runs the steps one at a time, each judged by the registrations it leaves,
  the rest skipped after one that didn't succeed.
- **Collaborates with:** `GMInstallPlan`, `GMInstallSource`
  (`GMServerSource`), `GMProcess`, `GMInstalls`, `GMLutris`.

### Lutris (`GMLutris`)
- **Knows:** how Lutris takes a GOG game: lutris.net's installers for the
  game's GOG id, and which of them is for GOG's installers with files to
  select that GOGManager's fill; else GOGManager's own Wine script; where
  Lutris's cache is, from its lutris.conf.
- **Does:** names the installers fetched in such an installer's files and
  links them into Lutris's cache; finds where Lutris installed a game.
- **Collaborates with:** `GMHTTP`, `GMProcess`.

### Server source (`GMServerSource`)
- **Does:** fetches a file from the server's `/files/<id>` with the app's
  sign-in, hashing it as it arrives; refuses one cut short or whose MD5
  differs; checks free space first.
- **Collaborates with:** `GMHTTP`.

### Server actions (`GMServerActions`)
- **Does:** turns each OData operation into a request to the engine (Sync,
  Download, Verify, ReportInstalls…), refusing what is malformed.
- **Collaborates with:** `GMEngine`, `GMInstall`.

### Connection (`GMConnection`)
- **Knows:** the server's store as Core Data, the sign-in, whether it is
  connected.
- **Does:** runs every read, operation and save as a job off the main
  thread, one at a time, answering on the main thread.

### Installer (`GMInstaller`)
- **Knows:** this machine's installs as last read; which installed games
  have an upgrade ready; where a game is installed (here, and the other
  machines); the install folder; whether Windows-only games go to Lutris.
- **Does:** reads the installs again and reports them to the server when
  they changed; prepares one install task at a time in a job of the
  connection's, fetches and runs it off the main thread; plays a program.
- **Collaborates with:** `GMConnection`, `GMInstalls`, `GMInstallPlan`,
  `GMInstallTask`, `GMServerSource`, `GMMachine`.

### Main window (`GMMainWindowController`)
- **Does:** shows the places and their games, the downloads and the
  activity; passes the user's requests to the connection (operations) and
  the installer (install, upgrade, uninstall, play).
- **Collaborates with:** `GMConnection`, `GMInstaller`,
  `GMInstallSheetController`, `GMView`.

### Install sheet (`GMInstallSheetController`)
- **Does:** shows an install task's stages (checking, fetching, the plan
  with its DLC to pick, each step, what failed) and passes on what the user
  asks: go, cancel or skip the rest, skip verifying, show the log or the
  folder left behind.
- **Collaborates with:** `GMInstaller`, `GMInstallTask`.

### Preferences (`GMPreferencesController`)
- **Does:** shows the server's settings and saves each change at once; the
  install folder and the Lutris hand-off are the installer's.
- **Collaborates with:** `GMConnection`, `GMInstaller`.

### Command line (`Tool/GMTool.m`)
- **Does:** parses a command and asks the engine, or for installs the plan
  and the task, then prints what they answer; the data folder follows
  `--datadir`.
- **Collaborates with:** `GMEngine`, `GMInstallPlan`, `GMInstallTask`,
  `GMInstalls`.
