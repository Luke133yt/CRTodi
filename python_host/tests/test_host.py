"""End-to-end tests for the add-on host. Run:  python3 -m unittest discover -s python_host/tests"""

import io
import json
import os
import socket
import os, sys
import tempfile
import threading
import time
import unittest
import urllib.request
import zipfile

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
for p in (ROOT, os.path.join(ROOT, 'kodi')):
    if p not in sys.path:
        sys.path.insert(0, p)

from crtodi_host.server import Host, serve_in_thread  # noqa: E402

TOKEN = 't0ken'

FAKE_ADDON_XML = '''<?xml version="1.0" encoding="UTF-8"?>
<addon id="plugin.video.fake" name="Fake" version="2.0.0" provider-name="t">
  <requires>
    <import addon="xbmc.python" version="3.0.0"/>
    <import addon="script.module.fakelib" version="1.0.0"/>
    <import addon="script.module.inputstreamhelper"/>
  </requires>
  <extension point="xbmc.python.pluginsource" library="addon.py"><provides>video</provides></extension>
</addon>'''

FAKE_SCRIPT = r'''
import os, sys
from urllib.parse import parse_qsl
import xbmc, xbmcgui, xbmcplugin, xbmcaddon, xbmcvfs
import fakelib
from resources.lib import helper

h = int(sys.argv[1])
q = dict(parse_qsl(sys.argv[2][1:]))
addon = xbmcaddon.Addon()
a = q.get('a')
if a is None:
    li = xbmcgui.ListItem(addon.getLocalizedString(30001))
    li.setArt({'thumb': 'https://example.com/t.jpg', 'fanart': 'special://home/nothing.jpg'})
    li.setInfo('video', {'title': 'Folder', 'duration': '90'})
    xbmcplugin.addDirectoryItem(h, sys.argv[0] + '?a=list', li, True)
    li2 = xbmcgui.ListItem('Direct ' + fakelib.NAME + helper.suffix())
    li2.setProperty('IsPlayable', 'true')
    li2.getVideoInfoTag().setPlot('tag plot')
    xbmcplugin.addDirectoryItem(h, sys.argv[0] + '?a=play', li2, False)
    xbmcplugin.endOfDirectory(h)
elif a == 'play':
    li = xbmcgui.ListItem(path='http://x/v.mp4|User-Agent=Foo%20Bar&Referer=http%3A%2F%2Fr')
    xbmcplugin.setResolvedUrl(h, True, li)
elif a == 'choose':
    idx = xbmcgui.Dialog().select('Pick', ['one', 'two', 'three'])
    ok = xbmcgui.Dialog().yesno('Sure?', 'really')
    xbmcplugin.setResolvedUrl(h, True, xbmcgui.ListItem(path='http://x/%d_%s.mp4' % (idx, ok)))
elif a == 'chain':
    xbmcplugin.setResolvedUrl(h, True, xbmcgui.ListItem(path=sys.argv[0] + '?a=play'))
elif a == 'redir':
    xbmc.executebuiltin('Container.Update(%s?a=list)' % sys.argv[0])
elif a == 'settings':
    addon.setSetting('token', 'abc')
    p = xbmcvfs.translatePath(addon.getAddonInfo('profile'))
    xbmcvfs.mkdirs(p)
    with open(os.path.join(p, 'x.txt'), 'w') as f:
        f.write('hi')
    li = xbmcgui.ListItem('%s|%s|%s' % (addon.getSetting('quality'), addon.getSetting('token'),
                                       addon.getSettingBool('flag')))
    xbmcplugin.addDirectoryItem(h, 'x', li, False)
    xbmcplugin.endOfDirectory(h)
elif a == 'tags':
    li = xbmcgui.ListItem('[B]Bold[/B] [I]Italic[/I] & [b]lower[/b] [COLOR yellow]Yellow[/COLOR]')
    li.setLabel2('[U]sub[/U] [LIGHT]light[/LIGHT]')
    li.setArt({'thumb': 'https://example.com/t.jpg'})
    li.setInfo('video', {
        'title': '[B]Bold[/B] [b]lower[/b]',
        'plot': '[B]A[/B] [COLOR red]plot[/COLOR][CR]second line',
        'tagline': '[I]tag[/I]',
        'genre': ['[B]Drama[/B]', 'Sci-Fi'],
        'tvshowtitle': '[COLOR cyan]Show[/COLOR]',
    })
    li.addContextMenuItems([('[B]Play[/B]', 'PlayMedia(x)')])
    xbmcplugin.addDirectoryItem(h, sys.argv[0] + '?a=tags_play', li, False)
    xbmcplugin.endOfDirectory(h)
elif a == 'tags_play':
    li = xbmcgui.ListItem('[B]Resolved[/B] [COLOR green]Title[/COLOR]')
    li.setPath('http://x/tags.mp4')
    xbmcplugin.setResolvedUrl(h, True, li)
elif a == 'boom':
    raise ValueError('kaboom')
else:
    xbmcplugin.addDirectoryItem(h, 'a', xbmcgui.ListItem('listed'), False)
    xbmcplugin.endOfDirectory(h)
'''

