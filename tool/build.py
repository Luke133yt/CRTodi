#!/usr/bin/env python3
"""CRTodi build helper.

  python3 tool/build.py setup            # flutter create (all platforms) + patches + pub get
  python3 tool/build.py apk              # Android APK (phone + Android TV)
  python3 tool/build.py windows          # Windows desktop release (run on Windows)
  python3 tool/build.py windows-installer # Windows installer (run on Windows, needs Inno Setup)
  python3 tool/build.py linux            # Linux desktop release (run on Linux)
  python3 tool/build.py macos            # macOS release (run on macOS)
  python3 tool/build.py ios              # unsigned iOS IPA (run on macOS + Xcode)
  python3 tool/build.py desktop          # desktop release for the current OS
  python3 tool/build.py package-python [Android|iOS|Darwin|Windows|Linux]

Needs: Flutter >= 3.27 on PATH, Python 3 (for packaging), and the toolchain for
the target platform (Android SDK, Visual Studio, clang/cmake/GTK + libmpv,
or Xcode). `flutter doctor` should be green for the current OS.
For Windows installer: Inno Setup 6 (iscc) on PATH.
"""
import json, os, plistlib, re, shutil, subprocess, sys, zipfile
from pathlib import Path


def get_version():
    """Read version from pubspec.yaml (e.g., '1.0.3+4' -> '1.0.3')."""
    pubspec = ROOT / "pubspec.yaml"
    if pubspec.exists():
        for line in pubspec.read_text(encoding="utf-8").splitlines():
            line = line.strip()
            if line.startswith("version:"):
                ver = line.split(":", 1)[1].strip().split("+")[0].strip()
                if ver:
                    return ver
    return "1.0.0"

ROOT = Path(__file__).resolve().parent.parent
os.chdir(ROOT)
PYVER = "3.13"
# serious_python reads this while packaging and again while building
os.environ.setdefault("SERIOUS_PYTHON_VERSION", PYVER)
BUNDLE_ID = "dev.crtodi.crtodi"
PLATFORMS = ("android", "ios", "linux", "macos", "windows")

HOST_TARGET = {"win32": "windows", "darwin": "macos", "linux": "linux"}
FLUTTER_TARGET = {"windows": "windows", "linux": "linux", "macos": "macos"}
SERIOUS_PYTHON_PLATFORM = {
    "android": "Android",
    "ios": "iOS",
    "windows": "Windows",
    "linux": "Linux",
    "macos": "Darwin",
}


def run(*cmd, env=None):
    # Resolve the first command explicitly: on Windows, tools such as Flutter
    # and Dart are .bat shims, and plain CreateProcess / cmd lookup can miss
    # them depending on PATH and PATHEXT.
    exe = shutil.which(str(cmd[0])) or str(cmd[0])
    # Windows is case-insensitive, but shutil.which builds candidates from
    # PATHEXT (".EXE"). Dart's native-asset hook runner treats an executable
    # path ending in uppercase ".EXE" as missing its extension and appends
    # ".exe" again ("dart.EXE.exe"). Normalize the extension to lowercase.
    if os.name == "nt" and exe.lower().endswith(".exe"):
        exe = exe[:-4] + ".exe"
    argv = [exe] + [str(c) for c in cmd[1:]]
    print("+", " ".join(map(str, cmd)), flush=True)
    e = dict(os.environ)
    if env:
        e.update(env)
    shell = os.name == "nt"
    subprocess.run(argv, check=True, env=e, shell=shell)


def have(tool):
    return shutil.which(tool) is not None


def _write(path, text):
    path.write_text(text, encoding="utf-8", newline="\n")


def setup():
    if not have("flutter"):
        sys.exit("Flutter is not on PATH. Install it from https://docs.flutter.dev/get-started/install")
    # Create every platform folder in one go (Flutter bundles all templates on
    # every host OS), not only the host desktop platform.
    if any(not (ROOT / p).exists() for p in PLATFORMS):
        run("flutter", "create", ".", "--project-name", "crtodi", "--org", "dev.crtodi",
            "--platforms", ",".join(PLATFORMS))
        # `flutter create` adds its counter template test when test/ has no
        # widget_test.dart; it references the template app and breaks analyze/test.
        template_test = ROOT / "test/widget_test.dart"
        if template_test.exists():
            template_test.unlink()
    patch_android()
    patch_ios()
    patch_macos()
    patch_desktop()
    ensure_zip()
    run("flutter", "pub", "get")
    print("\nSetup done. Next: python3 tool/build.py apk|windows|linux|macos|ios\n")


