#!/usr/bin/env python3
# gogmanager-server run against the fake GOG (GM_FAKE_GOG, Tests/fake-gog.py)
# and driven over HTTP as the desktop app drives it: signed in to GOG, a
# sync, the views read, downloads queued and watched, the settings
# changed, the queue's controls.
#
#   Tests/with-fake-gog.sh python3 Tests/serve-check.py obj/gogmanager-server
#
# This is free and unencumbered software released into the public domain.
import json, os, shutil, socket, subprocess, sys, tempfile, time, urllib.error, urllib.parse, urllib.request

server = sys.argv[1]
failures = []


def check(cond, what):
    if not cond:
        failures.append(what)
        print('FAIL: ' + what, file=sys.stderr)


def free_port():
    s = socket.socket()
    s.bind(('127.0.0.1', 0))
    port = s.getsockname()[1]
    s.close()
    return port


def call(method, path, body=None):
    data = json.dumps(body).encode() if body is not None else None
    headers = {'Accept': 'application/json'}
    if data is not None:
        headers['Content-Type'] = 'application/json'
    req = urllib.request.Request(ROOT + urllib.parse.quote(path, safe="/?$=&'(),:"), data=data, method=method, headers=headers)
    try:
        with urllib.request.urlopen(req, timeout=60) as r:
            text = r.read().decode()
            return r.status, (json.loads(text) if text else None)
    except urllib.error.HTTPError as e:
        text = e.read().decode()
        try:
            return e.code, json.loads(text)
        except ValueError:
            return e.code, text


def get(path):
    status, body = call('GET', path)
    if status != 200:
        raise RuntimeError('GET %s: %s %s' % (path, status, body))
    return body


def wait(cond, what, timeout=120):
    until = time.time() + timeout
    while time.time() < until:
        if cond():
            return True
        time.sleep(0.3)
    check(False, 'timed out waiting for ' + what)
    return False


work = tempfile.mkdtemp(prefix='gm-serve-')
# GM_CHECK_LIBRARY_DIR: where to make the installers folder (an SMB share,
# say), the store staying in TMPDIR
library = tempfile.mkdtemp(prefix='gm-serve-library-', dir=os.environ.get('GM_CHECK_LIBRARY_DIR'))
data = os.path.join(work, 'data')
port = free_port()
ROOT = 'http://127.0.0.1:%d/odata/' % port
log = open(os.path.join(work, 'server.log'), 'w')
proc = subprocess.Popen([server, '-Library', library, '-Data', data, '-Port', str(port), '-Localhost', 'YES'],
                        stdout=log, stderr=subprocess.STDOUT)
