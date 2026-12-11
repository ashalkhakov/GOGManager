#!/usr/bin/env python3
# A fake GOG for the checks: the API (embed.gog.com, api.gog.com), the
# sign-in (auth.gog.com) and a CDN, over plain HTTP on 127.0.0.1, every
# URL https://<host>/<path> served at http://127.0.0.1:<port>/<host>/<path>
# (GOGManager asks it so when GM_FAKE_GOG names it: Core/GMHTTP.h).
#
#   Tests/fake-gog.py [--port N] [--host ADDRESS] [--library FILE]
#
# It prints "port N" once listening. Its library is Tests/fake-library.json
# unless another is named: games, their files and DLCs, each file's bytes
# made from its seed (so their MD5s and chunks are known), or read from the
# file its "file" names (a real installer, its size taken from it), as
# GOG answers for them: the listing 100 a page, gameDetails, the owned ids, v2/games,
# the icons' addresses and the icons (one-colour PNGs); a manualUrl redirects (with the token only) to the CDN, which
# answers HEAD, ranged GETs (206, ETag the MD5 as Fastly's, If-Range
# ignored as GOG's), and the checksum XML beside an installer.
#
# Changed while it runs, by POST /_control with a JSON body:
#   {"reissue": "<filename>", "seed": N}   the file's bytes made anew (same name)
#   {"flag": <game id>}                    GOG's "updated" flag on a game
#   {"add": {...game...}}                  a game bought
#   {"fail": "<path part>", "status": N, "times": K}  the next K requests
#                                          whose path holds it answered N
#   {"expire": true}                       the access token refused (401)
#   {"listing": "html"|"untotalled", "times": K}  the next K listing pages
#                                          an error page (200, not JSON), or
#                                          without their totalPages
#   {"stall": "<filename>", "after": N}    its downloads send N bytes, then
#                                          wait (a transfer stopped midway)
#   {"release": "<filename>"}              the stalled downloads go on
#                                          (counted: "stalled" once one
#                                          waits; "from <filename>" where
#                                          its last ranged download began)
# GET /_control gives the requests counted, by kind.
#
# This is free and unencumbered software released into the public domain.
import argparse, hashlib, json, os, struct, sys, threading, time, urllib.parse, zlib
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

CHUNK = 10 << 20
ACCESS = 'fake-access-token'
REFRESH = 'fake-refresh-token'
CODE = 'fake-login-code'


def png(seed, side=32):
    """A side x side PNG of one colour made from seed: a game's icon."""
    def chunk(kind, data):
        return struct.pack('>I', len(data)) + kind + data + struct.pack('>I', zlib.crc32(kind + data) & 0xffffffff)
    rgb = bytes(((seed * 53) & 0xff, (seed * 97) & 0xff, (seed * 151) & 0xff))
    rows = b''.join(b'\0' + rgb * side for _ in range(side))
    return (b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('>IIBBBBB', side, side, 8, 2, 0, 0, 0)) +
            chunk(b'IDAT', zlib.compress(rows)) + chunk(b'IEND', b''))


def content(seed, size):
    block = bytes((seed * 7 + i * 31) & 0xff for i in range(4096))
    whole, rest = divmod(size, len(block))
    return block * whole + block[:rest]


class Library:
    def __init__(self, path):
        with open(path) as f:
            data = json.load(f)
        self.lock = threading.Lock()
        self.games = data['games']
        self.owned_extra = data.get('ownedExtra', [])  # owned ids that are not listed games (DLCs, packs)
        self.requires = {str(k): v for k, v in data.get('requires', {}).items()}
        self.fails = []
        self.stalls = {}  # filename -> [bytes sent before waiting, threading.Event released]
        self.expired = False
        self.badlisting = None
        self.counts = {}
        self.files = {}
        self.index()

    def index(self):
        self.files = {}
        for g in self.games:
            for f in self.all_files(g):
                self.files[f['manualUrl']] = f
                f.setdefault('seed', 1)
                if 'file' in f:
                    with open(f['file'], 'rb') as h:
                        f['_bytes'] = h.read()
                    f['bytes'] = len(f['_bytes'])
                else:
                    f['_bytes'] = content(f['seed'], f['bytes'])

    def all_files(self, g):
        out = list(g.get('files', []))
        for d in g.get('dlcs', []):
            out += d.get('files', [])
        return out

    def by_filename(self, name):
        for f in self.files.values():
            if f['filename'] == name:
                return f
        return None


