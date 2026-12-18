"""Minimal xbmc module for running Kodi video add-ons outside of Kodi."""

import json
import os
import re
import sys
import time

import _ctx

LOGDEBUG = 0
LOGINFO = 1
LOGWARNING = 2
LOGERROR = 3
LOGFATAL = 4
LOGNONE = 5
LOGNOTICE = 1  # legacy

PLAYLIST_MUSIC = 0
PLAYLIST_VIDEO = 1
INPUT_ALPHANUM = 0
ALPHANUM_HIDE_INPUT = 2
PLAYER_CORE_AUTO = 0
SERVER_WEBSERVER = 2
TRAY_OPEN = 16
DRIVE_NOT_READY = 1
ENDS_WITH = 1
STARTS_WITH = 0
CAPTURE_FLAG_CONTINUOUS = 1
CAPTURE_STATE_DONE = 3
CAPTURE_FLAG_IMMEDIATELY = 2

_INFO = {
    'System.BuildVersion': '20.5 (20.5.0) Git:crtodi',
    'System.BuildVersionShort': '20.5',
    'System.ProfileName': 'Master user',
    'System.Language': 'English',
    'System.FriendlyName': 'CRTodi',
    'System.OSVersionInfo': 'CRTodi',
    'System.Platform.Android': '',
    'Window(Home).Property(ShowSettings)': '',
    'Skin.CurrentTheme': '',
    'Skin.String': '',
    'System.CurrentControl': '',
    'Player.Filenameandpath': '',
    'Player.Time': '00:00',
    'Player.Duration': '00:00',
    'Network.IPAddress': '127.0.0.1',
}


def log(msg, level=LOGDEBUG):
    try:
        _ctx.current().log(str(msg), level)
    except Exception:
        pass


def getInfoLabel(cline):
    if cline == 'Container.FolderPath':
        return _ctx.current().url
    return _INFO.get(cline, '')


def getInfoImage(infotag):
    return ''


def getCondVisibility(condition):
    c = (condition or '').strip()
    if c == 'System.Platform.Android':
        return 'ANDROID_ROOT' in os.environ
    for name in ('System.Platform.Windows', 'System.Platform.Linux', 'System.Platform.OSX'):
        if c == name:
            plat = sys.platform
            return (name.endswith('Windows') and plat.startswith('win')) or \
                   (name.endswith('Linux') and plat.startswith('linux')) or \
                   (name.endswith('OSX') and plat == 'darwin')
    m = re.match(r'System\.(?:HasAddon|AddonIsEnabled)\(([^)]+)\)', c)
    if m and _ctx.store is not None:
        aid = m.group(1).strip('"\' ')
        return _ctx.store.get(aid) is not None or _ctx.virtual(aid) is not None
    return False


def executebuiltin(function, wait=False):
    inv = _ctx.current()
    f = (function or '').strip()
    low = f.lower()
    m = re.match(r'(?is)^(?:container\.update|container\.refresh|activatewindow)\((.*)\)$', f)
    if low.startswith('notification('):
        inv.notify(heading=f[13:-1], message='')
        return
    if low.startswith('playmedia('):
        arg = f[len('playmedia('):-1].split(',')[0].strip('"\' ')
        inv.set_play(arg, None)
        return

    if low.startswith('installaddon('):
        ids = [a.strip('"\' ') for a in f[len('installaddon('):-1].split(',')]
        aid = ids[0] if ids else ''
        if aid and _ctx.virtual(aid) is None and _ctx.installer is not None and (_ctx.store is None or _ctx.store.get(aid) is None):
            try:
                done, missing = _ctx.installer(aid)
                inv.log('InstallAddon(%s): installed %s, not found %s' % (aid, done, missing))
                inv.notify(heading=('Installed: ' + ', '.join(done)) if done else ('Not found in your repositories: ' + aid), message='')
            except Exception as e:
                inv.log('InstallAddon(%s) failed: %s' % (aid, e))
                inv.notify(heading='Could not install ' + aid, message=str(e))
        return
    if low.startswith(('updatelocaladdons', 'updateaddonrepos')):
        return

    if low.startswith('runplugin('):
        arg = f[len('runplugin('):-1].strip('"\' ')
        inv.log('RunPlugin ignored: %s' % arg)
        return
    if m:
        for part in m.group(1).split(','):
            part = part.strip('"\' ')
            if part.startswith('plugin://'):
                inv.redirect = part
                return
    inv.log('executebuiltin ignored: %s' % f)


