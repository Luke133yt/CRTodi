"""Runs Kodi plugin:// URLs and manages sessions (including UI dialog round trips)."""

import itertools
import os
import re
import socket
import sys
import threading
import time
import traceback
import urllib.parse
import uuid
from collections import deque

import _ctx
from . import util

RUN_LOCK = threading.Lock()
HOST_LOG = deque(maxlen=800)
BLOCKING_DIALOGS = ('ok', 'yesno', 'select', 'multiselect', 'input')


class HostError(Exception):
    def __init__(self, code, message='', extra=None):
        Exception.__init__(self, message or code)
        self.code = code
        self.extra = extra or {}


# ---------------------------------------------------------------- helpers

def duration_seconds(v):
    if v is None or v == '':
        return 0
    try:
        if isinstance(v, (int, float)):
            return int(v)
        s = str(v).strip()
        if ':' in s:
            n = 0
            for part in s.split(':'):
                n = n * 60 + int(float(part))
            return n
        n = float(s)
        return int(n * 60) if n <= 400 else int(n)
    except (ValueError, TypeError):
        return 0


def normalize_art(value, addon=None):
    if not isinstance(value, str) or not value:
        return ''
    v = value.split('|')[0].strip()
    if v.startswith('image://'):
        inner = v[len('image://'):].rstrip('/')
        v = urllib.parse.unquote(inner)
    if v.startswith('special://'):
        v = _ctx.translate(v)
    if v.startswith(('http://', 'https://')):
        return v
    if os.path.isabs(v):
        return v if os.path.exists(v) else ''
    if addon is not None:
        cand = os.path.join(addon.path, v)
        if os.path.isfile(cand):
            return cand
    return ''


_ART_KEYS = ('thumb', 'icon', 'poster', 'fanart', 'banner', 'landscape', 'clearlogo')
_INFO_KEEP = ('title', 'originaltitle', 'plot', 'plotoutline', 'tagline', 'year', 'genre',
              'mediatype', 'season', 'episode', 'tvshowtitle', 'rating', 'premiered',
              'aired', 'studio', 'country', 'mpaa', 'director', 'writer', 'imdbnumber',
              'playcount', 'sorttitle', 'status', 'votes', 'dateadded', 'lastplayed')


_LINEBREAK_RE = re.compile(r'\[(?:cr|br)\s*/?\]', re.IGNORECASE)
# Stream4Me and other Kodi add-ons decorate labels, synopses and metadata with
# BBCode-like markup ([B]...[/B], [COLOR yellow]...[/COLOR], ...). It is meant
# for Kodi's skin renderer and looks like literal garbage in CRTodi's plain
# text widgets, so strip it once at the host boundary.
_BBCODE_TAG_RE = re.compile(
    r'\[/?(?:b|i|u|light|lowercase|uppercase|capitalize|'
    r'color(?:[\s=][^\]]*)?|size(?:[\s=][^\]]*)?|'
    r'font(?:[\s=][^\]]*)?|url(?:[\s=][^\]]*)?)\]',
    re.IGNORECASE,
)


def clean_text(value):
    if not isinstance(value, str) or not value:
        return value
    s = _LINEBREAK_RE.sub('\n', value)
    s = _BBCODE_TAG_RE.sub('', s)
    s = re.sub(r'[ \t]+', ' ', s)
    s = re.sub(r' *\n *', '\n', s)
    return s.strip()


def _clean_value(value):
    if isinstance(value, str):
        return clean_text(value)
    if isinstance(value, (list, tuple)):
        return [_clean_value(x) for x in value]
    return value


def _json_safe(v):
    if isinstance(v, (str, int, float, bool)) or v is None:
        return v
    if isinstance(v, (list, tuple)):
        return [_json_safe(x) for x in v][:20]
    return str(v)


def listitem_json(url, li, folder, addon=None):
    art = {}
    for k, v in li._art.items():
        n = normalize_art(v, addon)
        if n:
            art[k] = n
    info = {}
    for k, v in li._info.items():
        lk = str(k).lower()
        if lk in _INFO_KEEP:
            info[lk] = _clean_value(_json_safe(v))
    dur = duration_seconds(li._info.get('duration'))
    if dur:
        info['duration'] = dur
    props = {k: v for k, v in li._props.items()
             if not k.lower().startswith('inputstream')}
    playable = str(li._props.get('IsPlayable', li._props.get('isplayable', ''))).lower() == 'true'
    is_folder = bool(folder)
    label = clean_text(li.getLabel()) or info.get('title', '')
    return {
        'label': label, 'label2': clean_text(li.getLabel2()),
        'url': url, 'folder': is_folder, 'playable': playable and not is_folder,
        'art': art, 'info': info, 'props': {k: str(v)[:200] for k, v in props.items()},
        'context': [{'label': clean_text(a), 'cmd': b} for a, b in li._ctx_menu][:12],
    }