def md5(b):
    return hashlib.md5(b).hexdigest()


def checksum_xml(f):
    b = f['_bytes']
    n = (len(b) + CHUNK - 1) // CHUNK
    out = ['<file name="%s" available="1" notavailablemsg="" md5="%s" chunks="%d" timestamp="%s" total_size="%d">'
           % (f['filename'], md5(b), n, f.get('built', '2024-01-01 00:00:00'), len(b))]
    for i in range(n):
        lo, hi = i * CHUNK, min(len(b), (i + 1) * CHUNK) - 1
        out.append('\t<chunk id="%d" from="%d" to="%d" method="md5">%s</chunk>' % (i, lo, hi, md5(b[lo:hi + 1])))
    out.append('</file>')
    return '\n'.join(out).encode()


def human(size):
    return '%d MB' % max(1, round(size / 1e6))


def details_of(lib, files, dlcs):
    langs = {}
    extras = []
    for f in files:
        if f.get('extra'):
            extras.append({'manualUrl': f['manualUrl'], 'name': f['name'], 'type': f.get('type', 'bonus'), 'size': human(f['bytes'])})
            continue
        byos = langs.setdefault(f.get('lang', 'English'), {})
        byos.setdefault(f['os'], []).append({'manualUrl': f['manualUrl'], 'name': f['name'], 'version': f.get('version', '1.0'),
                                             'date': '', 'size': human(f['bytes'])})
    return {'downloads': [[l, o] for l, o in langs.items()], 'extras': extras,
            'dlcs': [dict(details_of(lib, d.get('files', []), []), title=d['title']) for d in dlcs]}


