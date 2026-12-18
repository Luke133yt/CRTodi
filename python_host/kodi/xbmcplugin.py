"""xbmcplugin: collects directory listings and resolved URLs."""

import _ctx

SORT_METHOD_NONE = 0
SORT_METHOD_LABEL = 1
SORT_METHOD_LABEL_IGNORE_THE = 2
SORT_METHOD_DATE = 3
SORT_METHOD_SIZE = 4
SORT_METHOD_FILE = 5
SORT_METHOD_DRIVE_TYPE = 6
SORT_METHOD_TRACKNUM = 7
SORT_METHOD_DURATION = 8
SORT_METHOD_TITLE = 9
SORT_METHOD_TITLE_IGNORE_THE = 10
SORT_METHOD_ARTIST = 11
SORT_METHOD_ALBUM = 13
SORT_METHOD_GENRE = 16
SORT_METHOD_COUNTRY = 17
SORT_METHOD_VIDEO_YEAR = 18
SORT_METHOD_VIDEO_RATING = 19
SORT_METHOD_VIDEO_USER_RATING = 20
SORT_METHOD_DATEADDED = 21
SORT_METHOD_PROGRAM_COUNT = 22
SORT_METHOD_PLAYLIST_ORDER = 23
SORT_METHOD_EPISODE = 24
SORT_METHOD_VIDEO_TITLE = 25
SORT_METHOD_VIDEO_SORT_TITLE = 26
SORT_METHOD_VIDEO_SORT_TITLE_IGNORE_THE = 27
SORT_METHOD_PRODUCTIONCODE = 28
SORT_METHOD_SONG_RATING = 29
SORT_METHOD_MPAA_RATING = 30
SORT_METHOD_VIDEO_RUNTIME = 31
SORT_METHOD_STUDIO = 32
SORT_METHOD_STUDIO_IGNORE_THE = 33
SORT_METHOD_UNSORTED = 34
SORT_METHOD_BITRATE = 35
SORT_METHOD_LISTENERS = 36
SORT_METHOD_COUNTRY_IGNORE_THE = 37
SORT_METHOD_LASTPLAYED = 38
SORT_METHOD_PLAYCOUNT = 39


def addDirectoryItem(handle, url, listitem, isFolder=False, totalItems=0):
    _ctx.current().add_item(url, listitem, bool(isFolder))
    return True


def addDirectoryItems(handle, items, totalItems=0):
    inv = _ctx.current()
    for it in items or []:
        try:
            url, li = it[0], it[1]
            folder = bool(it[2]) if len(it) > 2 else False
        except Exception:
            continue
        inv.add_item(url, li, folder)
    return True


def endOfDirectory(handle, succeeded=True, updateListing=False, cacheToDisc=True):
    _ctx.current().ended = True
    _ctx.current().succeeded = bool(succeeded)


def setResolvedUrl(handle, succeeded, listitem):
    inv = _ctx.current()
    if succeeded:
        inv.set_play(listitem.getPath() if listitem is not None else '', listitem)
    else:
        inv.resolve_failed = True


def setContent(handle, content):
    _ctx.current().content = str(content)


def setPluginCategory(handle, category):
    _ctx.current().category = str(category)


def setPluginFanart(handle, image=None, color1=None, color2=None, color3=None):
    pass


def addSortMethod(handle, sortMethod, label2Mask=''):
    pass


def getSetting(handle, key):
    import xbmcaddon
    return xbmcaddon.Addon().getSetting(key)


def setSetting(handle, key, value):
    import xbmcaddon
    xbmcaddon.Addon().setSetting(key, value)


def setProperty(handle, key, value):
    pass
