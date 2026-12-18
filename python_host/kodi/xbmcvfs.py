"""xbmcvfs on top of the normal filesystem."""

import os
import shutil

import _ctx


def translatePath(path):
    return _ctx.translate(path)


def _p(path):
    return _ctx.translate(path)


def exists(path):
    return os.path.exists(_p(path))


def mkdir(path):
    try:
        os.mkdir(_p(path))
        return True
    except OSError:
        return False


def mkdirs(path):
    try:
        os.makedirs(_p(path), exist_ok=True)
        return True
    except OSError:
        return False


def rmdir(path, force=False):
    try:
        if force:
            shutil.rmtree(_p(path))
        else:
            os.rmdir(_p(path))
        return True
    except OSError:
        return False


def delete(path):
    try:
        os.remove(_p(path))
        return True
    except OSError:
        return False


def copy(source, destination):
    try:
        shutil.copyfile(_p(source), _p(destination))
        return True
    except OSError:
        return False


def rename(file, newFile):
    try:
        os.rename(_p(file), _p(newFile))
        return True
    except OSError:
        return False


def listdir(path):
    real = _p(path)
    dirs, files = [], []
    try:
        for n in sorted(os.listdir(real)):
            (dirs if os.path.isdir(os.path.join(real, n)) else files).append(n)
    except OSError:
        pass
    return dirs, files


def makeLegalFilename(filename, fatX=None):
    import re
    return re.sub(r'[<>:"/\\|?*]', '_', filename)


def validatePath(path):
    return path


class Stat(object):
    def __init__(self, path):
        self._st = os.stat(_p(path))

    def st_size(self):
        return self._st.st_size

    def st_mtime(self):
        return self._st.st_mtime

    def st_mode(self):
        return self._st.st_mode


class File(object):
    def __init__(self, filepath, mode='r'):
        self._path = _p(filepath)
        m = 'r' if mode in ('r', '') else mode
        if 'b' not in m:
            m += 'b'
        if m.startswith('w') or m.startswith('a'):
            os.makedirs(os.path.dirname(self._path) or '.', exist_ok=True)
        self._f = open(self._path, m)

    def read(self, numBytes=0):
        data = self._f.read(numBytes) if numBytes else self._f.read()
        return data.decode('utf-8', 'replace') if isinstance(data, bytes) else data

    def readBytes(self, numBytes=0):
        data = self._f.read(numBytes) if numBytes else self._f.read()
        return bytearray(data)

    def write(self, data):
        if isinstance(data, str):
            data = data.encode('utf-8')
        self._f.write(bytes(data))
        return True

    def size(self):
        return os.path.getsize(self._path)

    def seek(self, seekBytes, iWhence=0):
        self._f.seek(seekBytes, iWhence)
        return self._f.tell()

    def tell(self):
        return self._f.tell()

    def close(self):
        self._f.close()

    def __enter__(self):
        return self

    def __exit__(self, *a):
        self.close()
