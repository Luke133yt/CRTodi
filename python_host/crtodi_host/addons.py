"""Installed add-on store: scanning, installing zips, dependency checks."""

import os
import shutil
import sys
import threading
import xml.etree.ElementTree as ET
import zipfile

# Add-ons CRTodi provides itself, or that only matter for Kodi's own UI/player.
BUILTIN_PREFIXES = ('xbmc.', 'kodi.', 'inputstream.', 'resource.', 'pvr.', 'audioencoder.',
                    'screensaver.', 'visualization.', 'skin.', 'webinterface.', 'game.')
BUILTIN_IDS = {'script.module.inputstreamhelper', 'inputstream.adaptive'}


class Addon(object):
    def __init__(self, path):
        self.path = path
        root = ET.parse(os.path.join(path, 'addon.xml')).getroot()
        self.id = root.get('id') or os.path.basename(path)
        self.name = root.get('name') or self.id
        self.version = root.get('version') or '0.0.0'
        self.author = root.get('provider-name') or ''
        self.requires = []
        for imp in root.findall('requires/import'):
            if imp.get('addon'):
                self.requires.append({'id': imp.get('addon'), 'version': imp.get('version') or '',
                                      'optional': (imp.get('optional') or '').lower() == 'true'})
        self.py2 = False
        for r in self.requires:
            if r['id'] == 'xbmc.python':
                try:
                    self.py2 = int(r['version'].split('.')[0]) < 3
                except ValueError:
                    pass
        self.plugin_script = None
        self.provides = []
        self.module_lib = None
        self.is_repo = False
        self.repo_dirs = []
        self.main_type = 'other'
        self.summary = ''
        self.description = ''
        icon_rel, fanart_rel = 'icon.png', 'fanart.jpg'
        for ext in root.findall('extension'):
            point = ext.get('point') or ''
            if point == 'xbmc.python.pluginsource':
                self.plugin_script = ext.get('library') or 'default.py'
                prov = ext.find('provides')
                if prov is not None and prov.text:
                    self.provides = prov.text.split()
                self.main_type = 'plugin'
            elif point == 'xbmc.python.module':
                self.module_lib = ext.get('library') or '.'
                if self.main_type == 'other':
                    self.main_type = 'module'
            elif point == 'xbmc.python.script' and self.main_type == 'other':
                self.main_type = 'script'
            elif point == 'xbmc.addon.repository':
                self.is_repo = True
                self.main_type = 'repository'
                for d in ext.findall('dir'):
                    info, datadir = d.find('info'), d.find('datadir')
                    if info is None or datadir is None:
                        continue
                    self.repo_dirs.append({
                        'info': (info.text or '').strip(),
                        'compressed': (info.get('compressed') or '').lower() == 'true',
                        'datadir': (datadir.text or '').strip(),
                        'zip': (datadir.get('zip') or 'true').lower() == 'true',
                        'min': d.get('minversion') or '',
                        'max': d.get('maxversion') or '',
                    })
            elif point in ('xbmc.addon.metadata', 'kodi.addon.metadata'):
                for tag in ('summary', 'description'):
                    best = None
                    for e in ext.findall(tag):
                        if best is None or (e.get('lang') or '').lower().startswith('en'):
                            best = e
                    if best is not None and best.text:
                        setattr(self, tag, best.text.strip())
                assets = ext.find('assets')
                if assets is not None:
                    ic, fa = assets.find('icon'), assets.find('fanart')
                    if ic is not None and ic.text:
                        icon_rel = ic.text.strip()
                    if fa is not None and fa.text:
                        fanart_rel = fa.text.strip()
        icon = os.path.join(path, icon_rel)
        fanart = os.path.join(path, fanart_rel)
        self.icon = icon if os.path.isfile(icon) else ''
        self.fanart = fanart if os.path.isfile(fanart) else ''

    @property
    def runnable(self):
        return self.plugin_script is not None and not self.py2

    def to_json(self):
        return {
            'id': self.id, 'name': self.name, 'version': self.version, 'type': self.main_type,
            'provides': self.provides, 'icon': self.icon, 'fanart': self.fanart,
            'summary': self.summary, 'description': self.description, 'author': self.author,
            'runnable': self.runnable, 'py2': self.py2, 'requires': self.requires,
            'has_settings': os.path.isfile(os.path.join(self.path, 'resources', 'settings.xml')),
            'missing': [],
        }