def executescript(script):
    log('executescript ignored: %s' % script)


def _rpc_addons(params):
    """Addons.GetAddons: installed add-ons; metadata scrapers are reported as
    present (Kodi always ships them and many add-ons check for them)."""
    want = (params.get('type') or '').lower()
    out = []
    if want.startswith('xbmc.metadata.scraper'):
        ids = {
            'xbmc.metadata.scraper.movies': 'metadata.themoviedb.org.python',
            'xbmc.metadata.scraper.tvshows': 'metadata.tvshows.themoviedb.org.python',
        }
        aid = ids.get(want)
        if aid:
            out.append({'addonid': aid, 'type': want, 'enabled': True, 'installed': True, 'name': aid})
    elif _ctx.store is not None:
        try:
            for a in _ctx.store.list('all'):
                out.append({'addonid': a['id'], 'type': a.get('type', 'unknown'),
                            'enabled': True, 'installed': True, 'name': a.get('name', a['id'])})
        except Exception:
            pass
    return {'addons': out, 'limits': {'start': 0, 'end': len(out), 'total': len(out)}}


def executeJSONRPC(jsonrpccommand):
    try:
        req = json.loads(jsonrpccommand)
    except Exception:
        req = {}
    if not isinstance(req, dict):
        req = {}
    rid = req.get('id', 1)
    method = str(req.get('method', ''))
    params = req.get('params') or {}
    if not isinstance(params, dict):
        params = {}
    if method == 'JSONRPC.Ping':
        result = 'pong'
    elif method == 'Addons.GetAddons':
        result = _rpc_addons(params)
    elif method == 'Addons.GetAddonDetails':
        aid = params.get('addonid', '')
        result = {'addon': {'addonid': aid, 'enabled': True, 'installed': True, 'name': aid, 'type': 'unknown'}}
    elif method.startswith(('Addons.Set', 'Settings.Set', 'VideoLibrary.Scan', 'VideoLibrary.Clean',
                            'Player.Stop', 'GUI.Show', 'Input.')):
        result = 'OK'
    elif method == 'Settings.GetSettingValue':
        result = {'value': ''}
    elif method.startswith('VideoLibrary.Get'):
        result = {'limits': {'start': 0, 'end': 0, 'total': 0}}
    else:
        result = {}
    return json.dumps({'jsonrpc': '2.0', 'id': rid, 'result': result})

def sleep(timemillis):
    end = time.time() + float(timemillis) / 1000.0
    inv = _ctx.current()
    while time.time() < end:
        if getattr(inv, 'cancelled', False):
            raise SystemExit
        time.sleep(min(0.2, max(0.0, end - time.time())))


def getLocalizedString(id):
    return {
        13: 'Not available', 106: 'Yes', 107: 'No', 222: 'Cancel', 186: 'OK',
        15: 'Search', 20: 'Next', 33063: 'Next', 1: 'Files', 31: 'Video',
    }.get(int(id), '')


def getLanguage(format=0, region=False):
    return 'English' if format == 0 else 'en'


def getRegion(id):
    return {'dateshort': '%d/%m/%Y', 'datelong': '%A, %d %B %Y', 'time': '%H:%M:%S',
            'meridiem': '', 'tempunit': 'C', 'speedunit': 'km/h'}.get(id, '')


def getSkinDir():
    return 'skin.estuary'


def getIPAddress():
    return '127.0.0.1'


def getFreeMem():
    return 1024


def getDVDState():
    return 1


def getCacheThumbName(path):
    import hashlib
    return hashlib.md5(str(path).encode('utf-8')).hexdigest()[:8] + '.jpg'


def makeLegalFilename(filename, fatX=None):
    return re.sub(r'[<>:"/\\|?*]', '_', filename)


