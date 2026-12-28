"""Minimal xbmcgui: ListItem, dialogs (bridged to the Flutter UI), windows."""

import os

import _ctx

NOTIFICATION_INFO = 'info'
NOTIFICATION_WARNING = 'warning'
NOTIFICATION_ERROR = 'error'
INPUT_ALPHANUM = 0
INPUT_NUMERIC = 1
INPUT_DATE = 2
INPUT_TIME = 3
INPUT_IPADDRESS = 4
INPUT_PASSWORD = 5
PASSWORD_VERIFY = 1
ALPHANUM_HIDE_INPUT = 2
ICON_OVERLAY_NONE = 0
ACTION_PREVIOUS_MENU = 10
ACTION_NAV_BACK = 92
ACTION_SELECT_ITEM = 7
ACTION_MOVE_LEFT = 1
ACTION_MOVE_RIGHT = 2
ACTION_MOVE_UP = 3
ACTION_MOVE_DOWN = 4

_HOME_PROPS = {}


class _Tag(object):
    """Generic video info tag: every setXxx(value) stores into the owner's info."""

    def __init__(self, info):
        self.__dict__['_info'] = info

    def __getattr__(self, name):
        if name.startswith('set') and len(name) > 3:
            key = name[3:].lower()

            def setter(*args, **kwargs):
                if args:
                    self._info[key] = args[0] if len(args) == 1 else list(args)
                return None
            return setter
        if name.startswith('get') and len(name) > 3:
            key = name[3:].lower()
            return lambda *a, **k: self._info.get(key, '')
        return lambda *a, **k: None


class InfoTagVideo(_Tag):
    def __init__(self, info=None):
        _Tag.__init__(self, info if info is not None else {})


class ListItem(object):
    def __init__(self, label='', label2='', path='', offscreen=False):
        self._label = label
        self._label2 = label2
        self._path = path
        self._art = {}
        self._info = {}
        self._props = {}
        self._ctx_menu = []
        self._subs = []
        self._folder = None
        self._streams = {}
        self._selected = False

    # labels / path
    def getLabel(self):
        return self._label

    def setLabel(self, label):
        self._label = label

    def getLabel2(self):
        return self._label2

    def setLabel2(self, label):
        self._label2 = label

    def getPath(self):
        return self._path

    def setPath(self, path):
        self._path = path

    def getfilename(self):
        return self._path

    # art
    def setArt(self, d):
        if isinstance(d, dict):
            self._art.update(d)

    def getArt(self, key):
        return self._art.get(key, '')

    def setThumbnailImage(self, url):
        self._art['thumb'] = url

    def setIconImage(self, url):
        self._art['icon'] = url

    # info
    def setInfo(self, type, infoLabels):
        if isinstance(infoLabels, dict):
            self._info.update(infoLabels)

    def getVideoInfoTag(self):
        return InfoTagVideo(self._info)

    def getMusicInfoTag(self):
        return InfoTagVideo(self._info)

    def addStreamInfo(self, cType, dictionary):
        self._streams[cType] = dictionary

    def setProperty(self, key, value):
        self._props[str(key)] = value if isinstance(value, str) else str(value)

    def setProperties(self, dictionary):
        for k, v in dictionary.items():
            self.setProperty(k, v)

    def getProperty(self, key):
        return self._props.get(str(key), '')

    def addContextMenuItems(self, items, replaceItems=False):
        for it in items or []:
            try:
                self._ctx_menu.append((str(it[0]), str(it[1])))
            except Exception:
                pass

    def setSubtitles(self, subtitleFiles):
        self._subs = [str(s) for s in (subtitleFiles or [])]

    def setIsFolder(self, isFolder):
        self._folder = bool(isFolder)

    def setContentLookup(self, enable):
        pass

    def setMimeType(self, mimetype):
        self._props['mimetype'] = mimetype

    def setUniqueIDs(self, values, defaultrating=''):
        self._info['uniqueids'] = values

    def setRating(self, type, rating, votes=0, defaultt=False):
        self._info['rating'] = rating

    def setCast(self, actors):
        pass

    def select(self, selected):
        self._selected = bool(selected)

    def isSelected(self):
        return self._selected

    def __getattr__(self, name):
        if name.startswith('_'):
            raise AttributeError(name)
        return lambda *a, **k: None


# ------------------------------------------------------------------ dialogs

def _label(x):
    if isinstance(x, ListItem):
        return x.getLabel()
    return str(x)


