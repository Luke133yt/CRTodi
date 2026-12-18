"""Local HTTP API used by the Flutter app (127.0.0.1 only, token protected)."""

import json
import os
import re
import sys
import tempfile
import threading
import urllib.parse
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

import _ctx
import _settings
from . import VERSION, util
from .addons import AddonStore
from .repos import RepoStore
from .runner import HOST_LOG, Runner


class Host(object):
    def __init__(self, data_dir, shim_dir, token, demo_dir=None):
        self.data_dir = data_dir
        self.token = token
        os.makedirs(data_dir, exist_ok=True)
        for sub in ('userdata', 'temp'):
            os.makedirs(os.path.join(data_dir, sub), exist_ok=True)
        _ctx.data_dir = data_dir
        self.store = AddonStore(os.path.join(data_dir, 'addons'))
        _ctx.store = self.store
        self.repos = RepoStore(data_dir, self.store)
        _ctx.installer = self.repos.install
        self.runner = Runner(self.store, shim_dir)
        self.demo_dir = demo_dir
        self._seed_demo()

    def _seed_demo(self):
        marker = os.path.join(self.data_dir, '.demo_seeded')
        if self.demo_dir and not os.path.exists(marker) and os.path.isdir(self.demo_dir):
            for name in os.listdir(self.demo_dir):
                p = os.path.join(self.demo_dir, name)
                if os.path.isfile(os.path.join(p, 'addon.xml')):
                    try:
                        self.store.install_dir(p)
                    except Exception:
                        pass
            with open(marker, 'w') as f:
                f.write('1')

    # ------------------------------------------------------------ routes
    def handle(self, method, path, query, body):
        parts = [urllib.parse.unquote(p) for p in path.strip('/').split('/') if p]
        if method == 'GET' and parts == ['ping']:
            return {'ok': True, 'version': VERSION, 'python': sys.version.split()[0],
                    'platform': sys.platform}
        if parts[:1] == ['addons']:
            return self._addons(method, parts[1:], query, body)
        if parts[:1] == ['repos']:
            return self._repos(method, parts[1:], query, body)
        if method == 'POST' and parts == ['plugin', 'open']:
            s = self.runner.start(body['url'])
            return {'session': s.id}
        if parts[:1] == ['session'] and len(parts) == 3:
            s = self.runner.get(parts[1])
            if s is None:
                return {'state': 'done', 'result': {'type': 'error', 'code': 'no_session',
                                                    'message': 'Session expired'}}
            if parts[2] == 'poll':
                s.wait(min(float(query.get('wait', ['20'])[0]), 30))
                return s.snapshot()
            if parts[2] == 'answer' and method == 'POST':
                return {'ok': s.answer(body.get('dialog_id'), body.get('value'))}
            if parts[2] == 'cancel' and method == 'POST':
                s.cancel()
                return {'ok': True}
        if method == 'GET' and parts == ['log']:
            return {'lines': list(HOST_LOG)[-300:]}
        raise KeyError(path)

    def _addons(self, method, parts, query, body):
        if method == 'GET' and not parts:
            kind = query.get('type', ['all'])[0]
            return {'addons': self.store.list(kind)}
        if method == 'POST' and parts == ['install_zip']:
            path = body.get('path')
            tmp = None
            if not path and body.get('url'):
                tmp = os.path.join(tempfile.gettempdir(), 'crtodi_dl.zip')
                util.download(body['url'], tmp)
                path = tmp
            try:
                addon = self.store.install_zip(path)
            finally:
                if tmp and os.path.exists(tmp):
                    os.remove(tmp)
            repo = None
            if addon.is_repo:
                repo = self.repos.register_from_addon(addon)
            return {'addon': addon.to_json(), 'repo': repo,
                    'missing': self.store.missing(addon.id)}
        if method == 'POST' and parts == ['remove']:
            return {'ok': self.store.remove(body['id'])}
        if len(parts) == 2 and parts[1] == 'settings':
            a = self.store.get(parts[0])
            if a is None:
                raise KeyError(parts[0])
            if method == 'GET':
                return {'definitions': _settings.parse_definitions(a.path),
                        'values': _settings.effective(a.id, a.path)}
            vals = _settings.read_values(a.id)
            vals.update({k: str(v) for k, v in (body.get('values') or {}).items()})
            _settings.write_values(a.id, vals)
            return {'ok': True}
        raise KeyError('/addons/' + '/'.join(parts))

    def _repos(self, method, parts, query, body):
        if method == 'GET' and not parts:
            return {'repos': self.repos.list()}
        if method == 'GET' and parts == ['search']:
            results, errors = self.repos.search(query.get('q', [''])[0],
                                                query.get('kind', ['video'])[0],
                                                query.get('repo', [None])[0])
            return {'results': results, 'errors': errors}
        if method == 'POST' and parts == ['add']:
            if body.get('info') and body.get('datadir'):
                repo = {'id': body.get('id') or re.sub(r'\W+', '.', body['info'])[:60],
                        'name': body.get('name') or body['info'], 'info': body['info'],
                        'datadir': body['datadir'], 'zip': True}
                self.repos.add(repo)
                return {'repo': repo}
            res = self._addons('POST', ['install_zip'], {}, body)
            if not res.get('repo'):
                raise ValueError('That zip is not a Kodi repository add-on.')
            return res
        if method == 'POST' and parts == ['remove']:
            self.repos.remove(body['id'])
            return {'ok': True}
        if method == 'POST' and parts == ['install']:
            installed, unresolved = self.repos.install(body['id'])
            return {'installed': installed, 'unresolved': unresolved}
        raise KeyError('/repos/' + '/'.join(parts))


def make_handler(host):
    class H(BaseHTTPRequestHandler):
        protocol_version = 'HTTP/1.1'

        def log_message(self, *a):
            pass

        def _send(self, code, obj):
            data = json.dumps(obj).encode('utf-8')
            self.send_response(code)
            self.send_header('Content-Type', 'application/json; charset=utf-8')
            self.send_header('Content-Length', str(len(data)))
            self.end_headers()
            self.wfile.write(data)

        def _do(self, method):
            if self.headers.get('X-CRTodi-Token') != host.token:
                return self._send(403, {'error': 'forbidden'})
            u = urllib.parse.urlsplit(self.path)
            body = {}
            n = int(self.headers.get('Content-Length') or 0)
            if n:
                try:
                    body = json.loads(self.rfile.read(n).decode('utf-8'))
                except ValueError:
                    return self._send(400, {'error': 'bad json'})
            try:
                self._send(200, host.handle(method, u.path, urllib.parse.parse_qs(u.query), body))
            except KeyError as e:
                self._send(404, {'error': 'not found: %s' % e})
            except Exception as e:
                self._send(500, {'error': '%s: %s' % (type(e).__name__, e)})

        def do_GET(self):
            self._do('GET')

        def do_POST(self):
            self._do('POST')

    return H


def serve(host, port):
    srv = ThreadingHTTPServer(('127.0.0.1', port), make_handler(host))
    srv.daemon_threads = True
    srv.serve_forever()


def serve_in_thread(host, port):
    srv = ThreadingHTTPServer(('127.0.0.1', port), make_handler(host))
    srv.daemon_threads = True
    t = threading.Thread(target=srv.serve_forever, daemon=True)
    t.start()
    return srv