def resolved_json(url, li, addon=None):
    base, headers = util.split_url_headers(url)
    out = {'type': 'resolved', 'url': base, 'headers': headers, 'label': '', 'art': {},
           'info': {}, 'subtitles': [], 'drm': False, 'inputstream': ''}
    if li is not None:
        out['label'] = clean_text(li.getLabel())
        j = listitem_json(base, li, False, addon)
        out['art'], out['info'] = j['art'], j['info']
        out['subtitles'] = list(li._subs)
        license_type, license_key = '', ''
        for k, v in li._props.items():
            lk = k.lower()
            if lk == 'inputstream' or lk == 'inputstreamaddon':
                out['inputstream'] = str(v)
            if lk.endswith('license_type'):
                license_type = str(v).strip()
            elif lk.endswith('license_key'):
                license_key = str(v).strip()
            if lk.endswith('stream_headers') or lk.endswith('manifest_headers'):
                for part in str(v).split('&'):
                    if '=' in part:
                        hk, _, hv = part.partition('=')
                        out['headers'].setdefault(urllib.parse.unquote(hk),
                                                  urllib.parse.unquote(hv))
        if license_type:
            out['drm'] = True
        elif license_key:
            # Kodi's inputstream.adaptive license_key format is
            # "key|license_url|headers". Many add-ons send just "|headers|"
            # on plain HLS streams to pass HTTP headers, which is not DRM.
            parts = license_key.split('|')
            key = parts[0].strip()
            url = parts[1].strip() if len(parts) > 1 else ''
            if key or url.lower().startswith(('http://', 'https://')):
                out['drm'] = True
    return out


# ---------------------------------------------------------------- invocation

class Invocation(object):
    def __init__(self, session, url, addon, handle):
        self.session = session
        self.url = url
        self.addon = addon
        self.addon_id = addon.id
        self.handle = handle
        self.items = []
        self.resolved = None
        self.resolve_failed = False
        self.redirect = None
        self.content = ''
        self.category = ''
        self.ended = False
        self.succeeded = True
        self.logs = []

    @property
    def cancelled(self):
        return self.session.cancelled

    def log(self, msg, level=1):
        line = '[%s] %s' % (self.addon_id, msg)
        self.logs.append(line)
        HOST_LOG.append(line)

    def add_item(self, url, li, folder):
        if li is None:
            return
        self.items.append(listitem_json(url, li, folder, self.addon))

    def set_play(self, url, li):
        raw = url or (li.getPath() if li is not None else '')
        if li is not None and not li.getPath():
            li.setPath(raw)
        self.resolved = {'raw': raw, 'li': li}

    def ask(self, kind, **payload):
        return self.session.ask(kind, **payload)

    def notify(self, **payload):
        self.session.notifications.append({k: v for k, v in payload.items() if k != 'default'})


# ---------------------------------------------------------------- sessions

class Session(object):
    def __init__(self, url):
        self.id = uuid.uuid4().hex[:12]
        self.url = url
        self.state = 'queued'
        self.dialog = None
        self.result = None
        self.notifications = []
        self.cancelled = False
        self.created = time.time()
        self.cond = threading.Condition()
        self._answer_event = threading.Event()
        self._answer = None
        self._dialog_seq = itertools.count(1)

    def _set_state(self, state):
        with self.cond:
            self.state = state
            self.cond.notify_all()

    def ask(self, kind, **payload):
        default = payload.get('default')
        if kind not in BLOCKING_DIALOGS:
            return default
        if self.cancelled:
            raise SystemExit
        did = next(self._dialog_seq)
        self._answer_event.clear()
        self._answer = default
        with self.cond:
            self.dialog = dict(payload, id=did, kind=kind)
            self.dialog.pop('default', None)
            self.state = 'dialog'
            self.cond.notify_all()
        got = self._answer_event.wait(timeout=900)
        with self.cond:
            self.dialog = None
            self.state = 'running'
            self.cond.notify_all()
        if self.cancelled:
            raise SystemExit
        return self._answer if got else default

    def answer(self, dialog_id, value):
        d = self.dialog
        if d is not None and d['id'] == dialog_id:
            self._answer = value
            self._answer_event.set()
            return True
        return False

    def cancel(self):
        self.cancelled = True
        self._answer_event.set()

    def snapshot(self):
        with self.cond:
            snap = {'state': self.state, 'notifications': self.notifications[:]}
            self.notifications.clear()
            if self.state == 'dialog':
                snap['dialog'] = self.dialog
            if self.state == 'done':
                snap['result'] = self.result
            return snap

    def wait(self, timeout):
        end = time.time() + timeout
        with self.cond:
            while self.state in ('queued', 'running'):
                left = end - time.time()
                if left <= 0:
                    break
                self.cond.wait(left)