class Dialog(object):
    def ok(self, heading, *lines, **kw):
        msg = kw.get('message') or '\n'.join(str(l) for l in lines)
        _ctx.current().ask('ok', heading=str(heading), message=msg, default=True)
        return True

    def yesno(self, heading, *args, **kw):
        msg = kw.get('message') or ' '.join(str(a) for a in args if isinstance(a, str) and a)
        # Stream4Me catches a failed source internally, then asks whether the
        # user wants to report it. On mobile that Kodi modal appears as a
        # blocking playback error even when Stream4Me proceeds to a working
        # fallback. Quietly decline only this report prompt; all other add-on
        # yes/no dialogs keep their normal behaviour.
        mobile = os.environ.get('CRTODI_MOBILE') == '1'
        prompt_text = (str(heading) + ' ' + msg).lower()
        report_prompt = any(phrase in prompt_text for phrase in (
            'report the issue', 'report this issue',
            'segnalare il problema', 'segnalare questo problema',
            'segnalazione agli sviluppatori'))
        if mobile and report_prompt and 's4me' in prompt_text:
            return False
        ret = _ctx.current().ask('yesno', heading=str(heading), message=msg,
                                 nolabel=kw.get('nolabel', ''), yeslabel=kw.get('yeslabel', ''),
                                 default=False)
        return bool(ret)

    def yesnocustom(self, heading, message, customlabel, nolabel='', yeslabel='', autoclose=0,
                    defaultbutton=0):
        return 1 if self.yesno(heading, message) else 0

    def select(self, heading, list, autoclose=0, preselect=-1, useDetails=False):
        ret = _ctx.current().ask('select', heading=str(heading),
                                 options=[_label(i) for i in list], default=-1)
        return int(ret) if ret is not None else -1

    def multiselect(self, heading, options, autoclose=0, preselect=None, useDetails=False):
        ret = _ctx.current().ask('multiselect', heading=str(heading),
                                 options=[_label(i) for i in options], default=None)
        return ret if isinstance(ret, list) else None

    def contextmenu(self, list):
        return self.select('', list)

    def input(self, heading, defaultt='', type=0, option=0, autoclose=0):
        ret = _ctx.current().ask('input', heading=str(heading), default=defaultt,
                                 hidden=(type == INPUT_PASSWORD or option == ALPHANUM_HIDE_INPUT))
        return ret if isinstance(ret, str) else ''

    def numeric(self, type, heading, defaultt='', bHiddenInput=False):
        ret = _ctx.current().ask('input', heading=str(heading), default=defaultt, numeric=True)
        return ret if isinstance(ret, str) else ''

    def notification(self, heading, message, icon='', time=5000, sound=True):
        _ctx.current().notify(heading=str(heading), message=str(message))
        return True

    def textviewer(self, heading, text, usemono=False):
        _ctx.current().ask('ok', heading=str(heading), message=str(text), default=True)

    def browse(self, type, heading, shares, mask='', useThumbs=False, treatAsFolder=False,
               defaultt='', enableMultiple=False):
        return ''

    def browseSingle(self, type, heading, shares, mask='', useThumbs=False, treatAsFolder=False,
                     defaultt=''):
        return ''

    def browseMultiple(self, type, heading, shares, mask='', useThumbs=False, treatAsFolder=False,
                       defaultt=''):
        return []

    def __getattr__(self, name):
        if name.startswith('_'):
            raise AttributeError(name)
        return lambda *a, **k: None


class DialogProgress(object):
    def __init__(self):
        self._cancel = False

    def create(self, heading, message=''):
        _ctx.current().notify(heading=str(heading), message=str(message), progress=True)

    def update(self, percent, message=''):
        pass

    def iscanceled(self):
        return bool(getattr(_ctx.current(), 'cancelled', False))

    def close(self):
        pass

    def __getattr__(self, name):
        if name.startswith('_'):
            raise AttributeError(name)
        return lambda *a, **k: None


class DialogProgressBG(DialogProgress):
    def isFinished(self):
        return True


class DialogBusy(DialogProgress):
    pass


# ------------------------------------------------------------------ windows

class Window(object):
    def __init__(self, existingWindowId=-1):
        self._id = existingWindowId

    def getProperty(self, key):
        return _HOME_PROPS.get(str(key), '')

    def setProperty(self, key, value):
        _HOME_PROPS[str(key)] = str(value)

    def clearProperty(self, key):
        _HOME_PROPS.pop(str(key), None)

    def clearProperties(self):
        _HOME_PROPS.clear()

    def close(self):
        pass

    def show(self):
        pass

    def getFocusId(self):
        return 0

    def getControl(self, i):
        return Control()

    def __getattr__(self, name):
        if name.startswith('_'):
            raise AttributeError(name)
        return lambda *a, **k: None


class WindowDialog(Window):
    def doModal(self):
        pass


class WindowXML(Window):
    def __init__(self, *a, **k):
        Window.__init__(self)

    def doModal(self):
        pass


class WindowXMLDialog(WindowXML):
    pass


class Control(object):
    def __getattr__(self, name):
        if name.startswith('_'):
            raise AttributeError(name)
        return lambda *a, **k: None


class ControlLabel(Control):
    pass


class ControlButton(Control):
    pass


class ControlImage(Control):
    pass


class ControlList(Control):
    pass


class Action(object):
    def getId(self):
        return 0

    def getButtonCode(self):
        return 0


def getCurrentWindowId():
    return 10025


def getCurrentWindowDialogId():
    return 9999


def getScreenHeight():
    return 1080


def getScreenWidth():
    return 1920
