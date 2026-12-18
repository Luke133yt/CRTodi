"""Shared context for the Kodi API shim.

The host runs one add-on invocation at a time (global lock), so a module level
"current invocation" is enough. Shim modules call `current()` to reach the
invocation that is executing right now (log buffer, dialog bridge, results).
"""

import os

_current = None

# Filled in by the host at start-up.
data_dir = ''      # "special://home"
store = None       # AddonStore instance
installer = None   # callable(addon_id) -> (installed, unresolved)
language = 'en'

# Binary / built-in Kodi add-ons that CRTodi provides itself (mpv plays HLS, DASH
# and RTMP natively). Add-ons that check for them are told they are installed.
VIRTUAL_ADDONS = {
    'inputstream.adaptive': '21.5.0',
    'inputstream.ffmpegdirect': '21.3.0',
    'inputstream.rtmp': '21.1.0',
    'script.module.inputstreamhelper': '0.7.9',
}


class VirtualAddon(object):
    def __init__(self, addon_id):
        self.id = addon_id
        self.name = addon_id
        self.version = VIRTUAL_ADDONS[addon_id]
        self.path = data_dir
        self.author = 'CRTodi'
        self.summary = ''
        self.description = ''
        self.icon = ''
        self.fanart = ''
        self.main_type = 'binary'


def virtual(addon_id):
    return VirtualAddon(addon_id) if addon_id in VIRTUAL_ADDONS else None
    
def set_current(inv):
    global _current
    _current = inv


def current():
    return _current if _current is not None else NullInvocation()


def translate(path):
    """special:// -> real filesystem path."""
    if not path or not isinstance(path, str) or not path.startswith('special://'):
        return path
    rest = path[len('special://'):]
    head, _, tail = rest.partition('/')
    userdata = os.path.join(data_dir, 'userdata')
    roots = {
        'home': data_dir,
        'xbmc': os.path.join(data_dir, 'xbmc'),
        'xbmcbin': os.path.join(data_dir, 'xbmc'),
        'masterprofile': userdata,
        'profile': userdata,
        'userdata': userdata,
        'temp': os.path.join(data_dir, 'temp'),
        'logpath': os.path.join(data_dir, 'temp'),
        'skin': os.path.join(data_dir, 'skin'),
        'subtitles': os.path.join(data_dir, 'temp'),
        'recordings': os.path.join(data_dir, 'temp'),
        'screenshots': os.path.join(data_dir, 'temp'),
    }
    base = roots.get(head, os.path.join(data_dir, head))
    out = os.path.join(base, *[p for p in tail.split('/') if p]) if tail else base
    if path.endswith('/') and not out.endswith(os.sep):
        out += os.sep
    return out


class NullInvocation(object):
    """Used when an add-on calls the API outside of an invocation."""

    cancelled = False
    url = ''
    addon_id = ''
    handle = -1

    def log(self, msg, level=1):
        pass

    def ask(self, kind, **payload):
        return payload.get('default')

    def notify(self, **payload):
        pass