class Runner(object):
    def __init__(self, store, shim_dir):
        self.store = store
        self.shim_dir = shim_dir
        self.sessions = {}
        self._handles = itertools.count(1)
        self._lock = threading.Lock()
        socket.setdefaulttimeout(30)

    # -------------------------------------------------------- session API
    def start(self, url):
        self._gc()
        s = Session(url)
        with self._lock:
            self.sessions[s.id] = s
        threading.Thread(target=self._worker, args=(s,), daemon=True).start()
        return s

    def get(self, sid):
        return self.sessions.get(sid)

    def _gc(self):
        now = time.time()
        with self._lock:
            for sid in [k for k, v in self.sessions.items()
                        if v.state == 'done' and now - v.created > 600]:
                self.sessions.pop(sid, None)

    def _worker(self, s):
        if not RUN_LOCK.acquire(timeout=90):
            s.result = {'type': 'error', 'code': 'busy',
                        'message': 'Another add-on call is still running.'}
            s._set_state('done')
            return
        s._set_state('running')
        try:
            s.result = self._run_chain(s)
        except HostError as e:
            s.result = {'type': 'error', 'code': e.code, 'message': str(e), **e.extra}
        except SystemExit:
            s.result = {'type': 'error', 'code': 'cancelled', 'message': 'Cancelled'}
        except BaseException as e:  # never kill the worker
            s.result = {'type': 'error', 'code': 'exception', 'message': str(e)}
        finally:
            RUN_LOCK.release()
            s._set_state('done')

    # -------------------------------------------------------- execution
    def _run_chain(self, s):
        url = s.url
        logs = []
        for _ in range(5):
            inv = self._invoke(s, url)
            logs += inv.logs
            if inv.resolved:
                raw = inv.resolved['raw']
                if isinstance(raw, str) and raw.startswith('plugin://'):
                    url = raw
                    continue
                res = resolved_json(raw, inv.resolved['li'], inv.addon)
                res['logs'] = logs[-60:]
                return res
            if inv.redirect:
                return {'type': 'redirect', 'url': inv.redirect, 'logs': logs[-60:]}
            if inv.resolve_failed:
                return {'type': 'error', 'code': 'resolve_failed',
                        'message': 'The add-on could not resolve a playable stream.',
                        'logs': logs[-60:]}
            return {'type': 'directory', 'items': inv.items, 'content': inv.content,
                    'category': inv.category, 'url': url, 'logs': logs[-60:]}
        raise HostError('loop', 'Too many nested plugin:// redirects')

    def _invoke(self, s, url):
        addon_id, base, query = util.parse_plugin_url(url)
        addon = self.store.get(addon_id)
        if addon is None:
            raise HostError('addon_missing', 'Add-on not installed: %s' % addon_id,
                            {'addon': addon_id})
        if addon.py2:
            raise HostError('python2', '%s is a Python 2 add-on and cannot run here.' % addon.name)
        if not addon.runnable:
            raise HostError('not_runnable', '%s has no video plugin entry point.' % addon.name)
        missing = self.store.missing(addon_id)
        if missing:
            raise HostError('deps_missing', 'Missing dependencies: %s' % ', '.join(missing),
                            {'missing': missing})
        script = os.path.join(addon.path, addon.plugin_script)
        if not os.path.isfile(script):
            raise HostError('no_script', 'Entry script not found: %s' % addon.plugin_script)

        handle = next(self._handles)
        inv = Invocation(s, url, addon, handle)
        saved_path, saved_argv, saved_cwd = list(sys.path), list(sys.argv), os.getcwd()
        keep = set(sys.modules)
        if self.shim_dir not in sys.path:
            sys.path.insert(0, self.shim_dir)
        sys.path.insert(1, addon.path)
        sys.argv = [base, str(handle), query, 'resume:false']
        _ctx.set_current(inv)
        try:
            os.chdir(addon.path)
            # not runpy.run_path: it overwrites sys.argv[0], which add-ons rely on
            with open(script, 'rb') as f:
                code = compile(f.read(), script, 'exec')
            exec(code, {'__name__': '__main__', '__file__': script, '__builtins__': __builtins__})
        except SystemExit:
            if s.cancelled:
                raise
        except BaseException:
            tb = traceback.format_exc()
            inv.log(tb, 3)
            raise HostError('addon_error', _last_lines(tb, 6), {'logs': inv.logs[-40:]})
        finally:
            _ctx.set_current(None)
            try:
                os.chdir(saved_cwd)
            except OSError:
                pass
            sys.argv = saved_argv
            sys.path[:] = saved_path
            self._purge(addon, keep)
        return inv

    def _purge(self, addon, keep):
        prefix = addon.path + os.sep
        mod_root = os.path.join(self.store.root, 'script.module.')
        for name in list(sys.modules):
            if name in keep:
                continue
            m = sys.modules.get(name)
            files = []
            f = getattr(m, '__file__', None)
            if f:
                files.append(f)
            p = getattr(m, '__path__', None)
            if p:
                try:
                    files += list(p)
                except Exception:
                    pass
            for f in files:
                if str(f).startswith(self.store.root + os.sep) and not str(f).startswith(mod_root):
                    sys.modules.pop(name, None)
                    break
            else:
                if name in ('xbmc', 'xbmcgui', 'xbmcplugin', 'xbmcaddon', 'xbmcvfs'):
                    continue


def _last_lines(text, n):
    return '\n'.join(text.strip().splitlines()[-n:])