def validatePath(path):
    return path


def translatePath(path):
    return _ctx.translate(path)


def convertLanguage(language, format):
    return language


def getSupportedMedia(media):
    return '.mp4|.mkv|.avi|.m3u8|.ts'


def playSFX(filename, useCached=True):
    pass


def stopSFX():
    pass


def skinHasImage(image):
    return False


def audioSuspend():
    pass


def audioResume():
    pass


def enableNavSounds(yesNo):
    pass


def shutdown():
    pass


class Monitor(object):
    def __init__(self, *args, **kwargs):
        pass

    def abortRequested(self):
        return bool(getattr(_ctx.current(), 'cancelled', False))

    def waitForAbort(self, timeout=0):
        inv = _ctx.current()
        end = time.time() + (timeout or 0)
        while True:
            if getattr(inv, 'cancelled', False):
                return True
            if time.time() >= end:
                return False
            time.sleep(min(0.2, max(0.0, end - time.time())))

    def onSettingsChanged(self):
        pass

    def onNotification(self, sender, method, data):
        pass

    def onScreensaverActivated(self):
        pass

    def onScreensaverDeactivated(self):
        pass

    def onCleanStarted(self, library=''):
        pass

    def onScanStarted(self, library=''):
        pass


class PlayList(object):
    def __init__(self, playList=PLAYLIST_VIDEO):
        self._items = []

    def add(self, url, listitem=None, index=-1):
        self._items.append((url, listitem))

    def clear(self):
        self._items = []

    def size(self):
        return len(self._items)

    def getposition(self):
        return 0

    def shuffle(self):
        pass

    def unshuffle(self):
        pass

    def remove(self, filename):
        self._items = [i for i in self._items if i[0] != filename]

    def load(self, filename):
        return True

    def __getitem__(self, i):
        return self._items[i][1]

    def __len__(self):
        return len(self._items)


class Player(object):
    def __init__(self, *args, **kwargs):
        pass

    def play(self, item='', listitem=None, windowed=False, startpos=-1):
        inv = _ctx.current()
        if isinstance(item, PlayList):
            if item._items:
                url, li = item._items[0]
                inv.set_play(url, li)
            return
        inv.set_play(item, listitem)

    def stop(self):
        pass

    def pause(self):
        pass

    def isPlaying(self):
        return False

    def isPlayingVideo(self):
        return False

    def isPlayingAudio(self):
        return False

    def getPlayingFile(self):
        return ''

    def getTime(self):
        return 0.0

    def getTotalTime(self):
        return 0.0

    def seekTime(self, seekTime):
        pass

    def getVideoInfoTag(self):
        import xbmcgui
        return xbmcgui.InfoTagVideo()

    def setSubtitles(self, subtitleFile):
        pass

    def showSubtitles(self, visible):
        pass

    def onPlayBackStarted(self):
        pass

    def onAVStarted(self):
        pass

    def onPlayBackStopped(self):
        pass

    def onPlayBackEnded(self):
        pass


class Keyboard(object):
    def __init__(self, default='', heading='', hidden=False):
        self._default = default
        self._heading = heading
        self._hidden = hidden
        self._text = default
        self._confirmed = False

    def doModal(self, autoclose=0):
        val = _ctx.current().ask('input', heading=self._heading, default=self._default,
                                 hidden=self._hidden)
        if val is None:
            self._confirmed = False
        else:
            self._text = val
            self._confirmed = True

    def setDefault(self, s=''):
        self._default = s
        self._text = s

    def setHeading(self, s):
        self._heading = s

    def setHiddenInput(self, hidden=True):
        self._hidden = hidden

    def getText(self):
        return self._text

    def isConfirmed(self):
        return self._confirmed


class InfoTagVideo(object):
    def __getattr__(self, name):
        return lambda *a, **k: ''


class RenderCapture(object):
    def __getattr__(self, name):
        return lambda *a, **k: 0


class Actor(object):
    def __init__(self, name='', role='', order=0, thumbnail=''):
        self.name, self.role, self.order, self.thumbnail = name, role, order, thumbnail