# ----------------------------------------------------------------- Android ---
def patch_android():
    ov = ROOT / "android_overrides"
    main = ROOT / "android/app/src/main"
    shutil.copy(ov / "AndroidManifest.xml", main / "AndroidManifest.xml")
    shutil.copytree(ov / "res", main / "res", dirs_exist_ok=True)
    # Always use the canonical Gradle config (release signing with the
    # persistent keystore) and copy the keystore into the generated project;
    # flutter create on CI must never fall back to debug signing.
    gradle = ROOT / "android/app/build.gradle.kts"
    canonical = ov / "build.gradle.kts"
    if gradle.exists() and canonical.exists():
        shutil.copy(canonical, gradle)
    ks_src = ov / "keystore/crtodi-release.keystore"
    ks_dst = ROOT / "android/app/keystore/crtodi-release.keystore"
    if ks_src.exists():
        ks_dst.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(ks_src, ks_dst)
    for name in ("build.gradle.kts", "build.gradle"):
        g = ROOT / "android/app" / name
        if not g.exists():
            continue
        s = g.read_text(encoding="utf-8")
        s = re.sub(r"minSdk\s*=?\s*flutter\.minSdkVersion", "minSdk = 24", s)
        if "useLegacyPackaging" not in s:
            s = re.sub(r"android\s*\{", "android {\n    packaging {\n        jniLibs {\n            useLegacyPackaging = true\n        }\n    }\n", s, count=1)
        _write(g, s)


# --------------------------------------------------------------------- iOS ---
def patch_ios():
    info_path = ROOT / "ios/Runner/Info.plist"
    info = plistlib.loads(info_path.read_bytes())
    info["CFBundleDisplayName"] = "CRTodi"
    info["CFBundleName"] = "CRTodi"
    # file_picker (FileType.image / FileType.video) uses the photo library picker.
    info["NSPhotoLibraryUsageDescription"] = (
        "CRTodi uses your photo library to choose images such as channel watermarks and adverts.")
    # Sync between devices discovers peers over UDP broadcast / HTTP on the LAN.
    info["NSLocalNetworkUsageDescription"] = (
        "CRTodi uses your local network to sync watch history and YourTV channels "
        "between your devices on the same Wi-Fi.")
    info_path.write_bytes(plistlib.dumps(info))

    framework_info = ROOT / "ios/Flutter/AppFrameworkInfo.plist"
    if framework_info.exists():
        d = plistlib.loads(framework_info.read_bytes())
        if "MinimumOSVersion" in d:
            d["MinimumOSVersion"] = "15.0"
            framework_info.write_bytes(plistlib.dumps(d))

    # serious_python's Python runtime requires iOS 15+.
    pbx_path = ROOT / "ios/Runner.xcodeproj/project.pbxproj"
    pbx = pbx_path.read_text(encoding="utf-8")
    pbx = re.sub(r"IPHONEOS_DEPLOYMENT_TARGET = [\d.]+;", "IPHONEOS_DEPLOYMENT_TARGET = 15.0;", pbx)
    _write(pbx_path, pbx)


# ------------------------------------------------------------------- macOS ---
def patch_macos():
    cfg_path = ROOT / "macos/Runner/Configs/AppInfo.xcconfig"
    cfg = cfg_path.read_text(encoding="utf-8")
    cfg = re.sub(r"(?m)^PRODUCT_NAME\s*=.*$", "PRODUCT_NAME = CRTodi", cfg)
    _write(cfg_path, cfg)

    # serious_python's Python runtime requires macOS 12+.
    pbx_path = ROOT / "macos/Runner.xcodeproj/project.pbxproj"
    pbx = pbx_path.read_text(encoding="utf-8")
    pbx = re.sub(r"MACOSX_DEPLOYMENT_TARGET = [\d.]+;", "MACOSX_DEPLOYMENT_TARGET = 12.0;", pbx)
    _write(pbx_path, pbx)

    # Sandboxed macOS apps need explicit entitlements for networking (internet
    # + local Python host on loopback + LAN sync) and for open/save panels.
    for name in ("DebugProfile.entitlements", "Release.entitlements"):
        ent_path = ROOT / "macos/Runner" / name
        ent = plistlib.loads(ent_path.read_bytes())
        ent["com.apple.security.app-sandbox"] = True
        ent["com.apple.security.network.client"] = True
        ent["com.apple.security.network.server"] = True
        ent["com.apple.security.files.user-selected.read-write"] = True
        ent_path.write_bytes(plistlib.dumps(ent))