SETTINGS_XML = '''<settings>
  <category label="30001">
    <setting id="quality" type="labelenum" label="30001" values="low|high" default="high"/>
    <setting id="flag" type="bool" label="Flag" default="true"/>
    <setting id="token" type="text" label="Token" default="" option="hidden"/>
    <setting type="lsep" label="x"/>
  </category>
</settings>'''

STRINGS_PO = '''msgid ""
msgstr ""

msgctxt "#30001"
msgid "Hello folder"
msgstr ""
'''

LIB_XML = '''<addon id="script.module.fakelib" name="fakelib" version="1.0.0">
  <extension point="xbmc.python.module" library="lib"/>
</addon>'''


def make_zip(files):
    buf = io.BytesIO()
    with zipfile.ZipFile(buf, 'w') as z:
        for name, data in files.items():
            z.writestr(name, data)
    return buf.getvalue()


def free_port():
    s = socket.socket()
    s.bind(('127.0.0.1', 0))
    p = s.getsockname()[1]
    s.close()
    return p


class HostTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tmp = tempfile.mkdtemp()
        cls.host = Host(os.path.join(cls.tmp, 'data'), os.path.join(ROOT, 'kodi'), TOKEN,
                        demo_dir=os.path.join(ROOT, 'demo_addon'))
        cls.port = free_port()
        cls.srv = serve_in_thread(cls.host, cls.port)
        addon_zip = os.path.join(cls.tmp, 'fake.zip')
        with open(addon_zip, 'wb') as f:
            f.write(make_zip({
                'plugin.video.fake/addon.xml': FAKE_ADDON_XML,
                'plugin.video.fake/addon.py': FAKE_SCRIPT,
                'plugin.video.fake/resources/settings.xml': SETTINGS_XML,
                'plugin.video.fake/resources/__init__.py': '',
                'plugin.video.fake/resources/lib/__init__.py': '',
                'plugin.video.fake/resources/lib/helper.py': 'def suffix():\n    return "!"\n',
                'plugin.video.fake/resources/language/resource.language.en_gb/strings.po': STRINGS_PO,
                'plugin.video.fake/../evil.txt': 'zip slip',
            }))
        lib_zip = os.path.join(cls.tmp, 'lib.zip')
        with open(lib_zip, 'wb') as f:
            f.write(make_zip({'script.module.fakelib/addon.xml': LIB_XML,
                              'script.module.fakelib/lib/fakelib.py': 'NAME = "lib"\n'}))
        cls.addon_zip, cls.lib_zip = addon_zip, lib_zip

    @classmethod
    def tearDownClass(cls):
        cls.srv.shutdown()

    # ---------------------------------------------------------- helpers
    def api(self, method, path, body=None):
        req = urllib.request.Request('http://127.0.0.1:%d%s' % (self.port, path), method=method,
                                     data=json.dumps(body).encode() if body is not None else None,
                                     headers={'X-CRTodi-Token': TOKEN,
                                              'Content-Type': 'application/json'})
        with urllib.request.urlopen(req, timeout=40) as r:
            return json.loads(r.read())

    def run_url(self, url, answers=None):
        sid = self.api('POST', '/plugin/open', {'url': url})['session']
        answers = list(answers or [])
        for _ in range(40):
            snap = self.api('GET', '/session/%s/poll?wait=5' % sid)
            if snap['state'] == 'done':
                return snap['result']
            if snap['state'] == 'dialog':
                self.api('POST', '/session/%s/answer' % sid,
                         {'dialog_id': snap['dialog']['id'], 'value': answers.pop(0)})
        self.fail('session did not finish')

    # ---------------------------------------------------------- tests
    def test_01_auth_and_ping(self):
        self.assertTrue(self.api('GET', '/ping')['ok'])
        req = urllib.request.Request('http://127.0.0.1:%d/ping' % self.port)
        with self.assertRaises(urllib.error.HTTPError) as cm:
            urllib.request.urlopen(req)
        self.assertEqual(cm.exception.code, 403)

    def test_02_demo_seeded_and_browse(self):
        ids = [a['id'] for a in self.api('GET', '/addons?type=video')['addons']]
        self.assertIn('plugin.video.crtodi.demo', ids)
        root = self.run_url('plugin://plugin.video.crtodi.demo/')
        self.assertEqual(root['type'], 'directory')
        self.assertEqual(len(root['items']), 4)
        self.assertTrue(root['items'][0]['folder'])
        movies = self.run_url(root['items'][0]['url'])
        self.assertEqual(movies['items'][0]['info']['duration'], 596)
        self.assertTrue(movies['items'][0]['playable'])
        res = self.run_url(movies['items'][0]['url'])
        self.assertEqual(res['type'], 'resolved')
        self.assertTrue(res['url'].endswith('BigBuckBunny.mp4'))

    def ensure_installed(self):
        self.api('POST', '/addons/install_zip', {'path': self.addon_zip})
        self.api('POST', '/addons/install_zip', {'path': self.lib_zip})

    def test_03_install_with_deps_and_run(self):
        # without the dependency the add-on is reported as not runnable
        self.api('POST', '/addons/install_zip', {'path': self.addon_zip})
        self.assertFalse(os.path.exists(os.path.join(self.tmp, 'data', 'addons', 'evil.txt')))
        res = self.run_url('plugin://plugin.video.fake/')
        self.assertEqual(res['type'], 'error')
        self.assertEqual(res['code'], 'deps_missing')
        info = self.api('POST', '/addons/install_zip', {'path': self.lib_zip})
        self.assertEqual(info['addon']['id'], 'script.module.fakelib')
        res = self.run_url('plugin://plugin.video.fake/')
        self.assertEqual(res['type'], 'directory', res)
        self.assertEqual(res['items'][0]['label'], 'Hello folder')       # strings.po
        self.assertEqual(res['items'][0]['info']['duration'], 5400)      # "90" minutes
        self.assertEqual(res['items'][0]['art'], {'thumb': 'https://example.com/t.jpg'})
        self.assertEqual(res['items'][1]['label'], 'Direct lib!')        # module + resources.lib
        self.assertEqual(res['items'][1]['info']['plot'], 'tag plot')    # InfoTagVideo

    def test_04_resolve_headers_chain_redirect(self):
        self.ensure_installed()
        r = self.run_url('plugin://plugin.video.fake/?a=play')
        self.assertEqual(r['url'], 'http://x/v.mp4')
        self.assertEqual(r['headers'], {'User-Agent': 'Foo Bar', 'Referer': 'http://r'})
        r = self.run_url('plugin://plugin.video.fake/?a=chain')
        self.assertEqual(r['url'], 'http://x/v.mp4')
        r = self.run_url('plugin://plugin.video.fake/?a=redir')
        self.assertEqual(r['type'], 'redirect')

    def test_05_dialogs(self):
        self.ensure_installed()
        r = self.run_url('plugin://plugin.video.fake/?a=choose', answers=[2, True])
        self.assertEqual(r['url'], 'http://x/2_True.mp4')

    def test_06_settings(self):
        self.ensure_installed()
        d = self.api('GET', '/addons/plugin.video.fake/settings')
        ids = [x['id'] for x in d['definitions'] if x['id']]
        self.assertEqual(ids, ['quality', 'flag', 'token'])
        self.assertEqual(d['values']['quality'], 'high')
        r = self.run_url('plugin://plugin.video.fake/?a=settings')
        self.assertEqual(r['items'][0]['label'], 'high|abc|True')
        self.api('POST', '/addons/plugin.video.fake/settings', {'values': {'quality': 'low'}})
        r = self.run_url('plugin://plugin.video.fake/?a=settings')
        self.assertEqual(r['items'][0]['label'], 'low|abc|True')

    def test_07_errors_and_isolation(self):
        self.ensure_installed()
        r = self.run_url('plugin://plugin.video.fake/?a=boom')
        self.assertEqual(r['code'], 'addon_error')
        self.assertIn('kaboom', r['message'])
        # the add-on's own modules are purged, the demo add-on still works afterwards
        self.assertNotIn('resources', sys.modules)
        r = self.run_url('plugin://plugin.video.crtodi.demo/')
        self.assertEqual(r['type'], 'directory')
        r = self.run_url('plugin://plugin.video.nope/')
        self.assertEqual(r['code'], 'addon_missing')

    def test_08_strips_kodi_bbcode_from_labels_and_metadata(self):
        self.ensure_installed()
        r = self.run_url('plugin://plugin.video.fake/?a=tags')
        item = r['items'][0]
        self.assertEqual(item['label'], 'Bold Italic & lower Yellow')
        self.assertEqual(item['label2'], 'sub light')
        self.assertEqual(item['info']['title'], 'Bold lower')
        self.assertEqual(item['info']['plot'], 'A plot\nsecond line')
        self.assertEqual(item['info']['tagline'], 'tag')
        self.assertEqual(item['info']['genre'], ['Drama', 'Sci-Fi'])
        self.assertEqual(item['info']['tvshowtitle'], 'Show')
        self.assertEqual(item['context'][0]['label'], 'Play')
        resolved = self.run_url('plugin://plugin.video.fake/?a=tags_play')
        self.assertEqual(resolved['type'], 'resolved')
        self.assertEqual(resolved['label'], 'Resolved Title')
        self.assertEqual(resolved['url'], 'http://x/tags.mp4')

    def test_09_installs_multiple_zips_for_same_addon(self):
        # Split zips for the same add-on id (e.g. the Stream4Me installer
        # zip from the project site and the stable zip from GitHub) must
        # merge into one install instead of replacing each other.
        partial_xml = FAKE_ADDON_XML.replace('plugin.video.fake', 'plugin.video.split')
        partial = os.path.join(self.tmp, 'split_partial.zip')
        with open(partial, 'wb') as f:
            f.write(make_zip({
                'plugin.video.split/addon.xml': partial_xml,
                'plugin.video.split/partial.py': 'x = 1\n',
            }))
        full = os.path.join(self.tmp, 'split_full.zip')
        with open(full, 'wb') as f:
            f.write(make_zip({
                'plugin.video.split/addon.xml': partial_xml,
                'plugin.video.split/full.py': 'y = 2\n',
            }))
        r = self.api('POST', '/addons/install_zip', {'path': partial})
        self.assertEqual(r['addon']['id'], 'plugin.video.split')
        r = self.api('POST', '/addons/install_zip', {'path': full})
        self.assertEqual(r['addon']['id'], 'plugin.video.split')
        d = os.path.join(self.tmp, 'data', 'addons', 'plugin.video.split')
        self.assertTrue(os.path.isfile(os.path.join(d, 'partial.py')))
        self.assertTrue(os.path.isfile(os.path.join(d, 'full.py')))


if __name__ == '__main__':
    unittest.main()
