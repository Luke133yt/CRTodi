# -*- coding: utf-8 -*-
"""CRTodi demo add-on: a tiny but complete Kodi video plugin."""

import sys
from urllib.parse import parse_qsl, urlencode

import xbmcgui
import xbmcplugin

BASE = sys.argv[0]
HANDLE = int(sys.argv[1])
PARAMS = dict(parse_qsl(sys.argv[2][1:]))

G = 'https://commondatastorage.googleapis.com/gtv-videos-bucket/sample/'

MOVIES = [
    ('Big Buck Bunny', G + 'BigBuckBunny.mp4', 596, 2008,
     'A giant rabbit takes revenge on three bullying rodents.'),
    ("Elephant's Dream", G + 'ElephantsDream.mp4', 653, 2006,
     'Two strange characters explore a capricious machine world.'),
    ('Sintel', G + 'Sintel.mp4', 888, 2010,
     'A girl searches for her baby dragon.'),
    ('Tears of Steel', G + 'TearsOfSteel.mp4', 734, 2012,
     'Scientists try to save the world from killer robots.'),
]
SHORTS = [
    ('For Bigger Blazes', G + 'ForBiggerBlazes.mp4', 15),
    ('For Bigger Escapes', G + 'ForBiggerEscapes.mp4', 15),
    ('For Bigger Joyrides', G + 'ForBiggerJoyrides.mp4', 15),
    ('For Bigger Meltdowns', G + 'ForBiggerMeltdowns.mp4', 15),
]
LIVE = [
    ('Test Channel 1 (HLS)', 'https://test-streams.mux.dev/x36xhzz/x36xhzz.m3u8'),
    ('Test Channel 2 (HLS)',
     'https://devstreaming-cdn.apple.com/videos/streaming/examples/img_bipbop_adv_example_fmp4/master.m3u8'),
]


def url(**kw):
    return '%s?%s' % (BASE, urlencode(kw))


def add_video(label, link, duration, plot='', year=None, episode=None, season=None, show=None):
    li = xbmcgui.ListItem(label)
    li.setProperty('IsPlayable', 'true')
    info = {'title': label, 'plot': plot, 'duration': duration,
            'mediatype': 'episode' if episode else 'movie'}
    if year:
        info['year'] = year
    if episode:
        info.update({'episode': episode, 'season': season or 1, 'tvshowtitle': show or ''})
    li.setInfo('video', info)
    xbmcplugin.addDirectoryItem(HANDLE, url(action='play', u=link), li, False)


def add_folder(label, **kw):
    li = xbmcgui.ListItem(label)
    li.setInfo('video', {'title': label, 'plot': label})
    xbmcplugin.addDirectoryItem(HANDLE, url(**kw), li, True)


action = PARAMS.get('action')
if action is None:
    add_folder('Movies', action='movies')
    add_folder('Series: Blender Shorts', action='series')
    add_folder('Short clips (good for ads)', action='shorts')
    add_folder('Live channels', action='live')
    xbmcplugin.setContent(HANDLE, 'files')
    xbmcplugin.endOfDirectory(HANDLE)
elif action == 'movies':
    for title, link, dur, year, plot in MOVIES:
        add_video(title, link, dur, plot, year)
    xbmcplugin.setContent(HANDLE, 'movies')
    xbmcplugin.endOfDirectory(HANDLE)
elif action == 'series':
    for i, (title, link, dur, year, plot) in enumerate(MOVIES, 1):
        add_video('S01E%02d - %s' % (i, title), link, dur, plot, None, i, 1, 'Blender Shorts')
    xbmcplugin.setContent(HANDLE, 'episodes')
    xbmcplugin.endOfDirectory(HANDLE)
elif action == 'shorts':
    for title, link, dur in SHORTS:
        add_video(title, link, dur)
    xbmcplugin.endOfDirectory(HANDLE)
elif action == 'live':
    for title, link in LIVE:
        li = xbmcgui.ListItem(title)
        li.setProperty('IsPlayable', 'true')
        li.setInfo('video', {'title': title, 'mediatype': 'video'})
        xbmcplugin.addDirectoryItem(HANDLE, url(action='play', u=link), li, False)
    xbmcplugin.endOfDirectory(HANDLE)
elif action == 'play':
    xbmcplugin.setResolvedUrl(HANDLE, True, xbmcgui.ListItem(path=PARAMS['u']))
