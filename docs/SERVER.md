# Running the server

`gogmanager-server` keeps a folder of GOG offline installers up to date:
it signs in to GOG, syncs your library, scans the folder, and downloads
what is missing or was reissued. The desktop app connects to it, shows
what it found, and tells it what to do. The server keeps its state in a
store (SQLite by default, or PostgreSQL or MySQL/MariaDB), its GOG
sign-in in a file of its data folder, and works on the installers folder
it is given.

## With Docker

    docker run -d --name gogmanager -p 8080:8080 \
      -v gogmanager:/data -v /path/to/your/installers:/library \
      ghcr.io/ashalkhakov/gogmanager-server

Then open the desktop app, connect to `http://<host>:8080/`, and sign it
in to GOG (Library → Sign In to GOG…: sign in in your browser, copy the
address of the page GOG lands on, and the app hands it to the server).

The installers folder is read-only until you allow changes (Preferences →
"Allow GOGManager to change this folder", or `GM_WRITABLE=YES`). Its identity is
recorded then: if a different folder is later mounted at the same path,
nothing is changed in it until you allow changes again.

The image runs as user 10001: the installers volume must be writable by
it (`chown -R 10001 /path/to/your/installers`, or `--user` with your own
id).

## Installers on a NAS (SMB)

The installers folder can be an SMB share on another machine: TrueNAS,
Synology, a Windows share. Docker mounts it on the host running the
server when the container starts. Nothing needs installing on that host,
and the share doesn't need mounting there first.
[`Docker/compose.smb.yml`](../Docker/compose.smb.yml) is the stack:

    SMB_HOST=192.168.1.20 SMB_SHARE=GOG SMB_USER=gog SMB_PASSWORD=secret \
      docker compose -f Docker/compose.smb.yml up -d

In Portainer: Stacks → Add stack → Web editor, paste the file in, and add
the same four variables under Environment variables (`HOST_PORT` too, if
8080 is taken).

- `SMB_HOST` is the NAS's own address, best its IP address. A name that
  leads to a reverse proxy (Nginx Proxy Manager, Traefik) won't work: a
  proxy passes web traffic, not SMB.
- `SMB_SHARE` is the share's name as the NAS lists it, then a folder in it
  if the installers aren't at its top: `Media/Games/GOG`, with no leading
  slash. A leading slash makes the mount fail with "invalid argument".

- **Only the installers go on the share.** The store and the GOG sign-in
  stay in the local `data` volume. SQLite can't lock its database over SMB
  ("database is locked"). If you want the store elsewhere, use PostgreSQL
  or MySQL, not a share.
- **The SMB user** needs read and write access to the share. Files the
  server writes belong to that user on the NAS. Inside the container the
  mount's `uid=10001,gid=10001` makes them the server's, which it needs
  for its bin (`.Trash-10001` at the top of the share).
- **Hard links.** An old set is completed by linking its unchanged parts,
  so the share must allow hard links. Samba allows them (TrueNAS and
  Synology use Samba). If moving an old set aside fails on a link, the
  share doesn't support them.
- **SMB 3.1.1.** The stack asks for `vers=3.1.1`, which TrueNAS, Windows
  and current Samba speak. If the container won't start because the mount
  is refused, try `vers=3.0` in the `o:` line.
- **A password with a comma** can't go in Docker's mount options. Change
  the password, or mount the share on the host yourself (below).
