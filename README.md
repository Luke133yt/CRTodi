<p align="center">
  <img src="assets/branding/logo.png" alt="CRTodi Logo" width="256" height="256">
</p>

<p align="center">
  <b>Kodi, with a CRT television soul.</b><br>
  A Flutter media centre that runs your Kodi video add-ons, wrapped in a modern Nuvio / Stremio style interface,
  and lets you build your own retro TV station.
</p>

<p align="center">
  <a href="https://github.com/Luke133yt/CRTodi/releases"><img alt="Releases" src="https://img.shields.io/github/v/release/Luke133yt/CRTodi?display_name=tag&style=flat-square"></a>
  <a href="https://github.com/Luke133yt/CRTodi/actions/workflows/build.yml"><img alt="Build" src="https://img.shields.io/github/actions/workflow/status/Luke133yt/CRTodi/build.yml?style=flat-square"></a>
  <a href="CommunityTV"><img alt="CommunityTV" src="https://img.shields.io/badge/Community-share_your_shows-4fe3c1?style=flat-square"></a>
  <a href="https://github.com/Luke133yt/CRTodi/releases"><img alt="Downloads" src="https://img.shields.io/github/downloads/Luke133yt/CRTodi/total?style=flat-square&color=4fe3c1&label=Total%20Downloads"></a>
  <a href="https://github.com/Luke133yt/CRTodi/releases/latest"><img alt="Latest Release Downloads" src="https://img.shields.io/github/downloads/Luke133yt/CRTodi/latest/total?style=flat-square&color=4fe3c1&label=Latest%20Downloads"></a>
</p>

---

## What is CRTodi?

**CRTodi** is a reworked, CRT-flavoured take on Kodi - hence the name: *Kodi* with a **CRT** heart. One Flutter
codebase gives you a single app for **Android phones, Android TV / Google TV / Fire TV, iPhone and iPad, Windows,
Linux and macOS**.
It runs existing **Kodi video add-ons** through an embedded Python host, presents them with a modern home screen
and player, and turns them into live television with **YourTV** and **GuideTV**.

