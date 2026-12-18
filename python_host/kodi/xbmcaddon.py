"""xbmcaddon backed by the CRTodi add-on store."""

import os

import _ctx
import _settings


class Addon(object):
    def __init__(self, id=None):
        inv = _ctx.current()
        self._id = id or getattr(inv, 'addon_id', '') or ''
        self._info = _ctx.store.get(self._id) if _ctx.store is not None else None
        if self._info is None:
            self._info = _ctx.virtual(self._id)
        self._strings = None

    # ---- info
    def getAddonInfo(self, id):
        a = self._info
        key = (id or '').lower()
        if key == 'id':
            return a.id
        if key == 'name':
            return a.name
        if key == 'version':
            return a.version
        if key in ('path', 'libpath'):
            return a.path
        if key == 'profile':
            return _settings.profile_dir(a.id) + os.sep
        if key == 'author':
            return a.author
        if key == 'summary':
            return a.summary
        if key == 'description':
            return a.description
        if key == 'icon':
            return a.icon
        if key == 'fanart':
            return a.fanart
        if key == 'type':
            return a.main_type
        if key in ('changelog', 'disclaimer', 'stars', 'broken', 'dependencies'):
            return ''
        return ''

    def getLocalizedString(self, id):
        if self._strings is None:
            self._strings = _settings.load_strings(self._info.path)
        return self._strings.get(int(id), '')

    # ---- settings
    def _vals(self):
        return _settings.effective(self._info.id, self._info.path)

    def getSetting(self, id):
        return str(self._vals().get(id, ''))

    def getSettingString(self, id):
        return self.getSetting(id)

    def getSettingBool(self, id):
        return self.getSetting(id).strip().lower() in ('true', '1', 'yes')

    def getSettingInt(self, id):
        try:
            return int(float(self.getSetting(id) or 0))
        except ValueError:
            return 0

    def getSettingNumber(self, id):
        try:
            return float(self.getSetting(id) or 0)
        except ValueError:
            return 0.0

    def setSetting(self, id, value):
        vals = _settings.read_values(self._info.id)
        if isinstance(value, bool):
            value = 'true' if value else 'false'
        vals[id] = str(value)
        _settings.write_values(self._info.id, vals)

    def setSettingString(self, id, value):
        self.setSetting(id, value)
        return True

    def setSettingBool(self, id, value):
        self.setSetting(id, bool(value))
        return True

    def setSettingInt(self, id, value):
        self.setSetting(id, int(value))
        return True

    def setSettingNumber(self, id, value):
        self.setSetting(id, float(value))
        return True

    def openSettings(self):
        _ctx.current().notify(heading=self._info.name,
                              message='Open the add-on settings from the CRTodi settings menu.')
