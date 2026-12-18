import gzip
import io
import os
import re
import urllib.parse
import urllib.request

UA = 'Kodi/20.5 (Linux; Android 13) App_Bitness/64 Version/20.5-Git:crtodi'


def http_get(url, timeout=30, headers=None):
    req = urllib.request.Request(url, headers={'User-Agent': UA, **(headers or {})})
    with urllib.request.urlopen(req, timeout=timeout) as r:
        data = r.read()
    if data[:2] == b'\x1f\x8b':
        data = gzip.GzipFile(fileobj=io.BytesIO(data)).read()
    return data


def download(url, dest, timeout=120):
    req = urllib.request.Request(url, headers={'User-Agent': UA})
    os.makedirs(os.path.dirname(dest) or '.', exist_ok=True)
    with urllib.request.urlopen(req, timeout=timeout) as r, open(dest, 'wb') as f:
        while True:
            chunk = r.read(1 << 16)
            if not chunk:
                break
            f.write(chunk)
    return dest


def version_key(v):
    return tuple(int(x) for x in re.findall(r'\d+', v or '0')) or (0,)


def split_url_headers(url):
    """Kodi style 'http://x/y.mp4|User-Agent=foo&Referer=bar' -> (url, {headers})."""
    if not isinstance(url, str) or '|' not in url or url.startswith('plugin://'):
        return url, {}
    base, _, rest = url.partition('|')
    headers = {}
    for part in rest.split('&'):
        if '=' in part:
            k, _, v = part.partition('=')
            k = urllib.parse.unquote(k).strip()
            if k:
                headers[k] = urllib.parse.unquote(v)
    return base, headers


def parse_plugin_url(url):
    p = urllib.parse.urlsplit(url)
    path = p.path or '/'
    base = 'plugin://%s%s' % (p.netloc, path)
    return p.netloc, base, ('?' + p.query) if p.query else ''