class Handler(BaseHTTPRequestHandler):
    protocol_version = 'HTTP/1.1'

    def log_message(self, *args):
        pass

    def answer(self, status, body=b'', ctype='application/json', headers=None, head=False):
        if isinstance(body, (dict, list)):
            body = json.dumps(body).encode()
        self.send_response(status)
        self.send_header('Content-Type', ctype)
        self.send_header('Content-Length', str(len(body)))
        for k, v in (headers or {}).items():
            self.send_header(k, v)
        self.end_headers()
        if not head:
            self.wfile.write(body)

    def stalled(self, status, body, headers, at, stall):
        """The body to `after` (from `at` in the file), then nothing until
        released: a transfer the client stops midway."""
        after, released = stall
        cut = max(0, min(len(body), after - at))
        if cut == len(body):  # all of it before the stall: answered as usual
            return self.answer(status, body, 'application/octet-stream', headers)
        self.send_response(status)
        self.send_header('Content-Type', 'application/octet-stream')
        self.send_header('Content-Length', str(len(body)))
        self.send_header('Connection', 'close')  # held: never reused for another request
        for k, v in headers.items():
            self.send_header(k, v)
        self.end_headers()
        self.close_connection = True
        try:
            self.wfile.write(body[:cut])
            self.wfile.flush()
            self.count('stalled')
            released.wait(120)
            self.wfile.write(body[cut:])
        except (BrokenPipeError, ConnectionResetError):
            pass

    def count(self, kind):
        with LIB.lock:
            LIB.counts[kind] = LIB.counts.get(kind, 0) + 1

    def failing(self, path):
        with LIB.lock:
            for f in LIB.fails:
                if f['times'] > 0 and f['fail'] in path:
                    f['times'] -= 1
                    return f['status']
        return None

    def do_POST(self):
        if self.path == '/_control':
            n = int(self.headers.get('Content-Length', 0))
            c = json.loads(self.rfile.read(n) or b'{}')
            with LIB.lock:
                if 'reissue' in c:
                    f = LIB.by_filename(c['reissue'])
                    f['seed'] = c.get('seed', f['seed'] + 1)
                    if 'bytes' in c:
                        f['bytes'] = c['bytes']
                    f['_bytes'] = content(f['seed'], f['bytes'])
                if 'flag' in c:
                    for g in LIB.games:
                        if g['id'] == c['flag']:
                            g['updates'] = 1
                if 'add' in c:
                    LIB.games.append(c['add'])
                    LIB.games.sort(key=lambda g: g['title'])
                    LIB.index()
                if 'fail' in c:
                    LIB.fails.append({'fail': c['fail'], 'status': c.get('status', 500), 'times': c.get('times', 1)})
                if 'expire' in c:
                    LIB.expired = c['expire']
                if 'listing' in c:
                    LIB.badlisting = [c['listing'], c.get('times', 1)]
                if 'stall' in c:
                    LIB.stalls[c['stall']] = [c.get('after', 0), threading.Event()]
                if 'release' in c and c['release'] in LIB.stalls:
                    LIB.stalls.pop(c['release'])[1].set()
            return self.answer(200, {'ok': True})
        return self.answer(404)

    def do_HEAD(self):
        self.serve(head=True)

    def do_GET(self):
        if self.path == '/_control':
            with LIB.lock:
                return self.answer(200, LIB.counts)
        self.serve(head=False)

    def authorized(self):
        return self.headers.get('Authorization') == 'Bearer ' + ACCESS and not LIB.expired

    def serve(self, head):
        u = urllib.parse.urlsplit(self.path)
        parts = u.path.lstrip('/').split('/', 1)
        host, path = parts[0], '/' + (parts[1] if len(parts) > 1 else '')
        q = urllib.parse.parse_qs(u.query)
        failed = self.failing(u.path)
        if failed:
            return self.answer(failed, {'error': 'injected'}, head=head)
        if host == 'auth.gog.com' and path == '/token':
            self.count('token')
            grant = q.get('grant_type', [''])[0]
            ok = (grant == 'authorization_code' and q.get('code', [''])[0] == CODE) or \
                 (grant == 'refresh_token' and q.get('refresh_token', [''])[0] == REFRESH)
            if not ok:
                return self.answer(400, {'error': 'invalid_grant'})
            LIB.expired = False
            return self.answer(200, {'access_token': ACCESS, 'refresh_token': REFRESH, 'user_id': '42', 'expires_in': 3600})
        if host == 'embed.gog.com':
            if not self.authorized():
                return self.answer(401, {'error': 'unauthorized'})
            if path == '/account/getFilteredProducts':
                self.count('listing')
                page = int(q.get('page', ['1'])[0])
                with LIB.lock:
                    games = sorted(LIB.games, key=lambda g: g['title'])
                pages = max(1, (len(games) + 99) // 100)
                products = [{'id': g['id'], 'title': g['title'], 'slug': g['slug'], 'url': '/en/game/' + g['slug'],
                             'image': '//images.gog.test/' + g['slug'], 'updates': g.get('updates', 0),
                             'isHidden': g.get('hidden', False), 'worksOn': {}, 'dlcCount': 0}
                            for g in games[(page - 1) * 100:page * 100]]
                with LIB.lock:
                    bad = LIB.badlisting
                    if bad and bad[1] > 0:
                        bad[1] -= 1
                        if bad[0] == 'html':
                            return self.answer(200, b'<html>Service unavailable</html>', ctype='text/html')
                        return self.answer(200, {'page': page, 'products': products})
                return self.answer(200, {'totalPages': pages, 'page': page, 'products': products})
            if path.startswith('/account/gameDetails/'):
                self.count('details')
                gid = int(path.rsplit('/', 1)[1].split('.')[0])
                with LIB.lock:
                    for g in LIB.games:
                        if g['id'] == gid:
                            g['updates'] = 0  # fetching the details clears GOG's flag
                            return self.answer(200, details_of(LIB, g.get('files', []), g.get('dlcs', [])))
                return self.answer(404)
            if path == '/user/data/games':
                self.count('owned')
                with LIB.lock:
                    ids = [g['id'] for g in LIB.games] + LIB.owned_extra
                return self.answer(200, {'owned': ids})
            if path.startswith('/downloads/'):
                self.count('manualUrl')
                f = LIB.files.get(path)
                if not f or f.get('gone'):
                    return self.answer(404)
                cdn = 'https://cdn.gog.test/secure/%s/%s?sig=%d' % (path.split('/')[2], urllib.parse.quote(f['filename']), int(time.time()))
                return self.answer(302, headers={'Location': cdn})
            return self.answer(404)
        if host == 'api.gog.com':
            if path.startswith('/v2/games/'):
                self.count('v2')
                gid = path.rsplit('/', 1)[1]
                if gid in LIB.requires:
                    return self.answer(200, {'_links': {'requiresGames': [{'href': 'https://api.gog.com/v2/games/%d?locale=en-US' % r}
                                                                          for r in LIB.requires[gid]]}})
                return self.answer(404)
            if path == '/products':
                self.count('icons')
                ids = [int(i) for i in q.get('ids', [''])[0].split(',') if i]
                return self.answer(200, [{'id': i, 'images': {'icon': '//images-1.gog-statics.com/icon-%d.png' % i}} for i in ids])
            return self.answer(404)
        if host == 'images-1.gog-statics.com' and path.startswith('/icon-') and path.endswith('.png'):
            self.count('icon')
            return self.answer(200, png(int(path[6:-4])), ctype='image/png', head=head)
        if host == 'cdn.gog.test':
            name = urllib.parse.unquote(path.rsplit('/', 1)[1])
            xml = name.endswith('.xml')
            if xml:
                name = name[:-4]
            f = LIB.by_filename(name)
            if not f:
                return self.answer(404)
            if xml:
                self.count('xml')
                if f.get('extra') or f.get('noxml'):
                    return self.answer(404)
                return self.answer(200, checksum_xml(f), 'application/xml', head=head)
            b = f['_bytes']
            tag = '"%s"' % md5(b)
            rng = self.headers.get('Range')
            if head:
                self.count('head')
                return self.answer(200, b, 'application/octet-stream', {'ETag': tag, 'Accept-Ranges': 'bytes'}, head=True)
            self.count('get')
            if rng and rng.startswith('bytes='):
                lo, _, hi = rng[6:].partition('-')
                lo = int(lo)
                hi = int(hi) if hi else len(b) - 1
                if lo >= len(b):
                    return self.answer(416, b'', 'application/octet-stream', {'Content-Range': 'bytes */%d' % len(b)})
                hi = min(hi, len(b) - 1)
                with LIB.lock:
                    LIB.counts['from ' + f['filename']] = lo  # where its last ranged download began
                stall = LIB.stalls.get(f['filename'])
                if stall and lo < stall[0]:
                    return self.stalled(206, b[lo:hi + 1], {'ETag': tag, 'Content-Range': 'bytes %d-%d/%d' % (lo, hi, len(b))}, lo, stall)
                return self.answer(206, b[lo:hi + 1], 'application/octet-stream',
                                   {'ETag': tag, 'Content-Range': 'bytes %d-%d/%d' % (lo, hi, len(b))})
            with LIB.lock:
                LIB.counts['from ' + f['filename']] = 0
            stall = LIB.stalls.get(f['filename'])
            if stall:
                return self.stalled(200, b, {'ETag': tag}, 0, stall)
            return self.answer(200, b, 'application/octet-stream', {'ETag': tag})
        return self.answer(404)


if __name__ == '__main__':
    ap = argparse.ArgumentParser()
    ap.add_argument('--port', type=int, default=0)
    ap.add_argument('--host', default='127.0.0.1')  # 0.0.0.0 for other containers
    ap.add_argument('--library', default=os.path.join(os.path.dirname(os.path.abspath(__file__)), 'fake-library.json'))
    args = ap.parse_args()
    LIB = Library(args.library)
    # The sync's eight requests at once and the downloads' connections come
    # in a burst; Windows refuses a connection outright when the listen
    # queue (socketserver's 5) is full.
    ThreadingHTTPServer.request_queue_size = 128
    server = ThreadingHTTPServer((args.host, args.port), Handler)
    print('port %d' % server.server_address[1], flush=True)
    server.serve_forever()
