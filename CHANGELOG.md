# Changelog

This file follows the [Keep a Changelog](https://keepachangelog.com/en/1.1.0/) format and
[Semantic Versioning](https://semver.org/).

## [Unreleased]

## [1.9.0] — 2026-12-21

### Added

- **Shortcuts actions (App Intents), on the owner's decision of 2026-12-21:** **Compress Files** (files and folders, optional format 7z / ZIP / TAR.GZ / TAR.XZ, default the app's default format when it is one of these, otherwise 7z; optional archive name; returns the new archive, written next to the first item with a free name, never encrypted), **Extract Archive** (one archive; returns the extracted folder or item; goes through the background Extract Here queue with its staging, link, quarantine and free-space checks, and never replaces existing items whatever the overwrite setting) and **List Archive Contents** (one archive; returns at most 1,000 item paths, the dialog says when the list was cut). Password-protected archives (encrypted names or items) are refused with a text that says to open them in Arhivar; no action takes a password. `Sources/Arhivar/ShortcutActions.swift`, 21 new `intent*` keys 1:1 in `tr`, `en`, `ro`; `Scripts/build_app.sh` now generates `Contents/Resources/Metadata.appintents` with `appintentsmetadataprocessor`. Tests: `ShortcutActionsTests`, `shortcutStringsAreLocalizationKeys`.
- **Command line tool `arhivar-cli`, on the owner's decision of 2026-12-21:** `Arhivar.app/Contents/MacOS/arhivar-cli` runs three commands without opening a window: `compress [--format 7z|zip|tar.gz|tar.xz] [--name NAME] [--] FILE…` (prints the path of the new archive), `extract ARCHIVE` (prints the path of the extracted item) and `list ARCHIVE` (prints every item path, one per line, without the 1,000 item cap of the Shortcuts action), plus `help` and `version`. The commands use the same bodies as the Shortcuts actions (`ShortcutActions`), so the rules are the same: sandboxed `7zz`, staging folder, link and quarantine checks, free-space check, only new files, no password option, password-protected archives refused. Results go to standard output and messages to standard error in the app's language; exit codes are 0 success, 64 wrong usage, 66 file not found, 70 failure, 130 stopped. Ctrl-C or a termination request cancels the running operation and removes the staging folder before the tool exits. Control characters in archive entry names are printed as visible placeholders (`⟦U+001B⟧`), so an entry name cannot steer the terminal or split a line. The tool does not open Finder, does not add to the app's recent archives and saves no setting (`AppModel.isCommandLineTool`). `arhivar-cli` is a relative link to the app's own binary, written by `Scripts/build_app.sh` and checked by `Scripts/verify_bundle.sh`; the new process entry `ArhivarMain` runs the tool when the binary was started through that name (also through a further link made by the user, in which case it restarts itself through the link inside the bundle so that the bundle is found) and opens the app otherwise. `Sources/Arhivar/CommandLineTool.swift`, 9 new `cli*` keys 1:1 in `tr`, `en`, `ro`. Tests: `CommandLineToolTests`, `toolInvocationIsRecognisedThroughLinks`, `toolStringsAreTranslated`.

### Changed

- **Shortcuts actions are left out of ad-hoc signed builds (2026-12-21, the owner's decision):** macOS 27 refuses the action connection of an app whose signature has no Team ID, so the actions were listed in the Shortcuts app and never finished. `Scripts/build_app.sh` now puts the Shortcuts metadata (`Metadata.appintents`) into the bundle only when `SIGN_IDENTITY` names a signing identity, and `Scripts/verify_bundle.sh` fails an ad-hoc bundle that carries it. The action code and its tests stay. Not verified: that a build signed with a Team ID runs the actions.

### Fixed

- **Two test defects (2026-12-21):** the test of a failed update verification read its alert text from an empty string table and could not pass; it now loads the repository's string tables. The Dock progress test left "Reveal in Finder" on, so a real Finder call stopped the main run loop of the test process and the app test run ended with exit code 0 after about a third of its tests (and opened Finder during tests); the setting is now off there and the run completes.
- **A test left a settings file behind (2026-12-21):** the test of the one-time removal of the old bundle identifier's records opened its settings domain by name, so an empty file stayed in `~/Library/Preferences` after every complete run and `Scripts/package.sh` refused to package. The test now keeps that domain in a file of its own temporary folder.

## [1.8.1] — 2026-12-10

### Changed

- **Update band in every screen of the main window, with "Later":** the band announcing a new Arhivar or 7-Zip version was shown only on the welcome screen and could not be closed. It now also sits above the list while an archive is open (one line, the full text in the tooltip, so its height does not depend on the window width), and each announcement has a **Later** button (new `updateLater` key, 1:1 in `tr`, `en`, `ro`) that hides that kind and version for the rest of the session (`AppModel.dismissedUpdateBanners`, in memory only; a newer version or the next launch shows it again). The Arhivar announcement also leaves once the downloaded update has been verified and shown in Finder. What the band shows comes from `AppModel.visibleAppUpdate`, `visibleEngineUpdate` and `showsUpdateBanner`. Tests: `updateBannersHideLaterPerVersionForTheSession`, `updateBannerShowsOnWelcomeAndAboveOpenArchive`.

## [1.8.0] — 2026-12-02

### Changed

- **Apple Silicon (`arm64`) only:** Dropped Intel (`x86_64`) support; `Scripts/build_app.sh`, `Scripts/package.sh`, `Scripts/verify_bundle.sh`, and `Scripts/update-7zip.sh` now target and verify Apple Silicon (`arm64`) strictly.
- **Vendored `7zz` (26.06) updated to `arm64`-only:** Replaced the universal `Vendor/7-Zip/7zz` binary with the `arm64`-only `7z2606-mac.tar.xz` binary and updated `Vendor/7-Zip/SOURCE.txt`.
- **Repository renamed to `berkbb/arhivar`:** Updated `ArhivarRepository` in `Support/Info.plist`, `AppModel` default fallback, build/release references, and documentation from `berkbb/arhivar-mac-universal` to `berkbb/arhivar`.

## [1.7.2] — 2026-12-01

### Security

- **Update signature is bound to the release version:** the Ed25519 signature covered only the bytes of the `.dmg`, so an old, validly signed disk image could be offered again as a newer release. The app now requires a second release asset, `Arhivar-<version>.dmg.relsig`, whose signed message is `arhivar-update-v1\n<version>\n<lowercase SHA-256 of the dmg>\n` (`UpdateSignature.message(version:sha256:)`, `UpdateSignature.isValid(version:sha256:signatureBase64:publicKeyBase64:)`); the version is the one taken from the release tag and must be plain version text (`AppUpdateChecker.isVersionText`). A disk image signed for another version is refused (`signatureInvalid`), and a release that carries only the old `.dmg.sig` is not downloaded in the app: `AppRelease.canDownloadAndVerify` is false, so the update button opens the release page, and `downloadAndVerify` refuses it with `missingSignature` before any request. No user-facing text changed.
- **Releases carry both signatures:** `Scripts/update_signing.swift` gains `sign-release <version> <file>` and `verify-release <version> <file> <sig> <pubkey>`; `Scripts/package.sh` still writes and verifies `.dmg.sig` exactly as before (versions up to 1.7.2 require it) and then writes and verifies `.dmg.relsig`, stopping with exit 1 if either fails; `Scripts/release.sh` requires and uploads both. The signing key, the keychain service and `SHA256SUMS.txt` are unchanged.

### Fixed

- **`release.sh` no longer fails on long release notes:** GitHub rejects a release body over 125,000 characters, which would stop the release after the tag was pushed. When the `## [<version>]` section is larger than 120,000 bytes, the notes are replaced, before packaging and tagging, by a short text that links to `CHANGELOG.md` at the release tag; the installation footer is kept.

### Security

- **In-app update requires the Ed25519 signature:** a release without a `.dmg.sig` was accepted when `SHA256SUMS.txt` matched, although that file comes from the same release. The signature is now mandatory and the checksum is an additional check: a release without a `.sig` (`VerifiedDownloadError.missingSignature`) or a build without the embedded key is refused before anything is downloaded, `AppRelease.canDownloadAndVerify` needs a signature address, and the success line names only the checks that passed (`VerifiedUpdateResult.successMessageKey`, new `appUpdateVerifiedSignatureOnly` in `tr`, `en`, `ro`). Tests: `updateRequiresSignatureAndSafeFileNameBeforeAnyDownload`.
- **Update file name cannot leave the download folder:** the downloaded file was named after the last component of the download address, which `URL` percent-decodes (`..%2F..%2Fx.dmg` → `../../x.dmg`), so a forged release answer could delete or replace a file outside the staging and Downloads folders. The name must now be a plain file name equal to the release asset name (`AppUpdateChecker.safeFileName(of:)`, `VerifiedDownloadError.unsafeFileName`). Tests: `releaseParsingIgnoresDownloadsWithUnsafeFileNames`.
- **7-Zip engine is taken only from the app bundle or the custom path chosen in Settings:** `EngineLocator.candidates` no longer adds `~/Library/Application Support/Arhivar/engine`, `/opt/homebrew/bin/7zz` and `/usr/local/bin/7zz`, which were run at launch to read their version and used when newer. When the app bundle is not writable, `update-7zip.sh` still installs to the fallback folder, but Arhivar says so (`updateInstalledElsewhere`, 1:1 in `tr`, `en`, `ro`) instead of reporting the update as installed, and the script no longer runs the fallback copy to read its version. Tests: `engineIsNeverTakenFromApplicationSupportOrHomebrew`, `updaterResultKnowsWhenTheEngineWasInstalledOutsideTheApp`.
- **Hardened runtime and mandatory release signature in the scripts:** `Scripts/build_app.sh` signs with `--options runtime` for ad-hoc builds as well (no exception entitlements; the Quick Look extension keeps only its sandbox entitlements), `Scripts/update-7zip.sh` keeps the hardened runtime when it re-signs the bundle, and `Scripts/package.sh` stops when the Ed25519 `.sig` cannot be produced instead of continuing with a warning. Tests: `buildAndPackagingScriptsKeepTheReleaseChainStrict`.

### Fixed

- **A failed entry named like the link warning was reported as extracted:** `SevenZipError.check` downgraded exit code 2 to a warning when every `ERROR:` line contained "Dangerous link path was ignored", including in a file name (`ERROR: CRC Failed : Dangerous link path was ignored.txt`). The message is now matched only at the start of the line. Tests: `failureOnAnEntryNamedLikeTheLinkMessageIsNotDowngradedToAWarning`.

## [1.7.1] — 2026-11-28

### Changed

- **In-app verified update download:** when a newer release is found, Arhivar now downloads the `.dmg` itself (`AppUpdateChecker.downloadAndVerify(release:)`) instead of sending the browser to the release page. The file is moved to the Downloads folder only after its SHA-256 matches `SHA256SUMS.txt` and its Ed25519 signature (`.dmg.sig`) verifies against the `ArhivarUpdatePublicEDKey` embedded in `Info.plist`; a mismatch, a missing embedded key, an HTTP error or a release without verification files rejects the download. Settings › Advanced shows the progress, the verified digest, **Open Downloaded Disk Image** and **Show in Finder**; **Open in Browser** remains available. Because Arhivar downloads the file itself, the disk image carries no `com.apple.quarantine` attribute, so this verification is the integrity check. Localized in English, Turkish and Romanian. Tests: `AppUpdateTests`, `AppModelTests`.

### Fixed

- **Finder services bring Arhivar to the front:** macOS 14 and later may decline `activate()` while Finder is the frontmost app, so a service request (Extract Here, Compress, Open) could leave the Arhivar window behind Finder. The service handlers now also re-open Arhivar's own bundle through Launch Services with `activates = true`, and the main window is ordered front again for about two seconds while SwiftUI is still creating it on a cold launch.

## [1.7.0] — 2026-11-14

### Added

- **Dock icon progress bar:** archive operations now show determinate or indeterminate progress along the bottom of the Arhivar Dock icon (`DockProgress`), with a Settings toggle (`settingsShowDockProgress`, localized in English, Turkish, and Romanian) and automatic cleanup on quit. Tests: `DockProgressTests`.
- **Quit protection while an operation is active:** `applicationShouldTerminate(_:)` now prompts before quitting when an archive operation is running for user-initiated sessions while preserving `HandoffAutoQuit` background launches. Tests: `HandoffAutoQuitTests`.
- **Horizontal arrow-key folder navigation:** in Folders view and search results, `→` enters the selected folder or browsable nested archive without launching plain files, and `←` steps up to the parent folder or enclosing archive while preserving `←`/`→` outline expand/collapse in Tree view. Tests: `AppModelTests`.

### Fixed

- `OpenSafety.executableKind(of:)` now queries `.contentTypeKey` and `.isRegularFileKey` independently with `UTType(filenameExtension:)` and `FileManager` attribute fallbacks, preventing a LaunchServices or sandbox `.contentTypeKey` failure from bypassing executable checks (`fail-open`). Tests: `SafetyTests`.
- `CommandRunner` now schedules timeout termination on `DispatchQueue.global(qos: .userInteractive)` so timed-out helper processes are terminated promptly under load.

## [1.6.1] — 2026-11-08

### Added

- Settings › Advanced › Finder › **Refresh Finder Icons**: after a confirmation, Arhivar re-registers itself with Launch Services and relaunches Finder and Dock, so archives whose default app is Arhivar show its document icons. The footer names the one step an app cannot do by itself, clearing the system icon cache with an administrator password, and shows the Terminal command for it.
- On the first launch of a new build, Arhivar re-registers its bundle with Launch Services by itself (`LSRegisterURL`), so Finder picks up new or changed document icons and type claims after an upgrade without a manual `lsregister`. Tests: `FinderIconRefreshTests`.

**Upgrading from 1.6.0 or earlier:** macOS may keep showing the old six family icons from its icon cache. If Finder does not switch to the new per-format icons after the upgrade, run in Terminal: `sudo rm -rf /Library/Caches/com.apple.iconservices.store && killall Finder Dock`.

### Fixed

- The 7-Zip updater (`Scripts/update-7zip.sh`, also inside the app) no longer stops at "Download failed" when GitHub's `github.com/…/releases/download/` endpoint answers with a server error: it then fetches the same file from the GitHub API asset URL that the release listing already named, with the usual SHA-256 check against the digest GitHub publishes. On 2026-11-08 GitHub's Frankfurt edge answered 504 for every release download while the API still worked; the check found 26.06 but the install could not download it.
- The 7-Zip updater selects the macOS `arm64` package and verifies both its SHA-256 digest and Mach-O architecture. Up to 26.05, 7-Zip shipped one fat macOS package; since 26.06 `7zNNNN-mac.tar.xz` is `arm64`-native. The updater now standardizes on `--arch arm64`, extracting (or thinning older 26.05 and earlier archives) an `arm64`-only `7zz` binary, recording `archs=arm64` in `SOURCE.txt`, and verifying digest, Mach-O type, and `arm64` slice in `package.sh` and `7-Zip-Guncelle.command`.

### Changed

- The bundled 7-Zip engine is 26.06 (Apple Silicon `arm64`, extracted from 7-Zip's `-mac.tar.xz` macOS package and verified against GitHub's SHA-256 digests). 7-Zip 26.06 improves support for split files created by the Linux `split` utility and fixes bugs and vulnerabilities.
- Finder document icons now name the format. Each archive type has its own icon and label instead of one of six family icons, so a `.tar.xz` shows "XZ", a `.tgz` "TGZ", a `.tar.gz` or `.gz` "GZ", a `.dmg` "DMG", a `.deb` "DEB" and so on (33 icons: ZIP, 7Z, RAR, TAR, GZ, TGZ, BZ2, TBZ, XZ, TXZ, Z, ZST, LZ4, LZ, LZMA, ISO, DMG, VMDK, VHD, VHDX, QCOW2, SQUASHFS, UDF, WIM, CAB, CPIO, XAR, DEB, RPM, 001, ARJ, LZH and an unlabelled generic archive). Formats of one group keep the same drawing and colour; at 16 and 32 px only the drawing is shown. As before, Finder uses them only for types you make Arhivar the default for (Get Info › Open with › Change All). If Finder keeps the system icon after that, re-registering the app and relaunching Finder refreshes it (see DEVELOPMENT.md › Document icons).
- A2UI v1.0 recorded as current and the Mistral standard updated to the Agents SDK and Managed Agents in `.agents/rules` (index: `.agents/rules/about_rules.md`).

## [1.6.0] — 2026-11-06

### Added

- Background Extract Here for other apps: Descarcator (and any app that follows the contract) can hand archives to Arhivar with a marked open request; Arhivar extracts each one next to itself with its usual subfolder, same-name and quarantine rules, opens no window unless an archive needs a password, and reports one result per archive (`extracted`, `warnings`, `failed`, `cancelled`, `skipped`) back to the caller in a notification with no paths or names. Plain opens from Finder, "Open With" or a browser behave as before, and there is no URL scheme. `Support/Info.plist` announces it with `ArhivarExtractHandoff` = 1. See DEVELOPMENT.md › Background Extract Here for other apps.
- Developer tooling, not part of the app: a local code knowledge graph built with [Graphify](https://github.com/Graphify-Labs/graphify) from code only, offline and without an LLM (`.graphifyrc`, `.graphifyignore`, output in the git-ignored `graphify-out/`), plus the project-scoped Claude Code skill and pre-search reminder (`CLAUDE.md`, `.claude/`). The skill files keep their Apache-2.0 license; `LICENSE`, `LICENSE-MIT` and `NOTICE` sit next to them and `THIRD_PARTY_NOTICES.md` has a new "Repository-only files" section. See DEVELOPMENT.md › Agent tooling.

### Changed

- Arhivar's license is now stated explicitly as GNU General Public License version 3 only (`GPL-3.0-only`); the `LICENSE` text is unchanged. `README.md`, `THIRD_PARTY_NOTICES.md` and the license viewer say so, and every Swift source file starts with an `SPDX-License-Identifier: GPL-3.0-only` line. 7-Zip keeps its own LGPL + unRAR terms as a separate program.
- Agent governance in `.agents/` is brought up to date. The rule files are rewritten against the current primary sources of each standard, with Arhivar-specific requirements checked against the code. Outdated and invented standard names are gone: eight files are renamed (for example `memgpt_os_memory.md` → `letta_memory_management.md`), `grok_reasoning_trace.md` is removed and `graphify_knowledge_graph.md` is added. `AGENTS.md` gains graph-first navigation, a repository map and the 2026 OWASP agentic categories. The engine skill is renamed `engine_maintenance_skill.md`, and the test skill takes the exit code from `swift test` itself. `code_graph_wiki.md` now starts from the graph's summary and hub nodes.
- When a background Extract Here request from another app (Descarcator) is what started Arhivar, Arhivar now quits by itself about 4 seconds after it has reported the last result, instead of staying open with no window. A new request within those seconds is handled by the same Arhivar. It stays open if you started using it in the meantime (opened an archive or a window, clicked its Dock icon, switched to it, used a Finder service), while a password question or another window is on screen, while more archives are queued or extracting, and whenever it was already running before the request arrived.
- An Arhivar started only for a background Extract Here request from another app (Descarcator) no longer shows its main window. SwiftUI no longer opens the main window by itself at launch; Arhivar opens it at the end of every other launch (a normal launch, an open from Finder, "Open With" or a browser, a Finder service, a restored session) and when you click its Dock icon with no window open. A window that macOS restores during a background-only launch is closed, and the App Log says so. Arhivar therefore quits by itself after the last result again, as 1.6.0 intended. Only Arhivar's own windows, sheets and modal alerts now keep it open; AppKit's internal windows do not. A password question still opens the window and keeps Arhivar open, and closing the last window during a background-only launch no longer stops a request that is still running.

## [1.5.4] — 2026-11-02

### Changed

- Bundle identifier changed from `net.babadogan.arhivar` to `com.babadogantech.arhivar` (`com.babadogantech.arhivar.QuickLook` for the Quick Look extension) and the macOS unified log subsystem updated accordingly. On first launch, Arhivar carries over everything stored under the old identifier: your preferences, and the default app choices made in Finder (Get Info › Open with › Change All), so ZIP, 7z, gzip and other archives keep opening in Arhivar and Finder keeps showing its document icons. File types you later gave to another app are left alone. Arhivar then deletes the old identifier's leftovers (its preferences file and its `Caches`, `HTTPStorages`, `Saved Application State`, `WebKit` and `Application Support` items) in the background, once. The old Quick Look extension's container is left in place, since removing another app's container makes macOS ask for permission.
- Routine log entries (launches, 7-Zip runs, drag-and-drop steps) are written to the macOS unified log at the Info level. The Console app shows them only with **Action › Include Info Messages**, and macOS keeps them only briefly in memory, so they no longer add to Console's stored log. Errors and warnings are logged as before, and Arhivar's own Log window and log file still keep every entry.

### Fixed

- **macOS Archive Utility Collision Safety (Keep Both):** When extracting an archive whose target subfolder or root items already exist on disk, Arhivar no longer silently merges into or overwrites existing directories and files under the default "Rename" (`.rename`) collision policy. Duplicate folders (including macOS `.app` bundles) and files are automatically extracted with a unique numeric suffix (`Folder_1`, `file_1.txt`), preserving both the existing items and the newly extracted files completely intact without mixing or data loss.
- Target subfolder destination resolution (`StagedExtraction.destination`) now checks for existing directories on disk and automatically generates collision-free destinations (`archive_1`) before staging merge begins.

## [1.5.1] — 2026-10-26

### Security

- When the 7-Zip sandbox is enabled (the default) but `/usr/bin/sandbox-exec` cannot be run, Arhivar no longer starts 7-Zip without it. The operation stops, the error is logged, and the alert explains how to turn the sandbox off in Settings › Advanced if you still want to run the engine.
- **Check for Arhivar Updates…** only opens release pages and downloads from this repository's GitHub Releases (`https://github.com/<repository>/releases/…`); any other address in the update response is ignored and logged.

## [1.5.0] — 2026-10-26

### Added

- A Console-style **Log** window (Window › Show Log, ⌥⌘L). It lists errors, every 7-Zip run (command, exit code, duration) and each drag-and-drop step, with "All Messages" / "Errors and Problems" tabs, search, a detail pane, Copy, Clear, Show in Finder and Open in Console. Entries are also written to `~/Library/Logs/Arhivar/Arhivar.log` (user-only, rotated at 1 MiB), so the previous session can still be read after the app was quit, and mirrored live to the macOS Console app under the `com.babadogantech.arhivar` subsystem. Console shows the summary openly; details that may contain file names (7-Zip messages, alert text) stay `<private>` there and are visible only in the app and the log file. Passwords are never logged.

### Fixed

- Dragging items one by one into another app (for example images into Microsoft Word) no longer stops working after a few drops until Arhivar is restarted. The item used to be extracted only when the target app asked for the file during the drop, and SwiftUI answers that request by blocking Arhivar's main thread, so 7-Zip ran in the middle of the drag-and-drop exchange. Extraction now starts as soon as the drag begins (`DragBatch.prefetch`), so the file is usually ready before the drop and the request is answered at once. Selections larger than 512 MiB still wait for the drop, so a cancelled drag does not fill the disk. If this early extraction fails, the error is shown only when the items are actually dropped somewhere.

## [1.4.4] — 2026-10-23

### Fixed

- Several selected items (for example after ⌘A) can be dragged from the file list to the Desktop or a Finder window again. Dragging used to sit on each row's name cell, so only the row under the pointer could be dragged and a multi-selection did not drop at all; it now belongs to the table rows, so the table drags the whole selection. The dropped items are extracted together with a single 7-Zip run (`DragBatch`), so a solid archive is not reopened for every item.
- After dragging an item out, clicking, selecting, dragging other rows and opening the context menu no longer take several attempts: the per-cell drag gesture that competed with the table's own mouse handling is gone, and rows no longer build a drag item (extractor, temporary folder) every time they are drawn, only when a drag starts.
- Checking whether a row can be dragged and how much space a dragged or copied selection needs no longer grows with selection size × archive size: encrypted paths and the selection are looked up in sets.
- Selections of thousands of items (for example ⌘A in a large photo folder) can be dragged, copied (⌘C), extracted ("Extract Selected") and deleted again, and thousands of files chosen in Finder can be compressed. The item names were passed to 7-Zip as command-line arguments, which macOS limits to 1 MiB in total, so 7-Zip never started and the error claimed the engine was missing. Long item lists are now passed through a private list file (`-i@`, `ItemListFile`); names 7-Zip would alter in a list file (leading or trailing spaces, fully quoted names, line breaks) stay on the command line, and the list file stays readable inside the 7-Zip sandbox.
- When dropped items cannot be extracted (for example the archive was deleted or is damaged), an error alert explains why; the drop used to fail silently.
- Items dragged from the list and dropped back onto the same window (the list or a path bar folder) are ignored instead of being offered for adding to the archive, opened as a separate archive or used as sources for a new archive.
- A drop that happens after the archive was closed no longer recreates the deleted temporary folder and leaves extracted files behind.

## [1.4.3] — 2026-10-21

### Changed

- The bundled 7-Zip engine is updated from 26.04 to 26.05 (official `ip7z/7zip` release, SHA-256 verified). Upstream notes: improved unpacking of Z archives and Mach-O files, and fixes for some bugs and vulnerabilities. Installations that already updated 7-Zip from inside the app are unaffected.

## [1.4.2] — 2026-10-21

### Changed

- Arhivar is now licensed under the GNU General Public License, version 3 (GPL-3.0) instead of MIT. `LICENSE`, the About window ("Arhivar License (GPL-3.0)"), the license viewer, `README.md` and `THIRD_PARTY_NOTICES.md` were updated; 7-Zip keeps its own LGPL + unRAR terms as a separate program.

### Fixed

- The About window's GitHub button, the release page links and the in-app update check returned "404 Not Found" for everyone but the owner because the repository was private. The repository is now public, so they work for all users.

## [1.4.1] — 2026-10-21

### Added

- The sidebar's Recent Archives list has a clear-all button in its header (shown when the list is not empty) and a "Clear Recent Archives" item in each row's context menu. Only the list is cleared; files are not touched.
- Pressing Delete while the pointer is over a recent archive removes that row. It works even when the file list has keyboard focus, and never while a text field is being edited, a sheet is open or another window is in front.
- Both actions have customizable shortcuts in Settings › Shortcuts: "Remove from Recent Archives" (default ⌫; the only shortcut that may use a key without modifiers, because it acts only on the hovered row) and "Clear Recent Archives" (default ⇧⌘⌫, also on the Archive menu item). Conflict warnings and reset to default work as for the other shortcuts.

## [1.4.0] — 2026-10-21

### Security

- Password-protected archives no longer reveal their file names. Finder Quick Look shows the lock screen for every password-protected archive (ZipCrypto/AES zip, 7z with encrypted contents or file list, any archive with a single encrypted file), and the app asks for the password before listing such an archive. Because the list of a content-encrypted archive is readable with any password, the password is verified by test-decrypting the smallest encrypted file before names are shown.
- A hard link to a private file (for example a key in `~/.ssh`) planted inside a folder that is archived is no longer packed. The sandbox denies personal folders by path, so a second name for the same inode outside them was readable; create and add now compare multi-link files against the credential folders (`SecretLinks`, `SandboxProfile.secretDirectories`) and skip matches with a warning, while deliberately archiving `~/.ssh` itself still works.
- Extraction stops before the disk fills up when an archive under-declares or omits its unpacked size (single-stream `.bz2`/`.lzma`, crafted zip bombs). `DiskSpaceGuard` watches free space during extraction, stops 7zz below a 512 MB floor, discards the staging folder and shows a dedicated message (`errorDiskFilling`).
- A file or archive whose name contains "wrong password" is no longer misreported as a password error (which hid the real error, such as a CRC failure). `SevenZipError.reportsWrongPassword` matches 7-Zip's message position only.

### Fixed

- Extracting a large downloaded (quarantined) archive no longer freezes the interface for several seconds at the end (measured 14 s for 50,000 files): link checks, quarantine propagation and the final move now run off the main thread. Cancelling a large extraction no longer freezes the interface while partial files are removed, and the overlay switches to "Cancelling…" immediately.
- The progress overlay shows a short 100% completion beat on success, closes immediately on cancel or failure, shows the toast only after it closes, and stays indeterminate while 7-Zip reports 0% for many small files.
- Open requests that arrive while an operation is running are no longer dropped silently; the most recent one opens when the operation finishes.
- VoiceOver audit of every screen with the native accessibility API: the toolbar extract control read "Not Junk" (its SF Symbol name) and the Folders/Tree switch read "Move" and "Bulleted List Indent"; they now read their localized titles, and the extract control keeps its press action plus "Extract All" / "Extract Selected" as named actions. Shortcut recorder buttons announce the action name with the key combination as their value. The progress overlay keeps its title, progress and cancel button as separate elements, and icon-only buttons carry localized labels. `stress-test.sh` re-runs the audit on the archive view, welcome screen, create sheet and password sheet.

### Added

- `Scripts/stress-test.sh`: a keyboard-free pre-release stress round against the real app (large quarantined extraction with UI latency measurement, cancel, password-protected archives, Finder Quick Look over encrypted, broken and large archives, crash-report check). It drives Arhivar through accessibility using language-independent identifiers and restores the settings it changes.

- Finder Quick Look previews no longer fail with "7-Zip (7zz) engine not found". Quick Look extensions run under the system `quicklook-preview` sandbox profile, which forbids launching child processes, so the bundled `7zz` can never run there. The extension now falls back to listing archives in-process with macOS's built-in libarchive (`LibArchiveReader`, `CLibArchive` target), including header-encrypted 7z detection and single-stream `.gz`/`.xz`/`.bz2` files.
- The Finder Quick Look preview is now fully localized (Turkish, English, Romanian) instead of showing hard-coded Turkish text. New `ql*` keys were added 1:1 to all three tables, and the tables are copied into the extension bundle. The extension follows the macOS preferred language because its sandbox cannot read the app's language setting; sizes, dates and percentages use the same locale.
- Finder-visible Info.plist names are localized 1:1 in Turkish, English and Romanian via per-language `InfoPlist.strings`. This covers the Quick Look extension name in System Settings › Extensions (`Support/QuickLook/<lang>.lproj`), the app's document type names and all imported archive type descriptions (`Resources/<lang>.lproj`). A new test checks that every visible plist name has a translation in each language.

## [1.3.1] — 2026-10-20

### Fixed

- Fixed fatal `EXC_BREAKPOINT` (`SIGTRAP`) crash in Apple's private `_QuickLook_SwiftUI` framework during rapid sequential `Cmd+Y` or `Space` preview toggles by replacing SwiftUI's `.quickLookPreview` modifier with a native AppKit `QuickLookCoordinator` (`QLPreviewPanel.shared()`, `QLPreviewPanelDataSource`, `QLPreviewPanelDelegate`).
- Integrated AppKit responder chain lifecycle management (`acceptsPreviewPanelControl`, `beginPreviewPanelControl`, `endPreviewPanelControl`) on `AppDelegate` with keyboard dismissal for Space (49) and Esc (53).
- Added regression test `quickLookRapidTogglesDoNotCrash` in `AppModelTests.swift` with headless test environment isolation (`isTesting`).

### Added

- macOS restart recommendation alert and interface notice in Settings (`restartWarningTitle`, `restartMenuBarNotice`) across Turkish, English, and Romanian localization tables, notifying users that restarting the application is recommended after language switching to reload Cocoa system dialogs and menu bars.

## [1.3.0] — 2026-10-20

### Added

- Native macOS Ed25519 cryptographic release signing (`Scripts/update_signing.swift`, `UpdateSignature`) with macOS Keychain storage (`com.babadogantech.arhivar.update-signing`) and embedded public key in `Support/Info.plist` (`ArhivarUpdatePublicEDKey`). Every `.dmg` distribution bundle is accompanied by `.dmg.sig` and SHA-256 checksum verification (`SHA256SUMS.txt`, `Arhivar-1.3.0.sha256`).
- Mandatory 1:1 exact multilingual translation architecture across all supported languages (`tr`, `en`, `ro`) with dedicated independent localization files (`Resources/<lang>.lproj/Localizable.strings`) and automated unit test validation (`eachSupportedLanguageHasDedicatedFile`).
- SOTA 2026 AI Agent Governance expansion to 42 enterprise standards in `.agents/rules/` including Linux Foundation AAIF, Apple App Intents, OWASP Agentic Security ASI, and Hugging Face Actions-as-Code CodeAgent.
- Embedded release signing public key integrity verification in `AppUpdateTests.swift` (`embeddedUpdatePublicKeyIsValid`). Total automated test count increased to 287 tests.

## [1.2.0] — 2026-10-20

### Added

- Comprehensive 11-discipline chaos and security test matrix (`ChaosAndSecurityMatrixTests.swift`) with 17 dedicated automated tests covering Security (Zip-Slip traversal, zero CLI password exposure), Stress (2,000 flat entries, 35-level hierarchy depth, rapid parsing), Destructive (0-byte archives, corrupt random bytes), Penetration (quarantine user-approval bit stripping), Load & Volume (zip bomb `Int64.max` saturating sum), Endurance (multi-cycle staging cleanup under read-only permissions), Vulnerability Scanning (option injection shielding, Trojan Source Unicode spoofing detection, risky executable UTType detection), Red Team (standalone symlink exfiltration rejection, read-only and multi-volume in-place edit blocking), Fuzzing (listing parser mutations, malformed braces and negative sizes), and Chaos (process termination SIGKILL timeout after 2s grace period, `0o000`/`0o555` owner permissions recovery, high-concurrency reentrancy). Total automated test count increased to 230 tests.
- Deterministic, seeded fuzz suite (`FuzzTests.swift`) that feeds hostile and grammar-like input to every pure parser and path helper (listing, checksum, progress, timestamp, path normalization, tree build, naming, quarantine, open-safety) and asserts no crash, termination, and invariants (non-negative sizes, normalized ids), plus a depth regression suite (`ArchiveTreeDepthTests.swift`).
- Audit regression tests for the third and fourth hardening rounds (`AuditFixesTests.swift`, `AppModelTests.swift`): hard-link placeholders, control characters in names, trailing CR, link-mode vs. `D` attribute, combining marks after separators, destination symlinks, symlinked-archive edits, password-request binding, service-queue cancel, attribute preservation across in-place edits, non-cancellable re-list, protected-folder sources (live 7-Zip run with a planted symlink), placeholders below inaccessible folders. The concurrency and parser-fuzz loops of the chaos matrix now assert real results instead of discarding them. Total automated test count is now 273.
- Strengthening of the 11-discipline chaos and security test matrix (`ChaosAndSecurityMatrixTests.swift`): live stdin password delivery with `/bin/cat`, secret argument scans across all command builders, live read/network deny under `sandbox-exec`, structural tree assertions with `ArchiveTree.maxDepth` clamping, SplitMix64-seeded malformed and truncated real archives, end-to-end `com.apple.quarantine` propagation (with `0x0040` bit stripping on `run.command`, `0444`, `._*`), `Int64.max` saturating size accumulation, targeted `fcntl(F_GETPATH)` file descriptor leak tracking, and atomic extraction rollback. AppModel sandbox wiring verified with `confinedWiresSandboxProfileWhenSettingIsOn`. Total automated test count is now 276.
- Performance hardening for large listings and search responsiveness (`AppModel.swift`, `ArchiveBrowserView.swift`): offloaded `ArchiveTree.build` and `index` creation to cooperative `Task.detached` within `fetchListing`, cached `tree` and `nodeIndex` directly in `ArchiveContext` for $O(1)$ nested archive returns, and implemented debounced (60ms) asynchronous background search (`searchTask`) with `isSearching` overlay state for archives with $\ge 1,000$ entries. Added `asyncSearchForLargeArchiveRunsInBackgroundAndUpdatesDisplay` in `AppModelTests.swift`. Total automated test count is now 277.
- Native macOS Quick Look Preview Extension (`ArhivarQuickLook.appex`, `ArchiveQuickLookView.swift`, `PreviewViewController.swift`, `Support/QuickLook-Info.plist`): provides seamless Finder Spacebar preview for `.zip`, `.7z`, `.rar`, `.tar`, `.tar.gz`, `.xz`, `.bz2`, and `.iso` archives without opening the main app. Features a rich native SwiftUI interface displaying archive title, format pill, statistics (file/folder count, uncompressed and compressed size, compression ratio), password-protection lock badges, and a scrollable tree with SF Symbols, formatted sizes, and timestamps capped at 300 entries. Includes `QuickLookTests.swift` verifying parent bundle engine discovery, listing stats, and encrypted header detection. Total automated test count is now 280.

### Changed

- The About window's license buttons (Arhivar License, 7-Zip License, Third-Party Notices) now show the text read-only inside the app (`LicenseViewerSheet.swift`) instead of opening the file in the default text editor (usually TextEdit), where it could be edited. The sheet shows the publisher and license, and the text can be selected or copied with *Copy Text*. The 7-Zip license still prefers the updated engine's `License.txt`, then the bundled copy, then the 7-Zip website. Added `LicenseViewerTests.swift`. Total automated test count is now 285.

### Fixed

- Opening an archive whose metadata declared a very deeply nested entry path (thousands of path segments) could crash the app with a stack overflow while building the browse tree — triggered just by listing the archive, before any extraction. The browse tree is now depth-bounded (`ArchiveTree.maxDepth`); such entries remain fully counted and extractable, they are only not individually browsable past the cap. Found by the new fuzz suite.
- Opening an archive that declares an enormous number of entries could exhaust memory while listing it (the whole `7zz` output was buffered); the subprocess output is now capped (`CommandRunner.maxOutputBytes`, 512 MiB) and the operation stops with an error instead of running the machine out of memory.
- Terminal session files (`.term`) are now treated as risky and ask for confirmation before opening, like `.terminal` and `.command` (a `.term` file can run a shell command on open).
- `7zz` is kept away from more credential stores when reading archives and when creating/adding from a folder that symlinks into them: `~/.config/gcloud`, `~/.azure`, `~/.oci`, `~/.terraform.d`, `~/.m2`, `~/.gradle`, `~/.cargo`, `~/.gem` and VS Code settings.
- The 0-byte placeholder that `7zz` leaves for a rejected dangerous link is now removed even inside a read-only (`0555`) folder, so "Replace it" can no longer zero an existing same-named file there.
- An archive opened through a symbolic link (for example a Finder symlink to a download) now propagates the real file's quarantine flag to extracted items; previously the link's own (empty) attribute was read and nothing was flagged.
- An extremely long password (tens of thousands of characters) no longer freezes the app before 7-Zip starts: the data written to 7-Zip's standard input is kept under the pipe buffer size (the password is not changed; it is just repeated fewer times).
- A truncated archive that also contains a dangerous link is reported as a failure instead of being merged into the destination as "extracted with warnings"; error messages now keep 7-Zip's reason line (e.g. "Unexpected end of archive").
- A negative or overlarge "Physical Size" in a listing no longer produces a negative packed size in the status bar.
- **Sandbox narrowed for in-place edits:** adding, deleting and renaming inside an archive no longer give 7-Zip write access to the archive's whole parent folder (e.g. all of Downloads or your home folder). 7-Zip's temporary copy now goes to a private work folder (`-w`), and only that folder and the archive file itself are writable. A force-quit mid-edit no longer leaves an `archive.tmp` next to the archive either.
- **Sandbox narrowed for protected folders:** opening an archive that lives inside a protected folder (a Mail or Messages attachment, an app container) no longer makes that entire folder readable to 7-Zip; only the archive itself is. Split archives still open their sibling volumes.
- **Sandbox hardened:** 7-Zip can no longer launch other programs or reach system (mach) services while it runs, as defense in depth should a crafted archive ever exploit the engine.
- Extracting with "Replace it" into a destination folder that is itself read-only completes instead of stopping at the first item; replacing a folder by a file (or vice versa) keeps the old item until the new one is in place, so a locked file inside can no longer cause data loss; stale staging folders left behind by a crash on volumes without a system replacement directory are cleaned up.
- A partially downloaded archive is reported with 7-Zip's reason ("Unexpected end of archive") instead of "not an archive".
- Extracting a selected item that 7-Zip cannot match (for example a name containing a line break) now reports an error instead of claiming success; cancelling while the header-encryption check runs is no longer ignored.
- In a malformed TAR where a file also appears as a folder prefix of another entry, the file keeps its size and can be opened.
- **Hard links:** a TAR hard link whose target points outside the archive is refused by 7-Zip, which leaves a 0-byte placeholder; the app did not recognise hard-link entries, so with "Replace it" the placeholder could overwrite an existing same-named file with an empty one. Hard-link entries are now listed as links and their placeholders are removed like symlink placeholders.
- A name containing a NUL or another control character (pasted into Rename or the New Archive sheet) crashed the app when it was passed to 7-Zip; such names are now rejected (rename) or stripped (new archive).
- An entry whose name ends with a carriage return was listed without it, so it could be confused with the plain name and could not be extracted or opened individually; the CR is kept and flagged as a deceptive character.
- A crafted 7z entry carrying both the Windows "directory" attribute and a POSIX link mode was shown as a folder while 7-Zip extracts it as a link; it is now treated as a link so its refused placeholder is cleaned up.
- An entry whose name starts with a combining accent right after the separator (`Path = ́name`, `a/́b`) was dropped from the listing or merged into its parent; key/value and path splitting now work on bytes.
- When an item with the archive's name already exists at the destination and is a symlink (or a file), extraction no longer writes through the link into the folder it points to; the chosen conflict policy (skip, rename, replace) is applied to the link itself.
- An archive opened through a symlink is opened by its real path, so adding, deleting and renaming update the real file (under the narrowed sandbox this failed and left a `.tmp` copy beside the link; before that it replaced the link with a diverging copy).
- A password request opened for one archive (for example for Quick Look) is no longer applied to another archive opened in the meantime, and closing the archive dismisses its pending password request.
- Cancelling while a queued "Extract Here" waits for the running operation now also drops the queued archive; a cancel that lands during the cold-start engine check still shows a pending extraction-consent prompt.
- **Quarantine kept across edits:** adding, deleting or renaming inside a downloaded archive made 7-Zip rewrite the archive as a new file without its quarantine flag, Finder tags or permissions, so later extractions were no longer flagged for Gatekeeper and a private (`0600`) archive became world-readable. The archive's attributes are now captured before the edit and restored afterwards.
- After an in-place edit has been written, the follow-up re-list can no longer be cancelled (a cancel used to leave the old listing with a deleted item still selectable and stale previews); if the re-list really fails, the archive is closed and the error shown instead of keeping the pre-edit view.
- A cancel that lands after 7-Zip has finished extracting is honoured before link clean-up, quarantine propagation and the move into the destination; previously the destination was populated after Cancel.
- **Sandbox narrowed for sources:** creating or adding from a source that lives inside a protected folder (for example `~/.ssh/config` or a Mail attachment) no longer makes that whole folder readable to 7-Zip; only the chosen source is allowed, so a symlink planted in another source can no longer pull a secret into the archive when links are followed.
- The 0-byte placeholder of a refused link is removed even when it sits below read-only or inaccessible folders inside the archive.

## [1.1.2] — 2026-10-18

### Fixed

- Smart subfolder extraction ("When there is more than one item") now ignores macOS metadata (`.DS_Store`, `__MACOSX`, and `._*` AppleDouble files) when deciding whether to create a wrapper folder. Archives created on macOS containing a single root folder alongside macOS metadata now extract directly without creating an unwanted double folder (`Name/Name/…`).
- When Smart mode extracts such an archive directly into the destination, the macOS metadata beside the single item (`__MACOSX`, `.DS_Store`) is left out instead of being moved there, so the destination gets no `__MACOSX` folder and keeps its own `.DS_Store` (Finder view settings). Archives that contain only metadata, selected items, and the *Always* / *Never* options extract everything as before.
- Files whose names start with `._` (for example `._config`) were silently left out when extracting and did not get the quarantine flag, because macOS hides them from folder listings; they are now extracted, flagged and counted in the free-space check. Only real AppleDouble files (with the AppleDouble signature, or next to the file they describe) count as macOS metadata.

## [1.1.1] — 2026-10-18

### Fixed

- Files whose extension looks like a split ZIP volume (for example Nintendo 64 `.z64` or ZX Spectrum `.z80` files) are no longer treated as archives when there is no `.zip` with the same name next to them: dropping one offers a new archive instead of failing to open it, and inside an archive it opens with its own app.

## [1.1.0] — 2026-10-18

### Added

- **Smart subfolder extraction:** "Folder named after the archive" is now *When there is more than one item* (default), *Always* or *Never*. An archive with a single top-level item is extracted directly (no `Name/Name/…` nesting); an archive with several top-level items ("tarbomb") is gathered in a folder named after it. The old on/off preference is migrated (off → Never).
- **Exclude macOS metadata** (`.DS_Store`, `._*`, `__MACOSX`) when creating or adding to archives: an option in the New Archive sheet and in Settings › Compression.
- **Finder-style shortcuts:** ⌘↓ enters the selected folder or opens the selected file, ⌘I toggles the archive info, ⌘C copies the selected items as files (paste them in Finder while the archive is open), ⌘V adds the files on the clipboard to an editable archive. "Copy" is also in the context menu. The Edit menu's Cut, Copy, Paste and Select All are Arhivar commands that act on the archive table (⌘A selects every item in the current folder or search results) and pass through to text fields as usual.
- **One-step `.tar.gz`, `.tar.xz` and `.tar.bz2`** creation for folders and multiple files. (The official 7-Zip engine can extract `.zst` but cannot create it, so Zstandard creation is not offered.)
- **Nested archives:** double-clicking an archive inside an archive (or "Open in Arhivar" in the context menu) opens it in the browser; the path bar shows the enclosing archives, and clicking one or pressing ⌘↑ at the root returns to it. Nested archives are read-only.
- **Checksums:** "Checksums…" in the context menu and the Archive menu shows the CRC32, SHA-256 and BLAKE2sp of a file (`7zz h`) with a Copy button.
- **Document icons:** when Arhivar is chosen as the default app for an archive type (Get Info › Open with › Change All), Finder shows Arhivar's own icons in six families: ZIP, 7Z, RAR, TAR and compressed files (gz, bz2, xz, zst, …), disk images (ISO, DMG, VHD, VMDK, QCOW2, WIM, …) and other archives (CAB, DEB, RPM, XAR, split `.001`, …). The icons are drawn by `Scripts/make_document_icons.swift`.
- The archive info panel shows the archive comment, the number of solid blocks and the number of volumes.
- The welcome screen announces a new Arhivar release found by the check at launch (previously only visible in Settings › Advanced).
- Finder "Open With" and the services menu now list more archive types: Zstandard, LZ4, lzip, LZMA, WIM, VHDX, QCOW2, DEB, RPM, split `.001`, ARJ, LZH, SquashFS, UDF, CAB, CPIO, XAR, VMDK, VHD and the `.tgz`/`.tbz`/`.txz` variants.
- `build_app.sh` accepts `SIGN_IDENTITY` (default ad-hoc) for Developer ID signing; non ad-hoc identities get the hardened runtime and a timestamp.

### Security

- An archive declaring sizes that add up to more than `Int64.max` (zip bomb) no longer crashes the app; sizes are summed with saturation.
- Files added to an encrypted ZIP are encrypted with AES-256 like the rest of the archive (7-Zip used the weak ZipCrypto for them).
- Symbolic links that would point outside the destination after extraction are removed, and links 7-Zip wrote relative to the staging folder are made relative; extraction reports the skipped links as a warning instead of failing.
- "Replace it" no longer carries the old file's metadata over to the new file; the new file keeps the archive's quarantine flag.
- The temporary copies made when adding files into a subfolder are readable only by the user (`0700`).
- 7zz no longer gets read access to `~/.kube`, `~/.docker`, `~/.npmrc`, `~/.pypirc`, `~/.git-credentials` and browser profiles while reading an archive.
- AppleScript, Shortcuts, preference panes and Quick Look generators ask for confirmation before opening, and names hidden with Braille or Hangul blank characters are flagged as deceptive.
- A 7zz process that ignores the cancel request is killed after 2 seconds, so cancelling never hangs.
- A multi-line archive comment can no longer add fake items to the list or change the archive's type or size: the listing is split at 7-Zip's last separator line and the comment is read between its braces.
- Extracting selected items from a subfolder, dragging, copying and previewing check symbolic links against what is actually moved: links to sibling folders or absolute targets are dropped, a link selected on its own is not handed out, and the empty placeholder 7-Zip leaves for a rejected link no longer overwrites an existing file or shows up as content.
- Read-only and execute-only files (`0555`, `0444`, `0111`, `0000`, e.g. app binaries and `.command` scripts) now get the quarantine flag; macOS refused to write it, so they could open without a Gatekeeper check.
- Folders containing named pipes (FIFOs), sockets or device files no longer hang 7-Zip forever when creating an archive or adding files; those items are skipped.
- Creating archives and adding files keep 7-Zip away from personal folders (`~/.ssh`, Keychains, …) unless a source was picked from there, so a symbolic link inside a source folder cannot pull a key into the archive. Shell histories, app containers and HTTP storage were added to the protected folders.
- `.workflow`, `.action`, `.osax`, `.url` and `.webloc` files ask for confirmation before opening, and names hiding characters such as U+034F are flagged as deceptive (emoji presentation selectors are allowed).

### Fixed

- The app crashed ("No Observable object of type AppModel found") when returning to the archive root from a folder with the path bar or ⌘↑; the table's name cells no longer read the model from the environment.
- Adding files to a password-protected 7z whose file names were not encrypted turned file name encryption on.
- `.app` bundles and frameworks are archived with their symbolic links as links (they were stored as copies, about three times larger and with broken signatures).
- Creating or adding a file or folder whose name contains `*` or `?` could pick up other files matching it as a pattern.
- A 7zz stopped by an external signal was reported as "wrong password".
- TAR archives made with `tar -czf a.tgz .` showed a "." folder, and items with `./`, `//` or a trailing `/` in their path could not be navigated, extracted, renamed or deleted correctly.
- The Name column sorts like Finder ("file2" before "file10", case-insensitive, "Çanta" before "Zebra").
- Split archives: a new split archive is added to the recent archives and revealed by its first volume, opening `.002` (or `.part2.rar`) opens the first volume, and the archive size is the total of all volumes.
- When the app bundle is not writable, the 7-Zip update check no longer reports a false "update available".
- Cancelling "Extract Here with Arhivar" stops the whole batch instead of continuing with the next archive.
- Selecting files with the same name from different folders is caught in the New Archive sheet (their folders are shown) and when adding; previously 7-Zip failed with "Duplicate filename on disk".
- Extracting selected items while inside a subfolder no longer recreates the whole inner path at the destination.
- Dropping files on a path bar folder and then cancelling no longer changes the current folder; the drop is ignored while an operation runs.
- The New Archive sheet explains why Create is disabled when the password is not confirmed yet.
- The status bar and info panel count folders that exist only in file paths.
- Creating archives and editing archives in place check free disk space first (the archive size for edits; the source size for uncompressed formats and `.tar.*`).
- The first-launch update consent no longer collides with an archive opened with "Open With"; it is asked once the operation is finished.
- Opening several files from the Dock together with an archive now offers to create an archive with all of them, as dragging does.
- Quitting while inside a nested archive deletes the temporary folders of the enclosing archives too (previously they stayed until the next launch's cleanup).
- Creating an archive from sources with the same name is refused with a clear message even when the New Archive sheet is bypassed.
- Copying (⌘C) and calculating checksums show their own symbols in the progress overlay.
- Reloading an archive after an edit removes stale preview files; "Reset All Settings" no longer leaves the language or browser mode preference behind.
- An archive whose name or folder contains `*` or `?` (e.g. `backup*1.7z`) no longer lists, tests, extracts or checksums the other archives matching it.
- Extracting over earlier results with "Replace it" works when the existing files or folders are read-only.
- Temporary and staging folders that contain read-only folders are deleted instead of being left behind.
- Renaming a folder whose stored path ends with `/` no longer moves it into itself, and renaming to the name of another item in the same folder is refused (7-Zip would create two items with the same path).
- Adding files to a folder of a `./`-prefixed TAR archive works; items with `..` in their stored path are shown and extracted where 7-Zip writes them; a TAR with appended copies of a file counts it once.
- Inside a nested archive in tree view or while searching, the path bar and ⌘↑ lead back to the enclosing archive; Return and ⌘↓ on a folder in tree view open it.
- Closing the archive (⇧⌘W) while an operation runs is ignored (the archive used to come back when the operation finished), and an operation cancelled while 7-Zip is being located does not start afterwards.
- Choosing the outer archive in the sidebar while inside a nested archive returns to it without reloading it, keeping its password; the sidebar keeps it selected.
- Dropping files while an operation runs no longer opens the New Archive sheet, Quick Look from the context menu switches to the chosen item, and the table is rebuilt once when an archive loads.
- `release.sh` finds the CHANGELOG section of the exact version, `package.sh` lists outputs whose paths contain spaces, and `update-7zip.sh` signs 7-Zip installed into the fallback folder.
- A folder that exists only in the paths of `..`-prefixed TAR entries is extracted by its own path; previously everything under `..` came along.
- Symbolic links in the list: selecting all (⌘A) and copying (⌘C) copies everything except standalone links instead of failing with "code 0"; opening, previewing or checksumming a link explains why it can't be done, and links can't be dragged on their own.
- Adding or creating from nothing but named pipes, sockets or device files is refused with a clear message (adding used to pick up the whole source folder or an empty folder). A folder reached through a symbolic link is checked for pipes too when links are not stored as links, and a failed add removes its read-only temporary copies.
- New Archive (⌘N) and Open Archive (⌘O) are disabled while an operation runs (their result used to be dropped silently).
- Extracting with "Replace it" over folders left read-only (`0555`), unreadable or unenterable (`0444`, `0000`) by an earlier extraction works, also when a folder has to be replaced by a file; symbolic links inside such folders are checked and removed like any other, and the folders keep their permissions.
- "Extract Here" on the archive that is open and unlocked uses its password instead of asking again and forgetting it.
- The New Archive sheet says right away when the chosen items are only named pipes, sockets or device files, and keeps Create disabled.
- If a folder already has the new archive's name, the New Archive sheet says so and keeps Create disabled (it used to promise to replace it, compress everything and then fail); the folder is never touched.
- Archives that are read-only, locked or on a read-only disk are no longer offered for editing (adding, deleting or renaming failed with "Permission denied"); the toolbar explains why, and dropped files go to the New Archive sheet.
- Old-style multi-volume RAR archives (`.rar` with `.r00`, `.r01`, …) open from any volume, also with Extract Here.
- An archive declaring a negative size, or a size too large for a signed 64-bit number, can no longer shrink or skip the free-space check before extraction.
- Multi-part RAR archives (`.part01.rar`, `.part1.rar`, …) strip their volume suffix when extracted into a subfolder, so the resulting folder is named `film/` instead of `film.part01/`.
- Classic split ZIP archives (`.z01` … `.z99`) are recognized as archives and redirected to the master `.zip` volume when opened or sent to Extract Here.
- Multi-volume archives (such as split `.zip` and `.7z` archives with more than one volume) disable editing actions; 7-Zip cannot update multi-volume archives in place.

### Changed

- The archive listing is parsed without building an intermediate array of lines, and cached path icons are bounded.
- The `.dmg` is staged with `ditto` so bundle metadata is preserved.
- Creating an archive with the name of an existing one now **replaces** it instead of adding to it (gzip/xz, split and name-encrypted archives used to fail). The archive is built in a staging folder and moved into place only on success, so cancelling leaves nothing behind; stale split volumes are removed. The New Archive sheet warns about an existing first volume (`.001`) and rejects `.` and `..` as names.

## [1.0.2] — 2026-10-17

### Fixed

- When Arhivar was started from the Finder context menu (Open / Extract Here / Compress with Arhivar) or with "Open With", its main window never appeared, so the progress overlay could not be seen until the app was clicked. The main window now opens and comes to the front for every such request.

## [1.0.1] — 2026-10-17

### Security

- Passwords are passed to 7zz through standard input instead of the command line, so they cannot be read with `ps` while an operation runs.
- Extraction first goes to a staging folder on the same disk as the destination and is moved into place only on success. If the operation is cancelled, hits a CRC error or runs out of disk space, the destination is left untouched; existing files stay intact even with "Replace it" selected.
- Free disk space is checked before extraction, Quick Look and drag-to-Finder.
- 7zz runs isolated with `sandbox-exec` for every operation: no network access, it can write only to the operation's target folder, and while reading an archive it cannot read personal folders such as `~/.ssh` or Keychains. It can be turned off in Settings › Advanced; it is on by default.

### Fixed

- Choosing "Extract Here with Arhivar" or "Open with Arhivar" from the Finder context menu while the app was not running showed a "7-Zip engine not found" error. The operation now waits until the engine has been found.
- With the correct password, another error in an encrypted archive (for example a CRC error) could be reported as "wrong password".

### Changed

- The progress overlay shows "Opening…" and "Reading archive…" with a symbol animated for each operation. The symbol stays still when Reduce Motion is on.

## [1.0.0] — 2026-10-17

First release. macOS 26 (Tahoe) or later.

### Added

- **Archive browser**
  - **Folder view** like 7-Zip File Manager: double-click or Return to enter a folder, ⌘↑ to go up, clickable path bar
  - Expandable **tree view**; switch between the two with ⌘1 / ⌘2
  - Sortable columns (Name, Size, Packed, Modified, Method), Finder icons, lock icon on encrypted entries
  - Search across all subfolders, status bar, archive info panel
  - Fast listing of large archives (200,000 entries in about 1.3 seconds)
- **Quick Look:** preview the selected file with Space or ⌘Y
- **Drag to Finder:** a file or folder dragged from the list is extracted the moment it is dropped
- **Open:** 7z, ZIP, RAR, TAR, `.tar.gz`, `.tar.xz`, `.tar.bz2`, ISO, DMG and every other format 7-Zip can read
- **Extract:** extract everything or only the selection; choice of destination, a subfolder named after the archive, and what to do with existing files
- **Create archives:** 7z, ZIP, TAR, WIM, GZIP, BZIP2, XZ; compression level, AES-256, file name encryption (7z), split volumes
- **Edit archives (7z, ZIP, TAR, WIM):** add files to the current folder (toolbar, menu or drag and drop), delete (⌘⌫), rename; the password and file name encryption of encrypted archives are preserved
- **Finder context menu services:** "Extract Here with Arhivar" (several archives in turn, asking for a password when needed), "Open with Arhivar", "Compress with Arhivar"
- Password prompt with retry, progress indicator with cancel, notification when an operation finishes
- **Languages:** Turkish (default), English, Romanian; switch instantly inside the app
- **Appearance:** Automatic, Light, Dark
- **Settings** window (General, Compression, Advanced) and **About** window (licenses, manual, GitHub repository)
- **Arhivar update check:** offers a download link when GitHub Releases has a newer version (menu, Settings › Advanced, optional check at launch)
- **7-Zip updater** (`Scripts/update-7zip.sh`, `7-Zip-Guncelle.command`, in the app):
  - checks github.com/ip7z/7zip for the latest release and verifies it with SHA-256
  - updates `Vendor/7-Zip` in the project and/or the 7zz inside an app bundle, then re-signs the bundle
  - records the installed version in `Vendor/7-Zip/SOURCE.txt` (version, URL, SHA-256)
- **Packaging and publishing** (local; GitHub Actions is not used):
  - `Scripts/package.sh` / `Paketle.command`: tests, universal `.app`, `.dmg`, `.zip` and a SHA-256 file; 7-Zip is included in the bundle
  - `Scripts/release.sh` / `Yayimla.command`: packages, creates the `v<version>` tag and uploads to GitHub Releases
  - `Scripts/set-version.sh`: `Support/Info.plist` is the single source of the version
- 7-Zip 26.04 included in the project under `Vendor/7-Zip`
- 74 tests: core, app model and integration with the real 7zz
- Installation and first-launch (ad-hoc signature) instructions in the README
- MIT license and third-party notices (7-Zip: GNU LGPL + unRAR restriction)

### Security

- Files extracted from an archive downloaded from the internet keep the archive's quarantine (Gatekeeper) flag. The "user approved" bit is not carried over. This applies to Extract, Extract Here, Quick Look, double-click to open and drag to Finder.
- Files that can run code or change the system (`.command`, `.pkg`, `.mobileconfig`, Unix programs without an extension…) require confirmation before they are opened.
- Invisible or direction-changing characters that can hide a file's real extension (e.g. U+202E) are shown in the list as `⟦U+202E⟧`, with a warning icon.
- Preview and drag files are kept in a per-archive folder with `0700` permissions. The folder is deleted when the archive is closed, when another archive is opened and when the app quits; leftovers from earlier runs are cleaned up at launch.
- Escapes such as `../` in archive paths cannot leave the temporary folder. Selected item names are never treated as wildcards.
- The app asks for permission on first launch before connecting to GitHub; the launch check is off by default.