class AddonStore(object):
    def __init__(self, root):
        self.root = root
        os.makedirs(root, exist_ok=True)
        self.addons = {}
        self._added_paths = []
        self._lock = threading.RLock()
        self.scan()

    def scan(self):
        with self._lock:
            self.addons = {}
            for name in sorted(os.listdir(self.root)):
                p = os.path.join(self.root, name)
                if os.path.isfile(os.path.join(p, 'addon.xml')):
                    try:
                        a = Addon(p)
                        self.addons[a.id] = a
                    except Exception:
                        continue
            self._refresh_syspath()

    def _refresh_syspath(self):
        for p in self._added_paths:
            while p in sys.path:
                sys.path.remove(p)
        self._added_paths = []
        for a in self.addons.values():
            if a.module_lib is not None:
                p = os.path.normpath(os.path.join(a.path, a.module_lib))
                if os.path.isdir(p):
                    sys.path.append(p)
                    self._added_paths.append(p)

    def get(self, addon_id):
        return self.addons.get(addon_id)

    def list(self, kind='all'):
        out = []
        for a in self.addons.values():
            if kind == 'video' and not (a.runnable and ('video' in a.provides or not a.provides)):
                continue
            if kind == 'plugin' and a.main_type != 'plugin':
                continue
            d = a.to_json()
            d['missing'] = self.missing(a.id)
            out.append(d)
        out.sort(key=lambda d: d['name'].lower())
        return out

    def missing(self, addon_id, _seen=None):
        seen = _seen if _seen is not None else set()
        a = self.addons.get(addon_id)
        missing = []
        if a is None or addon_id in seen:
            return missing
        seen.add(addon_id)
        for r in a.requires:
            rid = r['id']
            if rid in BUILTIN_IDS or rid.startswith(BUILTIN_PREFIXES) or r['optional']:
                continue
            if rid not in self.addons:
                if rid not in missing:
                    missing.append(rid)
            else:
                for m in self.missing(rid, seen):
                    if m not in missing:
                        missing.append(m)
        return missing

    def install_zip(self, zip_path):
        with zipfile.ZipFile(zip_path) as z:
            names = z.namelist()
            roots = [n for n in names if n.endswith('addon.xml') and n.count('/') <= 1
                     and not n.startswith('__MACOSX')]
            if not roots:
                raise ValueError('addon.xml not found in the zip file')
            roots.sort(key=lambda n: n.count('/'))
            prefix = roots[0][:-len('addon.xml')]
            addon_id = None
            try:
                addon_id = ET.fromstring(z.read(roots[0])).get('id')
            except ET.ParseError:
                pass
            if not addon_id:
                raise ValueError('invalid addon.xml')
            dest = os.path.join(self.root, addon_id)
            with self._lock:
                # Merge into an existing install (if any) instead of wiping it:
                # split zips for the same add-on id (for example the Stream4Me
                # installer zip from the project site and the stable zip from
                # GitHub) must be installable one after the other to produce
                # a complete add-on.
                os.makedirs(dest, exist_ok=True)
                real_dest = os.path.realpath(dest)
                for info in z.infolist():
                    if not info.filename.startswith(prefix) or info.filename == prefix:
                        continue
                    rel = info.filename[len(prefix):]
                    target = os.path.realpath(os.path.join(dest, rel))
                    if not (target == real_dest or target.startswith(real_dest + os.sep)):
                        continue  # zip-slip protection
                    if info.is_dir():
                        os.makedirs(target, exist_ok=True)
                    else:
                        os.makedirs(os.path.dirname(target), exist_ok=True)
                        with z.open(info) as src, open(target, 'wb') as out:
                            shutil.copyfileobj(src, out)
        self.scan()
        return self.addons[addon_id]

    def install_dir(self, src_dir):
        """Copy a plain add-on directory (used for the bundled demo add-on)."""
        a = Addon(src_dir)
        dest = os.path.join(self.root, a.id)
        with self._lock:
            if os.path.isdir(dest):
                shutil.rmtree(dest, ignore_errors=True)
            shutil.copytree(src_dir, dest)
        self.scan()
        return self.addons[a.id]

    def remove(self, addon_id):
        with self._lock:
            a = self.addons.get(addon_id)
            if a is None:
                return False
            shutil.rmtree(a.path, ignore_errors=True)
            self.scan()
            return True