# -------------------------------------------------------- Windows / Linux ----
def patch_desktop():
    main_cpp = ROOT / "windows/runner/main.cpp"
    if main_cpp.exists():
        s = main_cpp.read_text(encoding="utf-8")
        s = s.replace('window.Create(L"crtodi"', 'window.Create(L"CRTodi"')
        _write(main_cpp, s)
    app_cc = ROOT / "linux/runner/my_application.cc"
    if app_cc.exists():
        s = app_cc.read_text(encoding="utf-8")
        s = s.replace('gtk_header_bar_set_title(header_bar, "crtodi")',
                      'gtk_header_bar_set_title(header_bar, "CRTodi")')
        s = s.replace('gtk_window_set_title(window, "crtodi")',
                      'gtk_window_set_title(window, "CRTodi")')
        _write(app_cc, s)
    # Use the current branding logo for the Windows app icon (Runner.rc
    # references resources\app_icon.ico).
    icon_src = ROOT / "assets/branding/logo.ico"
    icon_dst = ROOT / "windows/runner/resources/app_icon.ico"
    if icon_src.exists() and icon_dst.exists():
        shutil.copy2(icon_src, icon_dst)


def ensure_zip():
    """pubspec lists app/app.zip: create an empty placeholder so dev builds work
    (the desktop dev mode then falls back to python3 + python_host/)."""
    z = ROOT / "app/app.zip"
    z.parent.mkdir(exist_ok=True)
    if not z.exists():
        with zipfile.ZipFile(z, "w") as f:
            f.writestr("placeholder.txt", "run: python3 tool/build.py package-python")


def _flutter_root():
    exe = shutil.which("flutter") or "flutter"
    try:
        out = subprocess.check_output([exe, "--version", "--machine"], text=True,
                                      stderr=subprocess.DEVNULL)
        return Path(json.loads(out)["flutterRoot"])
    except Exception:
        return None


def ensure_podfile(target):
    """Create (or fix) the CocoaPods Podfile for iOS/macOS.

    media_kit only ships podspecs, so Flutter uses both SwiftPM (serious_python)
    and CocoaPods. Flutter's stock iOS Podfile has `platform :ios` commented
    out and serious_python needs iOS 15 / macOS 12, so write it ourselves before
    the Xcode build (the Flutter tool keeps an existing Podfile and adds the
    Pods xcconfig includes during the build).
    """
    podfile = ROOT / target / "Podfile"
    if not podfile.exists():
        root = _flutter_root()
        tpl_name = "Podfile-ios" if target == "ios" else "Podfile-macos"
        tpl = root / "packages/flutter_tools/templates/cocoapods" / tpl_name if root else None
        if not tpl or not tpl.exists():
            sys.exit(f"Cannot find Flutter's {tpl_name} template to create {podfile}")
        _write(podfile, tpl.read_text(encoding="utf-8"))
    text = podfile.read_text(encoding="utf-8")
    if target == "ios":
        line, pattern = "platform :ios, '15.0'", r"(?m)^\s*#?\s*platform :ios.*$"
    else:
        line, pattern = "platform :osx, '12.0'", r"(?m)^\s*#?\s*platform :osx.*$"
    if re.search(pattern, text):
        text = re.sub(pattern, line, text, count=1)
    else:
        text = line + "\n\n" + text
    _write(podfile, text)


# ------------------------------------------------------------------ Python ---
def package_python(platform):
    """Bundle python_host (+ certifi) with serious_python.

    serious_python >= 6 stages the processed app into SERIOUS_PYTHON_APP and the
    pip-installed packages into SERIOUS_PYTHON_SITE_PACKAGES. Both variables must
    also be present during `flutter build`, because the platform build scripts
    (Android Gradle, Windows/Linux CMake, macOS/iOS podspec/SPM) bundle those dirs.
    """
    app = ROOT / "build/python_app"
    site = ROOT / "build/site-packages"
    app.mkdir(parents=True, exist_ok=True)
    site.mkdir(parents=True, exist_ok=True)
    env = {
        "SERIOUS_PYTHON_APP": str(app),
        "SERIOUS_PYTHON_SITE_PACKAGES": str(site),
    }
    if platform == "iOS":
        env["SERIOUS_PYTHON_BUNDLE_ID"] = BUNDLE_ID
    run("dart", "run", "serious_python:main", "package", "python_host",
        "-p", platform, "-r", "certifi", env=env)
    if platform in ("iOS", "Darwin"):
        # `package` stages the Python runtime into serious_python_darwin's
        # SwiftPM package and writes a cache-bust key; SwiftPM reads it as
        # SP_NATIVE_SET from the environment during `flutter build`.
        key_file = ROOT / "build/.serious_python_spm_key"
        if key_file.exists():
            env["SP_NATIVE_SET"] = key_file.read_text(encoding="utf-8").strip()
    return env


