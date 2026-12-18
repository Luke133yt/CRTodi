"""Built-in stand-in for script.module.inputstreamhelper.

CRTodi plays HLS/DASH/progressive streams with mpv. DRM (Widevine) streams are not
supported, but add-ons that merely *import* this helper keep working.
"""


class Helper(object):
    def __init__(self, protocol, drm=None):
        self.protocol = protocol
        self.drm = drm

    def check_inputstream(self):
        return True

    def inputstream_addon(self):
        return 'inputstream.adaptive'

    def __getattr__(self, name):
        return lambda *a, **k: True
