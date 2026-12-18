#!/usr/bin/env python3
"""CRTodi build helper.

  python3 tool/build.py setup            # flutter create + Android overrides + pub get
  python3 tool/build.py apk              # setup + bundle Python host + release APK
  python3 tool/build.py desktop          # bundle Python host + desktop build for this OS
  python3 tool/build.py package-python   # only (re)create app/app.zip

Needs: Flutter >= 3.27 on PATH, Python 3 (for packaging), and for Android the
Android SDK (flutter doctor must be green).
"""
import os, re, shutil, subprocess, sys, zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
os.chdir(ROOT)
PYVER = "3.13"
# serious_python reads these while building
os.environ.setdefault("SERIOUS_PYTHON_VERSION", PYVER)


def run(*cmd, env=None):
    # Resolve the first command explicitly: on Windows, tools such as Flutter
    # and Dart are .bat shims, and plain CreateProcess / cmd lookup can miss
    # them depending on PATH and PATHEXT.
    exe = shutil.which(str(cmd[0])) or str(cmd[0])
    argv = [exe] + [str(c) for c in cmd[1:]]
    print("+", " ".join(map(str, cmd)))
    e = dict(os.environ)
    if env:
        e.update(env)
    shell = os.name == "nt"
    subprocess.run(argv, check=True, env=e, shell=shell)


def have(tool):
    return shutil.which(tool) is not None


def setup():
    if not have("flutter"):
        sys.exit("Flutter is not on PATH. Install it from https://docs.flutter.dev/get-started/install")
    if not (ROOT / "android").exists():
        run("flutter", "create", ".", "--project-name", "crtodi", "--org", "dev.crtodi",
            "--platforms", "android," + {"win32": "windows", "darwin": "macos"}.get(sys.platform, "linux"))
        # `flutter create` adds its counter template test when test/ has no
        # widget_test.dart; it references the template app and breaks analyze/test.
        template_test = ROOT / "test/widget_test.dart"
        if template_test.exists():
            template_test.unlink()
    # --- Android overrides -------------------------------------------------
    ov = ROOT / "android_overrides"
    main = ROOT / "android/app/src/main"
    shutil.copy(ov / "AndroidManifest.xml", main / "AndroidManifest.xml")
    shutil.copytree(ov / "res", main / "res", dirs_exist_ok=True)
    for name in ("build.gradle.kts", "build.gradle"):
        g = ROOT / "android/app" / name
        if not g.exists():
            continue
        s = g.read_text()
        s = re.sub(r"minSdk\s*=?\s*flutter\.minSdkVersion", "minSdk = 24", s)
        if "useLegacyPackaging" not in s:
            s = re.sub(r"android\s*\{", "android {\n    packaging {\n        jniLibs {\n            useLegacyPackaging = true\n        }\n    }\n", s, count=1)
        g.write_text(s)
    ensure_zip()
    run("flutter", "pub", "get")
    print("\nSetup done. Next: python3 tool/build.py apk\n")


def ensure_zip():
    """pubspec lists app/app.zip: create an empty placeholder so dev builds work
    (the desktop dev mode then falls back to python3 + python_host/)."""
    z = ROOT / "app/app.zip"
    z.parent.mkdir(exist_ok=True)
    if not z.exists():
        with zipfile.ZipFile(z, "w") as f:
            f.writestr("placeholder.txt", "run: python3 tool/build.py package-python")


def package_python(platform):
    """Bundle python_host (+ certifi) with serious_python.

    serious_python >= 6 stages the processed app into SERIOUS_PYTHON_APP and the
    pip-installed packages into SERIOUS_PYTHON_SITE_PACKAGES. Both variables must
    also be present during `flutter build`, because the platform build scripts
    (Android Gradle, Windows/Linux CMake, macOS/iOS podspec) bundle those dirs.
    """
    app = ROOT / "build/python_app"
    site = ROOT / "build/site-packages"
    app.mkdir(parents=True, exist_ok=True)
    site.mkdir(parents=True, exist_ok=True)
    env = {
        "SERIOUS_PYTHON_APP": str(app),
        "SERIOUS_PYTHON_SITE_PACKAGES": str(site),
    }
    run("dart", "run", "serious_python:main", "package", "python_host",
        "-p", platform, "-r", "certifi", env=env)
    return env


def apk():
    setup()
    env = package_python("Android")
    run("flutter", "build", "apk", "--release", env=env)
    out = ROOT / "build/app/outputs/flutter-apk/app-release.apk"
    print(f"\nAPK ready: {out}\n")


def desktop():
    setup()
    plat = {"win32": "Windows", "darwin": "Darwin", "linux": "Linux"}[sys.platform]
    env = package_python(plat)
    target = {"win32": "windows", "darwin": "macos", "linux": "linux"}[sys.platform]
    run("flutter", "build", target, "--release", env=env)


if __name__ == "__main__":
    cmd = sys.argv[1] if len(sys.argv) > 1 else "help"
    if cmd == "setup":
        setup()
    elif cmd == "apk":
        apk()
    elif cmd == "desktop":
        desktop()
    elif cmd == "package-python":
        package_python(sys.argv[2] if len(sys.argv) > 2 else "Android")
    else:
        print(__doc__)