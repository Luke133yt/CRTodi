"""CRTodi add-on host entry point.

Started by the Flutter app (through serious_python on every platform, or directly
with a system Python on desktop during development). Configuration comes from the
environment:

  CRTODI_DATA   writable folder used as Kodi's "special://home"
  CRTODI_PORT   TCP port to listen on (127.0.0.1)
  CRTODI_TOKEN  shared secret that the app sends in X-CRTodi-Token
"""

import os
import sys

# When run via embedded Python (serious_python), __file__ may not be defined
# and sys.argv[0] may be '-c'. The app directory is added to PYTHONPATH by
# serious_python, so we can locate it via an importable package.
try:
    import crtodi_host
    HERE = os.path.dirname(os.path.dirname(crtodi_host.__file__))
except Exception:
    # Fallback for development (system Python): use __file__ or sys.argv[0]
    if '__file__' in globals():
        HERE = os.path.dirname(os.path.abspath(__file__))
    else:
        HERE = os.path.dirname(os.path.abspath(sys.argv[0]))

SHIM = os.path.join(HERE, 'kodi')
for p in (HERE, SHIM):
    if p not in sys.path:
        sys.path.insert(0, p)

try:  # CA bundle for HTTPS on platforms without a system store (embedded Android Python)
    import certifi
    os.environ.setdefault('SSL_CERT_FILE', certifi.where())
except Exception:
    pass


def main():
    from crtodi_host.server import Host, serve
    data = os.environ.get('CRTODI_DATA') or os.path.join(os.getcwd(), 'kodi_data')
    port = int(os.environ.get('CRTODI_PORT') or 8765)
    token = os.environ.get('CRTODI_TOKEN') or 'dev'
    host = Host(data, SHIM, token, demo_dir=os.path.join(HERE, 'demo_addon'))
    serve(host, port)


if __name__ == '__main__':
    main()
