"""Kodi repository support: add a repo zip, browse its add-ons, install with dependencies."""

import json
import os
import tempfile
import threading
import time
import xml.etree.ElementTree as ET

from . import util

KODI_REPO = {
    'id': 'repository.xbmc.org', 'name': 'Kodi official add-ons',
    'info': 'https://mirrors.kodi.tv/addons/omega/addons.xml.gz',
    'datadir': 'https://mirrors.kodi.tv/addons/omega/', 'zip': True,
}


def _entry_from_xml(el, repo_id):
    types, provides = set(), []
    for ext in el.findall('extension'):
        p = ext.get('point') or ''
        if p == 'xbmc.python.pluginsource':
            types.add('plugin')
            prov = ext.find('provides')
            if prov is not None and prov.text:
                provides = prov.text.split()
        elif p == 'xbmc.python.module':
            types.add('module')
        elif p == 'xbmc.addon.repository':
            types.add('repository')
    summary = ''
    for ext in el.findall('extension'):
        if (ext.get('point') or '').endswith('addon.metadata'):
            for s in ext.findall('summary'):
                if s.text and (not summary or (s.get('lang') or '').startswith('en')):
                    summary = s.text.strip()
    kind = 'other'
    if 'plugin' in types:
        kind = 'video' if ('video' in provides or not provides) else 'plugin'
    elif 'module' in types:
        kind = 'module'
    elif 'repository' in types:
        kind = 'repository'
    return {
        'id': el.get('id'), 'name': el.get('name') or el.get('id'),
        'version': el.get('version') or '0', 'kind': kind, 'summary': summary,
        'provider': el.get('provider-name') or '', 'repo': repo_id,
        'requires': [i.get('addon') for i in el.findall('requires/import') if i.get('addon')],
    }


class RepoStore(object):
    def __init__(self, data_dir, store):
        self.path = os.path.join(data_dir, 'repos.json')
        self.store = store
        self.repos = []
        self._cache = {}
        self._lock = threading.RLock()
        self._load()

    # -------------------------------------------------------- persistence
    def _load(self):
        try:
            with open(self.path, 'r', encoding='utf-8') as f:
                self.repos = json.load(f)
        except (OSError, ValueError):
            self.repos = [dict(KODI_REPO)]
            self._save()

    def _save(self):
        with open(self.path, 'w', encoding='utf-8') as f:
            json.dump(self.repos, f, indent=1)

    def list(self):
        return list(self.repos)

    # -------------------------------------------------------- management
    def register_from_addon(self, addon):
        """Register the <dir> definitions of a repository add-on."""
        dirs = [d for d in addon.repo_dirs if d['info'] and d['datadir']]
        if not dirs:
            raise ValueError('The repository add-on has no usable <dir> entries')

        def fits(d):
            try:
                mn = util.version_key(d['min']) if d['min'] else (0,)
                mx = util.version_key(d['max']) if d['max'] else (999,)
                return mn <= (21,) and mx >= (20,)
            except Exception:
                return True
        chosen = [d for d in dirs if fits(d)] or dirs
        d = chosen[-1] if len(chosen) > 1 else chosen[0]
        repo = {'id': addon.id, 'name': addon.name, 'info': d['info'],
                'datadir': d['datadir'], 'zip': d['zip']}
        self.add(repo)
        return repo

    def add(self, repo):
        with self._lock:
            self.repos = [r for r in self.repos if r['id'] != repo['id']]
            self.repos.append(repo)
            self._cache.pop(repo['id'], None)
            self._save()

    def remove(self, repo_id):
        with self._lock:
            self.repos = [r for r in self.repos if r['id'] != repo_id]
            self._cache.pop(repo_id, None)
            self._save()

    # -------------------------------------------------------- indexes
    def index(self, repo):
        cached = self._cache.get(repo['id'])
        if cached and time.time() - cached[0] < 3600:
            return cached[1]
        data = util.http_get(repo['info'], timeout=60)
        root = ET.fromstring(data)
        entries = []
        for el in root.findall('addon'):
            if el.get('id'):
                entries.append(_entry_from_xml(el, repo['id']))
        self._cache[repo['id']] = (time.time(), entries)
        return entries

    def search(self, query='', kind='video', repo_id=None):
        q = (query or '').lower().strip()
        best = {}
        errors = []
        for repo in self.repos:
            if repo_id and repo['id'] != repo_id:
                continue
            try:
                entries = self.index(repo)
            except Exception as e:  # network errors must not hide other repos
                errors.append('%s: %s' % (repo['name'], e))
                continue
            for e in entries:
                if kind != 'all' and e['kind'] != kind:
                    continue
                if q and q not in e['name'].lower() and q not in e['id'].lower():
                    continue
                cur = best.get(e['id'])
                if cur is None or util.version_key(e['version']) > util.version_key(cur['version']):
                    best[e['id']] = e
        out = sorted(best.values(), key=lambda e: e['name'].lower())
        for e in out:
            e['installed'] = self.store.get(e['id']) is not None
        return out[:400], errors

    def find(self, addon_id):
        best = None
        for repo in self.repos:
            try:
                for e in self.index(repo):
                    if e['id'] == addon_id and (best is None or util.version_key(e['version'])
                                                > util.version_key(best[0]['version'])):
                        best = (e, repo)
            except Exception:
                continue
        return best

    # -------------------------------------------------------- install
    def install(self, addon_id, _seen=None):
        seen = _seen if _seen is not None else set()
        installed, unresolved = [], []
        if addon_id in seen:
            return installed, unresolved
        seen.add(addon_id)
        found = self.find(addon_id)
        if not found:
            return installed, [addon_id]
        entry, repo = found
        base = repo['datadir'] if repo['datadir'].endswith('/') else repo['datadir'] + '/'
        url = '%s%s/%s-%s.zip' % (base, addon_id, addon_id, entry['version'])
        tmp = os.path.join(tempfile.gettempdir(), 'crtodi_%s.zip' % addon_id)
        util.download(url, tmp)
        try:
            addon = self.store.install_zip(tmp)
        finally:
            try:
                os.remove(tmp)
            except OSError:
                pass
        installed.append(addon.id)
        if addon.is_repo:
            try:
                self.register_from_addon(addon)
            except ValueError:
                pass
        for dep in self.store.missing(addon.id):
            i2, u2 = self.install(dep, seen)
            installed += i2
            unresolved += u2
        return installed, unresolved