> **A note on compatibility:** CRTodi rebuilds the Kodi add-on API in Flutter + Python. It is **not 100% compatible
> with every Kodi extension**. If an add-on fails to install or does not work properly, please report it to the
> maintainer by [opening an issue](https://github.com/Luke133yt/CRTodi/issues) with the add-on name and what happened
> — user reports are how compatibility improves.

## Features

### Home — Nuvio / Stremio style
- Hero banner with *Continue watching* / *Up next* / a highlighted recommendation.
- **Trending now** shows and movies from TMDB (bring your own free TMDB API key in Settings).
- **Continue watching**, **Up next** and **More like this** recommendations derived from your add-ons and watch history.
- **Your TV** channels and **Recently watched** rows.
- Tapping any trending or recommended title searches your installed on-demand add-ons, opens the matching
  show/movie listing (or plays it directly if it is a single item).
- When **Trakt** is connected, the personal Trakt recommendations replace the local recommendations. Trakt is only
  used for on-demand content — YourTV and LiveTV are never sent to Trakt.

### Add-ons and player
- Install Kodi video add-ons from a repository, a `.zip` file or a URL, with dependency resolution.
  The "Install from file" picker accepts several zips at once; they are installed in the chosen order
  (for example Stream4Me: the site zip first, then the stable zip from GitHub) and files are merged,
  so split zips for the same add-on produce one complete install.
- Browse add-ons like in Kodi; search entries (including Stream4Me's encoded search actions) open as folders.
- Modern player: audio and subtitle tracks, playback speed, aspect ratio, resume prompt, autoplay next episode.
- **Reliable playback start on phones**: transient media_kit/mpv diagnostics while a stream is opening no longer
  appear as a playback error; a genuine failure still shows the error and retry screen.
- Optional **CRT filter** and **VHS filter**, adjustable intensity, in both the on-demand player and YourTV.

### YourTV — your own TV station
- Build channels from shows and adverts taken from any add-on, direct URL or local file.
- **Channel directory**: every channel card shows what is currently on air and what comes next, with a live progress
  bar. Favourite channels are pinned first and can be filtered with the star button.
- **Favourites and profile options**: star channels as favourites in YourTV or the channel editor, and optionally mark
  a channel as **mature (TV-MA)**. *Settings → Hide mature channels (TV-MA)* hides marked channels from YourTV and
  GuideTV.
- Two ways to schedule a channel:
  - **Continuous stack** — shows run back to back in a pseudo-random order that stays in sync with the wall clock
    even while the app is closed. Episodes of a series advance in order (with optional start episode, random start
    and season range).
  - **Daily timetable** — give shows explicit daily `HH:MM → HH:MM` slots. Open the visual **timetable editor** to
    drag blocks across a 24-hour ruler with hours on top, snap to 5 or 15 minutes, or tap a block for exact times
    and removal. Gaps between blocks are off air.
- **90% / 10-minute overrun rule** for reserved slots: if a reserved slot ends while an episode is still playing, it
  is cut at the slot end only when it has aired less than 90% and would overrun by more than 10 minutes; if it would
  finish within 10 minutes or has already aired 90%, it finishes and pushes the next show back.
- **Adverts** between shows, filled to the planned break length. Adverts can be add-on items, direct URLs or
  **YouTube links** — YouTube adverts are resolved to a direct ad-free stream, play with no subtitles and no player UI,
  and loop until the ad break is over.
- **Channel watermark**: upload a PNG, WebP, JPEG or other image per channel, then adjust opacity, size and corner.
- **Realistic channel change**: a burst of old-TV static and white noise when zapping channels (toggle in Settings).
- **Show synopses in the guide**: series synopsis and per-episode synopsis, fetched from TMDB or typed manually.
- Off-air static and noise, Up/Down zapping (remote, keyboard, swipe), OK for the OSD, skip advert.

### GuideTV — EPG and backups
- **Full-day TV guide grid** of every YourTV channel across 24 hours, with a live **NOW** line and current-programme
  highlighting, day navigation (Today, Tomorrow and the next days) and a *Now* shortcut. Favourite channels can be
  filtered with the star button.
- Tap any channel or programme to **tune in** (channel rows watch immediately; programme cards open details with time,
  episode, series/episode synopsis and a **Tune in** button). Adverts and off-air gaps are shown in the grid.
- The guide keeps the wall-clock schedule even when a reserved slot ends: cut programmes are marked in their details.
- **Backup & restore** to a file or clipboard. When restoring you can:
  - **Replace everything**, or
  - **Add to my channels** — duplicate channel names are automatically renamed `Name (1)`, `Name (2)`, … and you can
    edit the suggested names inline before importing. Channel numbers are kept unique.

### LiveTV
- Appears only when your add-ons expose a live channels section (auto-detected and scanned).

### Trakt integration
- Built-in **device login** in Settings → Trakt (create your own Trakt API application and paste Client ID / Secret).
- Sync finished on-demand episodes and movies to Trakt (optional).
- Personalised recommendations on Home, with TMDB artwork and overviews when a TMDB key is set.

### TMDB integration
- Optional free **TMDB API key** (v3 key or v4 read access token) in Settings.
- Powers the **Trending now** row, TMDB synopsis fetching in YourTV, and artwork/overviews for Trakt recommendations.
- Translations follow the app language (Italian, French, German, Spanish, Portuguese, Dutch, Russian, Japanese, Chinese, English).

### Sync between devices
- Settings → *Sync history between devices*. Open the screen on both devices on the same Wi-Fi, pick the other
  device, type its 4-digit code and choose the direction. History is merged by newest timestamp; your YourTV channels
  can be included optionally.

### Updates
- On startup CRTodi checks GitHub for a newer release (ignoring prereleases and drafts) and only shows a popup when
  there actually is a newer version, with its release notes. On desktop the popup has an *Update now* button that
  downloads the update in place and installs it with a live progress bar (the app restarts when the install
  finishes). On mobile the popup opens the release page instead. The check can be disabled in Settings, and
  *Check for updates now* is always available there.
- On Windows, Linux and macOS, **Auto-download and install updates** can download a newer release in the background on
  startup and install it automatically (Android and iOS continue to show the release page for installing the APK/IPA).

## Download and install

Grab the latest build from the **[Releases page](https://github.com/Luke133yt/CRTodi/releases)**.

- **Android phone**: install `CRTodi-<version>.apk` (Android 7.0 / API 24+).
- **Android TV / Google TV / Fire TV**: install the same APK. Enable developer options and ADB debugging, then
  `adb connect <tv-ip>` and `adb install <file>.apk`, or sideload it with *Send files to TV*. It appears in the TV
  launcher and is fully remote-friendly (D-pad arrows move, OK selects, Back/ESC goes back).
- **Windows**: download `CRTodi-<version>-windows-x64-setup.exe` (installer) or `CRTodi-<version>-windows-x64.zip` (portable).
  Run the installer and follow the wizard, or extract the zip and run `crtodi.exe`. The build is unsigned,
  so SmartScreen may ask you to confirm the first launch (*More info -> Run anyway*).
- **Linux**: download `CRTodi-<version>-linux-x64.tar.gz`, extract it and run `./CRTodi/crtodi`. You need
  `libmpv` and `libepoxy` installed by your distribution (for example `sudo apt install libmpv2 libepoxy0` on
  Debian/Ubuntu) plus a working GL/GPU driver.
- **macOS**: download `CRTodi-<version>-macos.zip`, extract `CRTodi.app` and move it to Applications. Requires
  macOS 12 Monterey or later. The app is not notarised: right-click *Open* the first time, or run
  `xattr -dr com.apple.quarantine CRTodi.app`.
- **iOS / iPadOS**: download `CRTodi-<version>-ios-unsigned.ipa` (requires iOS 15+). CI has no Apple signing
  certificate, so the IPA is unsigned: sign it with your own Apple ID / developer certificate using Xcode,
  Sideloadly, AltStore or similar before installing.

> **ZIP add-ons:** installing add-ons from a `.zip` file may require the **full release** build, because the embedded
> Python add-on engine is bundled with it. If a ZIP install still fails, it is likely an add-on compatibility issue:
> please [report it](https://github.com/Luke133yt/CRTodi/issues) with the add-on name and error details.

## Community show lists

Share your favourite shows and discover lists made by other CRTodi users! Lists live in this repository, organised
by country and username:

```
CommunityTV/<Country>/<Username>/<ListName>.json
```

For example: [`CommunityTV/Italy/Luke133/Anni2000.json`](CommunityTV/Italy/Luke133/Anni2000.json).

```json
{
  "name": "Anni 2000",
  "description": "Cartoni e serie cult degli anni 2000 da rivedere in TV.",
  "country": "Italy",
  "author": "Luke133",
  "shows": [
    {"title": "Detective Conan", "type": "tv", "year": 1996},
    {"title": "Il Signore degli Anelli", "type": "movie", "year": 2001}
  ]
}
```

To add a list, create the folders under `CommunityTV/`, add a `.json` file as above and open a pull request.
Merged lists are available in the app without an app update: open a channel in **YourTV** and choose
**Import from CommunityTV** in the channel editor to turn lists into channels. If you don't feel like building your
own shows, the friendly empty states in YourTV and GuideTV point straight to this repository. Full format details
are in [`CommunityTV/README.md`](CommunityTV/README.md).

## How Kodi add-ons run

Kodi add-ons are Python plugins. CRTodi bundles an embedded CPython (via
[`serious_python`](https://pub.dev/packages/serious_python)) running a host in `python_host/` that implements the Kodi
API (`xbmc`, `xbmcgui`, `xbmcplugin`, `xbmcaddon`, `xbmcvfs`, …). The Flutter app talks to it over a token-protected
local HTTP server on `127.0.0.1`; add-on dialogs and notifications are shown as native Flutter dialogs.

**Known limitations**
- Python 2 add-ons and DRM-protected streams (Widevine / `inputstream.adaptive` with licences) are not supported.
- Add-ons requiring native Kodi binary modules will not work.
- Compatibility is best-effort and not 100% with every Kodi extension: please report installation or playback
  problems to the maintainer via [GitHub Issues](https://github.com/Luke133yt/CRTodi/issues).

## Build from source

Requirements: [Flutter](https://docs.flutter.dev/get-started/install) ≥ 3.27, Python 3, and the Android SDK for
Android builds (`flutter doctor` should be green). For desktop builds install the standard Flutter desktop toolchain
(Visual Studio on Windows, clang/cmake/ninja/GTK on Linux, Xcode on macOS).

```bash
# One-time setup: creates platform folders and applies the Android TV/phone manifest
python3 tool/build.py setup          # Windows: python tool\build.py setup

# Run in development (desktop uses your system Python for the add-on host)
flutter run -d windows               # or linux / macos / <android-device-id>

# Android APK (phone + TV in one file)
python3 tool/build.py apk            # -> build/app/outputs/flutter-apk/app-release.apk

# Desktop release for the current OS
python3 tool/build.py desktop

# Or target one platform explicitly (run on that OS)
python3 tool/build.py windows        # -> build/windows/x64/runner/Release
python3 tool/build.py linux          # -> build/linux/x64/release/bundle
python3 tool/build.py macos          # -> build/macos/Build/Products/Release/CRTodi.app
python3 tool/build.py ios            # -> build/ios/ipa/CRTodi-ios-unsigned.ipa (macOS + Xcode, no codesign)
```

Linux builds also need `libmpv-dev` and `libepoxy-dev` (`sudo apt install clang cmake ninja-build pkg-config
libgtk-3-dev liblzma-dev libstdc++-12-dev libmpv-dev libepoxy-dev` on Ubuntu). The GitHub Actions workflow builds
all five platforms and attaches the artifacts to every `v*` tag release.

### Tests

```bash
python3 -m unittest discover -s python_host/tests   # Kodi add-on host
flutter test                                        # scheduler, timetable, backup, search and more
flutter analyze
```

## First steps in the app

1. **Settings → Manage video add-ons** → install a repository (`.zip`) and then add-ons from it, or install an add-on
   `.zip` directly. A small demo add-on is included to try everything.
2. **Home / Add-ons**: browse and play. Long-press an item → *Add to YourTV*.
3. (Optional) Set a free **TMDB API key** in Settings for Trending and synopses, or connect **Trakt** for personalised
   recommendations.
4. **YourTV → New channel** → add shows and adverts, optionally upload a watermark and open the timetable editor.
5. **GuideTV** to see what's on, read synopses and back up or restore your guide.

## Languages

English, Italiano, Français, Deutsch, Español, Português, Nederlands, Русский, 日本語, 中文. Change it in Settings →
App language.

## Credits

- Made with love by [**Luke133**](https://github.com/Luke133yt).
- Interface inspired by Nuvio and Stremio; personal-TV idea inspired by RetroTV.
- Kodi is a trademark of the Kodi Foundation. CRTodi is an independent project and is not affiliated with Kodi.
- Add-ons are third-party software: only use content you have the right to watch.

<p align="center">
  <a href="https://github.com/Luke133yt">made with love by Luke133</a>
</p>