try:
    def up():
        try:
            return call('GET', '')[0] == 200
        except OSError:
            return False
    if not wait(up, 'the server to start', 30):
        raise SystemExit(1)

    # $metadata names the operations
    meta = urllib.request.urlopen(ROOT + '$metadata', timeout=30).read().decode()
    for op in ['SignIn', 'Sync', 'Download', 'PauseAll', 'AllowChanges', 'Status']:
        check('Name="%s"' % op in meta, '$metadata declares ' + op)

    status, body = call('POST', 'Sync', {'Force': False, 'Names': False})
    check(status == 400, 'a sync before signing in is refused: %s %s' % (status, body))
    status, body = call('POST', 'SignIn', {'Address': 'https://embed.gog.com/on_login_success?origin=client&code=nope'})
    check(status == 400, 'a wrong code is refused: %s' % status)
    status, body = call('POST', 'SignIn', {'Address': 'https://embed.gog.com/on_login_success?origin=client&code=fake-login-code'})
    check(status == 200 and body and body.get('value') == '42', 'signed in: %s %s' % (status, body))
    accounts = get('Accounts')['value']
    check(accounts and accounts[0]['SignedIn'], 'the account says signed in: %s' % accounts)
    check(os.path.exists(os.path.join(data, 'token.json')), 'the token kept in Data')
    check('fake-access-token' not in json.dumps(get('Accounts')), 'the token never served')

    status, body = call('POST', 'Sync', {'Force': False, 'Names': False})
    check(status in (200, 204), 'a sync started: %s %s' % (status, body))
    wait(lambda: get('Status()')['value'].get('Busy') is False and get("Activities?$filter=Kind eq 'sync'")['value'], 'the sync')
    acts = get("Activities?$filter=Kind eq 'sync'")['value']
    check(acts and acts[0]['State'] == 1, 'the sync went well: %s' % (acts and acts[0]['Report']))
    games = get('Games?$orderby=Title')['value']
    check(len(games) == 5, '%d games' % len(games))
    libs = get('Libraries')['value']
    check(libs and libs[0]['Root'] == library, 'the library folder: %s' % libs)
    check(libs and libs[0]['CountMissing'] == 4, 'four games missing files (the fifth has none GOG serves): %s' % (libs and libs[0]))

    # Read-only until allowed
    status, body = call('POST', 'Download', {'View': 'missing', 'Games': []})
    check(status == 200, 'queued: %s %s' % (status, body))
    wait(lambda: all(i['State'] in (6, 8, 9) for i in get('QueueItems')['value']), 'the queue to stop', 60)
    items = get('QueueItems')['value']
    check(items and all(i['State'] in (8, 9) for i in items), 'refused while read-only: %s' % [(i['Title'], i['State'], i.get('Why')) for i in items])
    status, body = call('POST', 'AllowChanges', {'Allow': True})
    check(status in (200, 204), 'changes allowed: %s %s' % (status, body))
    for i in items:
        call('POST', 'RetryItem', {'Item': i['ItemID']})
    wait(lambda: get('QueueItems')['value'] and all(i['State'] == 6 for i in get('QueueItems')['value']), 'the downloads')
    items = get('QueueItems')['value']
    check(all(i['State'] == 6 for i in items), 'every item done: %s' % [(i['Title'], i['State'], i.get('Why')) for i in items])
    check(os.path.exists(os.path.join(library, 'kestrel_run', 'setup_kestrel_run_night_shift_1.0.exe')), 'the DLC in its game folder')
    wait(lambda: get('Libraries')['value'][0]['CountMissing'] == 0 and get('Libraries')['value'][0]['CountUpdates'] == 0,
         'the rescan after the downloads', 30)
    for g in get('Games?$filter=Category ne 1 and Category ne 0&$expand=Products($expand=Files)')['value']:
        for p in g['Products']:
            for f in p['Files']:
                if f['Wanted'] and f['Category'] not in (0, 1):
                    print('not OK: %s %s cat %s status %s size %s/%s' % (g['Title'], f['Filename'], f['Category'], f['LocalStatus'],
                                                                       f['LocalSize'], f['Bytes']), file=sys.stderr)
    lib = get('Libraries')['value'][0]
    check(lib['CountMissing'] == 0 and lib['CountDownloaded'] == 4, 'nothing missing, four downloaded: %s' % lib)

    # The settings, changed by the app: the view follows
    settings = get('SettingsSet')['value'][0]
    status, _ = call('PATCH', "SettingsSet('%s')" % settings['Id'], {'OsLinux': True})
    check(status in (200, 204), 'settings changed: %s' % status)
    # Ashen Reach's Linux installer now wanted: unresolved until a sync
    def linux_wanted():
        files = get("GameFiles?$filter=Os eq 'linux'")['value']
        return files and files[0]['Wanted'] and files[0]['Category'] == 7
    wait(linux_wanted, 'the view to follow the settings', 30)

    # A folder kept by hand reorganized into game folders: a file GOG
    # lists loose at the top (taken back out of its folder); a folder of
    # one game's files, one listed, an older version and a note of yours
    # (all go, the folder removed); a copy of a name already planned; a
    # file no game lists, and a hidden one, left
    kestrel = os.path.join(library, 'kestrel_run')
    mine = os.path.join(library, 'Kestrel Run (old)')
    dupes = os.path.join(library, 'Dupes')
    titled = os.path.join(library, 'Kestrel-Run')  # its title spelled, nothing in it GOG lists
    os.makedirs(mine)
    os.makedirs(dupes)
    os.makedirs(os.path.join(titled, 'tools'))
    os.rename(os.path.join(kestrel, 'setup_kestrel_run_1.0.exe'), os.path.join(library, 'setup_kestrel_run_1.0.exe'))
    os.rename(os.path.join(kestrel, 'setup_kestrel_run_night_shift_1.0.exe'), os.path.join(mine, 'setup_kestrel_run_night_shift_1.0.exe'))
    for path in [os.path.join(mine, 'setup_kestrel_run_0.9_(100).exe'), os.path.join(mine, 'notes.txt'),
                 os.path.join(dupes, 'setup_kestrel_run_1.0.exe'), os.path.join(library, 'readme.txt'), os.path.join(library, '.hidden'),
                 os.path.join(titled, 'setup_kestrel_run_1.0_(russian).exe'), os.path.join(titled, 'tools', 'wrapper.dll')]:
        with open(path, 'wb') as f:
            f.write(b'mine')
    def reorganize(run):
        for _ in range(60):  # a rescan the settings asked for may be running
            status, body = call('POST', 'Reorganize', {'Run': run})
            if status == 200:
                return {f['Path']: f for f in body['value']}
            time.sleep(0.5)
        check(False, 'Reorganize refused: %s %s' % (status, body))
        return {}
    plan = reorganize(False)
    want = {'setup_kestrel_run_1.0.exe': ('listed', True), 'readme.txt': ("no game's", False), '.hidden': ('left alone', False),
            'Kestrel Run (old)/setup_kestrel_run_night_shift_1.0.exe': ('listed', True),
            'Kestrel Run (old)/setup_kestrel_run_0.9_(100).exe': ('with its folder', True),
            'Kestrel Run (old)/notes.txt': ('with its folder', True),
            'Dupes/setup_kestrel_run_1.0.exe': ("already in the game's folder", False),
            'Kestrel-Run/setup_kestrel_run_1.0_(russian).exe': ('with its folder', True),
            'Kestrel-Run/tools': ('with its folder', True)}
    for name, (st, moves) in want.items():
        f = plan.get(name)
        check(f and f['Status'] == st and f['Moves'] == moves and (not moves or f['Folder'] == 'kestrel_run'),
              'the plan has %s %s: %s' % (name, st, f))
    check(os.path.exists(os.path.join(library, 'setup_kestrel_run_1.0.exe')), 'planning moves nothing')
    plan = reorganize(True)
    check(all(plan.get(n, {}).get('Done') for n, (st, moves) in want.items() if moves), 'the moves made: %s' % plan)
    check(all(os.path.exists(os.path.join(kestrel, n)) for n in ['setup_kestrel_run_1.0.exe', 'setup_kestrel_run_night_shift_1.0.exe',
                                                               'setup_kestrel_run_0.9_(100).exe', 'notes.txt', 'setup_kestrel_run_1.0_(russian).exe',
                                                               'tools/wrapper.dll']), 'into the game folder')
    check(not os.path.exists(mine) and not os.path.exists(titled), 'the emptied folders removed')
    check(all(os.path.exists(p) for p in [os.path.join(dupes, 'setup_kestrel_run_1.0.exe'), os.path.join(library, 'readme.txt'),
                                          os.path.join(library, '.hidden')]), 'the rest left where they were')
    acts = get("Activities?$filter=Kind eq 'reorganize'")['value']
    check(any('moved 6 files' in (a['Report'] or '') for a in acts), 'reported: %s' % [a['Report'] for a in acts])
    with open(os.path.join(data, 'actions.log')) as f:
        moves = [json.loads(l) for l in f if '"sort"' in l]
    check(sum(r.get('op') == 'sort' and r.get('state') == 'begin' for r in moves) == 6, 'each move logged: %s' % moves)
    wait(lambda: get('Libraries')['value'][0]['CountDownloaded'] == 4, 'Kestrel Run downloaded again after the rescan', 30)

    # The installers sent to an installing app, and its installs recorded
    base = ROOT[:-len('odata/')]
    files = get("GameFiles?$filter=LocalStatus eq 1 and Filename eq 'setup_kestrel_run_1.0.exe'")['value']
    check(len(files) == 1, 'Kestrel Run\'s installer listed: %s' % files)
    if files:
        with urllib.request.urlopen(base + 'files/' + urllib.parse.quote(files[0]['Id']), timeout=30) as r:
            sent = r.read()
        with open(os.path.join(kestrel, 'setup_kestrel_run_1.0.exe'), 'rb') as f:
            check(sent == f.read(), 'the installer sent whole')
    try:
        urllib.request.urlopen(base + 'files/nope', timeout=30)
        check(False, 'an unknown file sent')
    except urllib.error.HTTPError as e:
        check(e.code == 404, 'an unknown file a 404: %s' % e.code)
    record = {'id': 1003, 'name': 'Kestrel Run', 'path': 'C:/GOG Games/Kestrel Run', 'version': '1.0', 'language': 'english',
              'date': '2026-12-08 10:00:00', 'origin': 'offline', 'present': True}
    status, body = call('POST', 'ReportInstalls', {'Machine': 'm1', 'Name': 'Desk', 'Os': 'windows', 'Installs': [record, dict(record, id=1)]})
    check(status in (200, 204), 'installs reported: %s %s' % (status, body))
    status, body = call('POST', 'ReportInstalls', {'Machine': 'm1', 'Name': 'Desk', 'Os': 'windows', 'Installs': [record]})
    installs = get('Installs')['value']
    check(len(installs) == 1 and installs[0]['MachineName'] == 'Desk' and installs[0]['Present'] and installs[0]['GogID'] == 1003,
          'a machine\'s installs replaced: %s' % installs)
    check(call('POST', 'ReportInstalls', {'Machine': '', 'Name': '', 'Os': '', 'Installs': []})[0] == 400, 'no machine refused')

    check(call('POST', 'ClearDone', {})[1].get('value') == len(items), 'cleared the finished')
    check(call('POST', 'PauseAll', {'Paused': True})[0] in (200, 204) and get('Status()')['value']['Paused'] is True, 'paused')
finally:
    proc.terminate()
    try:
        proc.wait(10)
    except subprocess.TimeoutExpired:
        proc.kill()
    log.close()
    if failures:
        print(open(os.path.join(work, 'server.log')).read()[-4000:], file=sys.stderr)
    shutil.rmtree(work, ignore_errors=True)
    shutil.rmtree(library, ignore_errors=True)

print('serve-check: %s' % ('%d failed' % len(failures) if failures else 'all passed'))
sys.exit(1 if failures else 0)
