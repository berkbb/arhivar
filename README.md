# Arhivar

![Swift](https://img.shields.io/badge/Swift-F05138?logo=swift&logoColor=white) ![macOS 26+](https://img.shields.io/badge/macOS-26%2B-000000?logo=apple&logoColor=white) ![Apple Silicon](https://img.shields.io/badge/arch-arm64-blue) [![License: GPL-3.0-only](https://img.shields.io/badge/License-GPL--3.0--only-blue.svg)](LICENSE)

A native archive manager for macOS 26+, built with SwiftUI and Liquid Glass on top of 7-Zip (`7zz`). It is built for Apple Silicon (`arm64`), and the 7-Zip engine ships inside the app bundle.

<p align="center">
  <img src="docs/screenshots/welcome-dark.png" width="850" alt="Arhivar welcome screen in dark mode, with Open Archive and New Archive buttons, a drop zone and the 7-Zip 26.04 engine status">
</p>

## Features

- **Archive browser**
  - Folder view: double-click to enter a folder, ⌘↑ to go up, clickable path bar
  - Tree view; switch between views with ⌘1 and ⌘2
  - Sorting, search, Finder icons, status bar, archive info
- **Quick Look:** press Space
- **Drag out:** drag files or folders (one or a whole ⌘A selection) to Finder, the Desktop or another app such as Word; extraction starts as soon as the drag begins, so the files are ready when you drop them
- **Open:** 7z, ZIP, RAR, TAR, GZ, XZ, ISO, DMG and every other format 7-Zip can read
- **Create:** 7z, ZIP, TAR, WIM, GZIP, BZIP2, XZ; compression level, AES-256, file name encryption, split volumes
- **Edit (7z, ZIP, TAR, WIM):** add files (including drag and drop), delete, rename
- **Finder context menu:** Extract Here / Open / Compress with Arhivar
- **Document icons:** when Arhivar is the default app for a type, archives get Arhivar icons labelled with their format (ZIP, 7Z, RAR, TAR, GZ, TGZ, BZ2, XZ, TXZ, ZST, ISO, DMG, WIM, CAB, DEB, RPM, …)
- **Languages:** Turkish (default), English, Romanian
- **Appearance:** Automatic, Light, Dark
- **Windows:** Settings, About and a Console-style Log (⌥⌘L) that also mirrors to the macOS Console app
- **7-Zip updater:** downloads from [github.com/ip7z/7zip](https://github.com/ip7z/7zip/releases), verifies with SHA-256, and updates the 7-Zip copy in the project and inside the app.

## Installation

**Requires:** macOS 26 (Tahoe) or later on Apple Silicon (`arm64`).

1. Download the latest `Arhivar-<version>.dmg` from the [Releases](https://github.com/berkbb/arhivar/releases) page.
2. Optionally verify the download. Download `SHA256SUMS.txt` from the same release and run this in the folder you downloaded both files to:
   ```bash
   shasum -a 256 -c SHA256SUMS.txt
   ```
3. Open the `.dmg` and drag **Arhivar** into the **Applications** folder.
4. **First launch:** Arhivar is ad-hoc signed rather than signed with an Apple Developer ID, so macOS shows an "Arhivar can't be opened" warning the first time.
   - Close the warning with **Done**.
   - Go to **System Settings › Privacy & Security**, click **Open Anyway** next to "Arhivar was blocked", and confirm with your password.
   - Or, instead of the two steps above, remove the quarantine flag in Terminal. Only do this for a copy you downloaded from the Releases page above:
     ```bash
     xattr -dr com.apple.quarantine /Applications/Arhivar.app
     ```
   - You only need to do this once, although macOS may ask again after an update.
5. On first launch, Arhivar asks for permission to check GitHub for updates automatically. You can change this later in **Settings › Advanced**.

**Upgrading from 1.6.0 or earlier:** 1.6.1 replaces the six family document icons with one icon per format. If Finder keeps showing the old icons, clear the system icon cache once in Terminal (administrator password required):

```bash
sudo rm -rf /Library/Caches/com.apple.iconservices.store && killall Finder Dock
```

**Finder context menu:** the "Extract Here / Open / Compress with Arhivar" items appear under right-click › **Quick Actions** or **Services**. If they are missing, enable them in System Settings › Keyboard › Keyboard Shortcuts › Services › Files and Folders.

**Shortcuts:** the Shortcuts app offers three Arhivar actions: **Compress Files**, **Extract Archive** and **List Archive Contents**. They write only new files next to their input (an existing name gets a free one, nothing is replaced), and password-protected archives are refused: open those in Arhivar. **Signed builds only:** macOS runs an app's Shortcuts actions only when the app's signature carries a Team ID (an Apple-issued signing identity). The ad-hoc signed build, the default of `Scripts/build_app.sh`, therefore leaves the actions out and the Shortcuts app does not list them; a build made with `SIGN_IDENTITY` includes them.

**Command line:** the app bundle carries `arhivar-cli`, which does the same three things from a terminal or a script without opening a window:

```bash
/Applications/Arhivar.app/Contents/MacOS/arhivar-cli compress --format zip --name photos ~/Pictures/Trip
/Applications/Arhivar.app/Contents/MacOS/arhivar-cli extract ~/Downloads/photos.zip
/Applications/Arhivar.app/Contents/MacOS/arhivar-cli list ~/Downloads/photos.zip
```

`compress` and `extract` print the path of what they wrote, `list` prints one item path per line; messages go to standard error in the app's language. The rules are those of the Shortcuts actions: only new files are written, nothing is replaced, there is no password option and password-protected archives are refused. Exit codes: 0 success, 64 wrong usage, 66 file not found, 70 failure, 130 stopped (Ctrl-C cancels cleanly). To call it by a short name, link it into a folder on your `PATH`, for example `ln -s /Applications/Arhivar.app/Contents/MacOS/arhivar-cli /usr/local/bin/arhivar`; `arhivar-cli help` lists the commands.

**Extracting for other apps:** Descarcator can ask Arhivar to extract downloaded archives next to themselves in the background, without opening a window (a window appears only when an archive needs a password). If the request is what started Arhivar, it quits again a few seconds after the work is done, unless you started using it in the meantime. This works through an open request only an app can send, never through a web link, and it does not depend on the Services setting. See DEVELOPMENT.md › Background Extract Here for other apps.

**Updates:** **Check for Arhivar Updates…** in the Arhivar menu opens the download link when a new version is available. The 7-Zip engine is updated from inside the app with **Check for 7-Zip Updates…**. A new Arhivar or 7-Zip version is also announced in a band in the main window: on the welcome screen, and above the list while an archive is open. **Later** hides that version until Arhivar is restarted; a newer version is announced again.

## Development

Double-click in Finder:

- **`Paketle.command`** (package): runs the tests and produces an Apple Silicon (`arm64`) `build/Arhivar.app` plus a `.dmg`, two Ed25519 signatures (`.dmg.sig` for versions up to 1.7.2, version-bound `.dmg.relsig` for later ones) and a `SHA256SUMS.txt` checksum file under `dist/`.
- **`7-Zip-Guncelle.command`** (update 7-Zip): updates `Vendor/7-Zip` and, if present, the 7-Zip copy inside `build/Arhivar.app` to the latest version.
- **`Yayimla.command`** (publish): first shows what it will do in dry-run mode. If you confirm, it packages the release and uploads it to GitHub Releases with a `v<version>` tag. GitHub Actions is not used; everything runs on this Mac.

The same tasks from the terminal:

```bash
./Scripts/package.sh                  # tests + arm64 .app + .dmg + .dmg.sig + .dmg.relsig + SHA256SUMS.txt
./Scripts/package.sh --update-7zip    # update 7-Zip first, then package
./Scripts/build_app.sh                # build/Arhivar.app only
./Scripts/update-7zip.sh check        # is a newer 7-Zip available?
./Scripts/update-7zip.sh install      # update Vendor/7-Zip (arm64)
./Scripts/update-7zip.sh install --app build/Arhivar.app
./Scripts/set-version.sh 1.0.1        # change the version (single source: Support/Info.plist)
./Scripts/release.sh --dry-run        # rehearse a release without sending anything
./Scripts/release.sh                  # package, tag and upload to GitHub Releases
swift test                            # 396 tests
```

Requires Xcode 26 or later. See [DEVELOPMENT.md](DEVELOPMENT.md) for details, [roadmap.md](.agents/context/roadmap.md) for planned features and [CHANGELOG.md](CHANGELOG.md) for release notes. Coding agents start from [.agents/AGENTS.md](.agents/AGENTS.md); an optional code knowledge graph is built locally with [Graphify](https://github.com/Graphify-Labs/graphify) (see DEVELOPMENT.md › Agent tooling).

## License & Third-Party Notices

Arhivar is licensed under the **GNU General Public License, version 3 only** ([GPL-3.0-only](LICENSE)); Copyright (C) 2026 Babadogan Tech and Edu. It comes with no warranty.

- **7-Zip:** © Igor Pavlov, distributed under the GNU LGPL with the unRAR restriction ([7-zip.org](https://www.7-zip.org)). It runs as a separate, unmodified program. Because of the unRAR restriction, Arhivar can extract RAR archives but cannot create them.

See [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) for the full terms and attributions.
