"""DRM is not available in CRTodi; this stub only keeps imports working."""


class CryptoSession(object):
    def __init__(self, *a, **k):
        pass

    def __getattr__(self, name):
        return lambda *a, **k: b''


def getSupportedLevels():
    return []