- **"operation not permitted"** when Docker mounts the share, while
  `sudo mount -t cifs` works on the host: this Docker isn't allowed to
  mount (the snap's confinement, rootless Docker). Mount it on the host
  yourself (below).

### Mounting the share on the host instead

Mount the share once on the host running Docker, then give the container
the folder with [`Docker/compose.yml`](../Docker/compose.yml):

    sudo apt install cifs-utils     # if mount -t cifs is unknown
    sudo mkdir -p /mnt/games
    printf 'username=gog\npassword=secret\n' | sudo tee /root/.smb-nas >/dev/null
    sudo chmod 600 /root/.smb-nas
    echo '//192.168.1.20/Games /mnt/games cifs credentials=/root/.smb-nas,vers=3.1.1,uid=10001,gid=10001,file_mode=0644,dir_mode=0755,_netdev,nofail 0 0' \
      | sudo tee -a /etc/fstab
    sudo systemctl daemon-reload && sudo mount /mnt/games && ls /mnt/games

Then the stack's `GM_LIBRARY_PATH` is the folder in it: `/mnt/games/GOG`.
`_netdev` waits for the network at boot, and `nofail` lets the host boot
without the NAS.
- **Allowing changes** records the folder's identity, its device and
  index numbers. A remount normally gives back the same ones. If the app
  ever says the folder changed after a host reboot, check that it is the
  right share and allow changes again.

## Settings

Each is a command-line option (`-Port 8080`) or a `GM_` environment
variable (`GM_PORT=8080`).

| Setting | Default | What |
|---|---|---|
| `GM_LIBRARY` | `/library` (image) | the installers folder, Galaxy's layout: a folder per game |
| `GM_WRITABLE` | `NO` | changes in it allowed from the start |
| `GM_DATA` | `/data` (image) | the GOG token, `actions.log` (every change made in the folder), a SQLite store |
| `GM_STORE_TYPE` | `SQLite` | or `PostgreSQL`, `MySQL`, `MariaDB` |
| `GM_STORE_URL` | `/data/GOGManager.sqlite` | a file, or the database's URL: `postgresql://user:password@host/gog` |
| `GM_PORT` | `8080` | |
| `GM_SERVICE_ROOT` | `http://<host>:<port>/odata/` | the public address, behind a proxy |
| `GM_JWT_ISSUER`, `GM_JWT_AUDIENCE`, `GM_ALLOW_ANONYMOUS` | | signing in to the server (below) |

How often to sync, how many downloads at once, and which files the views
take are the app's Preferences, kept in the store.

On PostgreSQL:

    docker run -d -p 8080:8080 -v gogmanager:/data -v /path/to/installers:/library \
      -e GM_STORE_TYPE=PostgreSQL -e GM_STORE_URL=postgresql://gog:secret@db/gog \
      ghcr.io/ashalkhakov/gogmanager-server

The GOG token stays in `GM_DATA` even then, never in the database.

## Without Docker

The AppImage carries the server and the command line:

    ./GOGManager-*.AppImage --server -Library ~/GOG -Data ~/.local/share/gogmanager-server -Port 8080
    ./GOGManager-*.AppImage --cli status ~/GOG

On macOS they are inside the app (`GOGManager.app/Contents/Helpers/gogmanager-server`),
on Windows in the installer's runtime beside the app.

## Signing in with Keycloak (or another OpenID Connect provider)

Without a sign-in set, anyone who reaches the server can control it: keep
it on your own network then. To require one, as LogBook does:

1. In the realm, add a client with Client ID `gogmanager`: public (no
   client authentication), with **OAuth 2.0 Device Authorization Grant**
   on. The app signs in with a code entered in a browser, so it needs no
   redirect URI.
2. Run the server with the realm as its issuer, refusing anyone else:

       -e GM_JWT_ISSUER=https://id.example.com/realms/<realm> -e GM_ALLOW_ANONYMOUS=NO

   `$metadata` stays readable without signing in, so the app can find out
   where to sign in.
3. To check that the tokens are meant for GOGManager (recommended), give
   `GM_JWT_AUDIENCE=gogmanager` **and** make Keycloak put `gogmanager` in
   them: Keycloak leaves a client out of its own tokens' audience. In
   Clients → `gogmanager` → Client scopes → `gogmanager-dedicated` → Add
   mapper → By configuration → **Audience**: Included Client Audience
   `gogmanager`, **Add to access token: ON** (the server reads only the
   access token; check it is on before saving). Without the mapper the server
   refuses every token (401, "The token is not for this service"; the
   server's log says `auth_failure=audience`), and the app shows the
   server can't be read. To check it, Client scopes → Evaluate, pick a
   user: the generated access token's `aud` must have `gogmanager`. An
   app signed in before the fix keeps its old token until it expires (5
   minutes by Keycloak's default), or until it is reopened.

## The operations

What the app does goes through the server's OData actions (`POST
/odata/<Name>`, a JSON body of the parameters): `SignIn(Address)`,
`SignOut()`, `Sync(Force, Names)`, `Scan()`, `Download(View, Games)`,
`DownloadSets(Sets, AnyFile, Adopt)`, `Verify(Files)`, `PauseAll(Paused)`,
`PauseItem(Item, Paused)`, `RemoveItem(Item)`, `RetryItem(Item)`,
`ClearDone()`, `AllowChanges(Allow)`, `ConfirmFolder(Folder, Game)`,
`ForgetFolder(Folder)`, `Ignore(Key, Ignored)`, `Recycle(Paths, Delete,
OnlyCopy, Run)`, `Reorganize(Run)`, `ReportInstalls(Machine, Name, Os,
Installs)`; and functions `Status()`, `SignInAddress()`. The library, the
views, the queue and each machine's installs are its entity sets (`Games`,
`GameFiles`, `FileSets`, `QueueItems`, `Activities`, `Installs`, …): see
`$metadata`. `Server/GMServer.m` describes each.

## Installing games from the server

The app installs a game on the machine it runs on from the installers the
server keeps: it fetches each file with `GET /files/<id>` (a `GameFiles`
id), signed in as for OData, and checks it against GOG's MD5. A file
that is not in the installers folder, whole, is a 404. Each machine then
reports what is installed there (`ReportInstalls`), which replaces that
machine's `Installs`, so every machine shows where a game is installed.
Behind a reverse proxy, `/files/` must be passed through as `/odata/`
is.
