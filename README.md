# GOGManager

[![Build](https://github.com/ashalkhakov/GOGManager/actions/workflows/build.yml/badge.svg)](https://github.com/ashalkhakov/GOGManager/actions/workflows/build.yml)

**Keeps a folder of [GOG](https://www.gog.com/) offline installers up to
date: a server on your own machine or NAS does the work, and a desktop app
shows you what it found.**

You bought the games, so you keep their installers. GOGManager compares your
installers folder with your GOG library. It tells you which games were
updated and which you don't have yet, then downloads them. It never throws
anything away unless you ask.

![The library on macOS](docs/images/macos-library.png)

It is a port of Chris Wellons' [magog](https://github.com/skeeto/magog) to
Objective-C, split in two:

- **The server** (`gogmanager-server`) runs where your installers live: in
  Docker on a home server, beside a NAS, or on your own computer. It signs
  in to GOG, syncs your library, scans the folder and downloads.
- **The app** (macOS, Linux, Windows) connects to the server over your
  network. It shows your library and tells the server what to do, and
  installs games on the computer it runs on, from the server's installers.
  The one thing it fetches from GOG itself is each game's icon, from GOG's
  image servers, kept in your caches folder.

There is a command line (`gogmanager`) too, which needs no server.

## What it does

- **Finds updates.** It lists installers GOG has reissued or replaced
  with a newer version, and games, DLC and extras you don't have yet.
  Update everything at once, download everything missing, or pick.
- **Keeps your old installers.** When an installer is replaced, the old one
  moves to `<game>/old/<date>/`, with the unchanged parts of its set linked
  beside it, so the old version still installs. Nothing is overwritten or
  deleted unless you ask, and every change is logged.
- **Checks every download.** Each 10 MiB piece is checked against GOG's
  checksums as it arrives, and the whole file again before it is put in
  place.
- **Takes only what you want.** Filter by system (Windows, macOS, Linux)
  and language. Skip DLC, patches or extras. Choose MP3, FLAC, WAV or OGG
  soundtracks.
- **Works alongside GOG Galaxy.** It uses Galaxy's folder layout and partial
  downloads, so either can finish what the other started.
- **Tidies up when asked.** Old installers that a newer set replaces are
  listed, and you can move them to the bin once the game has been checked
  with GOG again.
- **Installs games from your installers.** The app fetches a game's
  installers from the server, checks them, and installs it: on Windows by
  running GOG's installer, on Linux and macOS by unpacking a native one
  (`.sh`, `.pkg`, `.dmg`; on Linux, `.sh` needs `unzip`). On Linux, a game
  with only Windows installers can be handed to Lutris, with the Lutris
  community's installer for GOG's when lutris.net has one (the installers
  GOGManager fetched are linked into Lutris's cache, where Lutris finds them
  as the files it asks for), else in a Wine prefix of its own; Lutris lists
  such a game in its library under its runner, not under GOG. Upgrade, uninstall and play from the library;
  the Installed view lists what is installed here, and each game shows
  which of your computers have it.
- **Reorganizes a folder kept by hand.** If your installers are loose,
  or in folders named your own way, Library → Reorganize Library… moves
  each into its game's folder, after showing you the plan. A file stays
  put whenever its game isn't certain.

## Install

From the [Releases](https://github.com/ashalkhakov/GOGManager/releases/latest)
page:

| Platform | Download | What's in it |
|---|---|---|
| Docker | `ghcr.io/ashalkhakov/gogmanager-server` | The server |
| macOS 14 or later | `GOGManager-macOS-*.zip` | The app, with the server and command line inside |
| Linux x86_64 | `GOGManager-*.AppImage` | The app; `--server` runs the server, `--cli` the command line |
| Windows | `GOGManager-*.msi` | The app, the server and the command line |

Or build it yourself ([Building](#building)).

### 1. Run the server

With Docker, on the machine that holds your installers:

    docker run -d --name gogmanager --restart unless-stopped -p 8080:8080 \
      -v gogmanager:/data -v /path/to/installers:/library \
      ghcr.io/ashalkhakov/gogmanager-server

The server runs as user 10001, so it must be able to write to the folder:
`sudo chown -R 10001 /path/to/installers`.

**Installers on a NAS** (TrueNAS, Synology, a Windows share): run the
server in Docker on any machine and let Docker mount the share over SMB.
You don't need to mount it on the host or install anything.
[`Docker/compose.smb.yml`](Docker/compose.smb.yml) is a ready-made stack.
In Portainer, go to Stacks → Add stack, paste it in, and set `SMB_HOST`,
`SMB_SHARE`, `SMB_USER` and `SMB_PASSWORD` under Environment variables.
The details are in [docs/SERVER.md](docs/SERVER.md#installers-on-a-nas-smb).

Without Docker, the app carries the server, for example
`./GOGManager-*.AppImage --server -Library ~/GOG`
([docs/SERVER.md](docs/SERVER.md#without-docker)).

### 2. Connect the app

1. Open GOGManager and enter the server's address, for example
   `http://homeserver:8080/`.
2. **Library → Sign In to GOG…** opens GOG's sign-in page in your browser.
   Sign in. GOG then lands on a nearly blank page: copy its address from
   the address bar and paste it into the app. The server keeps the sign-in,
   so you do this once.
3. **Library → Sync** reads your GOG library. The sidebar's views fill in:
   Updates, Missing, Downloaded, All Games, Old Installers.
4. Look around. Until you allow it, the server only reads the folder.
   It expects a folder per game named as GOG names the game, as GOG
   Galaxy keeps them (`GOG/<game>/setup_….exe`). If yours are loose or
   named otherwise, the scan's report in Activity says so; once you've
   allowed changes, **Library → Reorganize Library…** moves them into
   game folders, and the folder stays that way.
5. When you're ready, open **Preferences** and choose **Allow GOGManager to
   change this folder**. Then use **Update All** or **Download All
   Missing**, or pick games. Downloads shows the queue, and Activity shows
   each sync and scan with its report.

In Preferences you can also choose which systems, languages and extras to
keep, how often to sync, and how many downloads run at once.

### Keep it on your own network

Anyone who can reach the server can control it. Keep it on your home
network, or require a sign-in with Keycloak or another OpenID Connect
provider ([docs/SERVER.md](docs/SERVER.md#signing-in-with-keycloak-or-another-openid-connect-provider)).

## The command line

`gogmanager` works on its own, without a server:

    gogmanager login                 # prints the address to sign in at; paste back where GOG lands
    gogmanager sync
    gogmanager status ~/GOG          # Updates, Missing, Downloaded, All, Old
    gogmanager plan                  # what updating and downloading would fetch
    gogmanager allow --yes           # let it change the folder
    gogmanager fetch updates missing
    gogmanager recycle old           # old installers into the bin (--yes)
    gogmanager install GAME --yes    # install a game (its slug or id) from the folder
    gogmanager installed             # what is installed on this computer
    gogmanager run GAME              # play it

`gogmanager help` lists every command.

## Building

    make -f Makefile.apple && make -f Makefile.apple check   # macOS (Xcode)
    make && make check                                        # Linux, Windows (GNUstep)

It builds on the libraries `.github/pins.env` names: a patched GNUstep
stack, FreeCoreData, GCDWebServer and ODataKit. The easiest way to build
for Linux is the Docker image that has them:

    docker build -f .tools/gnustep.Dockerfile -t gogmanager-gnustep .
    .tools/gnustep.sh make check

The server's own image: `docker build -f Docker/server.Dockerfile -t
gogmanager-server .`

`make check` never contacts GOG: everything runs against a fake GOG
(`Tests/fake-gog.py`). To run the checks with the installers folder on an
SMB share, set `GM_CHECK_LIBRARY_DIR` to a folder on it.

More reading:

- [docs/SERVER.md](docs/SERVER.md): running the server, its settings,
  PostgreSQL and MySQL, signing in, the API.
- [docs/PORTING.md](docs/PORTING.md): how magog's code maps to this one.
- [docs/gog-notes.md](docs/gog-notes.md): what is known of GOG's API.

## Licence

Free and unencumbered software released into the public domain, as magog
is: see [UNLICENSE](UNLICENSE).

GOG and GOG Galaxy belong to GOG sp. z o.o. GOGManager is not affiliated
with them. Like every third-party GOG downloader, it signs in as Galaxy's
client.