# ------------------------------------------------------------------ builds ---
def apk():
    setup()
    env = package_python("Android")
    run("flutter", "build", "apk", "--release", env=env)
    out = ROOT / "build/app/outputs/flutter-apk/app-release.apk"
    print(f"\nAPK ready: {out}\n")


def _require_host(target):
    host = HOST_TARGET.get(sys.platform, sys.platform)
    if host != target:
        sys.exit(f"{target} builds must be run on {target} (current host: {host}).")


def desktop(target=None):
    target = target or HOST_TARGET.get(sys.platform)
    if target not in FLUTTER_TARGET:
        sys.exit(f"Unsupported desktop target: {sys.platform}")
    _require_host(target)
    setup()
    if target == "macos":
        ensure_podfile(target)
    env = package_python(SERIOUS_PYTHON_PLATFORM[target])
    run("flutter", "build", FLUTTER_TARGET[target], "--release", env=env)
    if target == "windows":
        print(f"\nWindows build ready: {ROOT / 'build/windows/x64/runner/Release'}\n")
    elif target == "linux":
        print(f"\nLinux build ready: {ROOT / 'build/linux/x64/release/bundle'}\n")
    else:
        print(f"\nmacOS app ready: {ROOT / 'build/macos/Build/Products/Release/CRTodi.app'}\n")


def ios():
    _require_host("macos")
    setup()
    ensure_podfile("ios")
    env = package_python("iOS")
    run("flutter", "build", "ios", "--release", "--no-codesign", env=env)
    app = ROOT / "build/ios/iphoneos/Runner.app"
    if not app.exists():
        sys.exit(f"iOS build did not produce {app}")
    ipa_dir = ROOT / "build/ios/ipa"
    payload = ipa_dir / "Payload"
    shutil.rmtree(payload, ignore_errors=True)
    payload.mkdir(parents=True)
    shutil.copytree(app, payload / "Runner.app", symlinks=True)
    out = ipa_dir / "CRTodi-ios-unsigned.ipa"
    if out.exists():
        out.unlink()
    run("ditto", "-c", "-k", "--sequesterRsrc", "--keepParent", str(payload), str(out))
    print(f"\nUnsigned iOS IPA ready: {out}")
    print("Sign it with your Apple developer certificate (Xcode, Sideloadly, AltStore...) to install on a device.\n")


def windows_installer():
    """Create Windows installer using Inno Setup."""
    _require_host("windows")
    if not have("iscc"):
        sys.exit("Inno Setup (iscc) not found on PATH. Install it from https://jrsoftware.org/isinfo.php")
    # Build the app first
    desktop("windows")
    # Update version in ISS file
    iss = ROOT / "tool/inno_setup.iss"
    if not iss.exists():
        sys.exit(f"Inno Setup script not found: {iss}")
    content = iss.read_text(encoding="utf-8")
    content = re.sub(r'#define MyAppVersion\s+"[^"]+"', f'#define MyAppVersion "{get_version()}"', content)
    iss.write_text(content, encoding="utf-8")
    # Run Inno Setup compiler
    dist = ROOT / "dist"
    dist.mkdir(exist_ok=True)
    run("iscc", str(iss))
    # Find the generated installer
    installers = list(dist.glob("CRTodi-*-windows-x64-setup.exe"))
    if installers:
        print(f"\nWindows installer ready: {installers[0]}\n")
    else:
        print("\nWarning: installer not found in dist/\n")


if __name__ == "__main__":
    cmd = sys.argv[1] if len(sys.argv) > 1 else "help"
    if cmd == "setup":
        setup()
    elif cmd == "apk":
        apk()
    elif cmd in ("windows", "linux", "macos"):
        desktop(cmd)
    elif cmd == "windows-installer":
        windows_installer()
    elif cmd == "desktop":
        desktop()
    elif cmd == "ios":
        ios()
    elif cmd == "package-python":
        package_python(sys.argv[2] if len(sys.argv) > 2 else "Android")
    else:
        print(__doc__)
