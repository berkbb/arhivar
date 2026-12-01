# Development

## Requirements

- macOS 26 or later
- Xcode 26 or later (Swift 6.2+). The universal build needs full Xcode; the Command Line Tools are not enough.

## Folder layout

```
Arhivar/
├── Package.swift
├── Sources/
│   ├── ArhivarCore/          UI-independent, tested logic
│   │   ├── CommandRunner.swift     Process execution, progress, timeout, cancellation, error classification
│   │   ├── ArchiveOptions.swift    Formats, levels, 7zz arguments (l, t, x, a)
│   │   ├── ArchiveEditing.swift    Edit commands (a, d, rn), AddPlan, ItemExtractor, drag-out, navigation helpers
│   │   ├── ArchiveListing.swift    `7zz l -slt` parser and statistics
│   │   ├── ArchiveTree.swift       Folder tree from the flat list, sorting, search
│   │   ├── Engine.swift            Finding 7zz and choosing a version, updater wrapper, naming helpers (split volumes)
│   │   ├── Checksums.swift         `7zz h` command and checksum parser
│   │   ├── StagedExtraction.swift  Staging folder, merge policy, symlink checks, smart subfolder, disk space
│   │   └── Localization.swift      AppLanguage, StringTable, LKey (all string keys)
│   └── Arhivar/              SwiftUI app (default isolation: MainActor)
│       ├── ArhivarApp.swift        Scenes, menu commands, AppDelegate
│       ├── AppModel.swift          App state and every 7zz operation
│       ├── AppSettings.swift       UserDefaults preferences, appearance, localization and formatting
│       ├── FinderServices.swift    Finder context menu services
│       └── Views/                  Views
├── Resources/                {tr,en,ro}.lproj/Localizable.strings, ServicesMenu.strings, AppIcon.icns,
│                             DocumentIcons/{zip,7z,rar,tar,disk,archive}.icns
├── Support/Info.plist        Bundle info, document types, NSServices
├── Scripts/                  build_app.sh, package.sh, update-7zip.sh, make_icon.swift, make_document_icons.swift
├── Vendor/7-Zip/             The 7zz bundled into the app, with its license and manual
├── Tests/ArhivarCoreTests/   Core unit and integration tests
├── Tests/ArhivarAppTests/    App model (AppModel) flow tests
├── Paketle.command           Double-click to package
├── Yayimla.command           Double-click to publish to GitHub Releases
├── 7-Zip-Guncelle.command    Double-click to update 7-Zip
├── .agents/                  Agent governance: AGENTS.md, context/ (wikis, roadmap), rules/, skills/
├── CLAUDE.md, .claude/       Graphify rules, skill and pre-search hook for Claude Code
└── .graphifyrc, .graphifyignore   Graphify settings; the graph itself is in the git-ignored graphify-out/
```

## Architecture

- Arhivar does not link against 7-Zip. It runs the unmodified `7zz` program as a separate process (this is also how it stays LGPL compliant).
- All 7zz arguments are produced and tested by `SevenZipCommand`. File names always come after the `--` separator. When working on selected items, `-spd` is passed so that `*` and `?` in names are not treated as wildcards. For `a` (create, add), `-spd` is passed only when a source name contains `*` or `?`, because `-spd` also turns off the wildcards of the `-x` exclusion patterns (`-xr!._*`).
- `a` stores symbolic links as links (`-snl`, Settings › Compression) and, when chosen, excludes `.DS_Store`, `._*` and `__MACOSX`. Adding to an encrypted ZIP passes `-mem=AES256`.
- `.tar.gz` / `.tar.xz` / `.tar.bz2` are created in two steps: a tar in a staging folder on the destination volume (named after the destination, because gzip stores the inner name), then compressed into the destination. The official 7zz cannot compress Zstandard (`E_NOTIMPL`).
- `CommandRunner`:
  - leaves stdin empty: if a password is requested, 7zz stops instead of hanging, and the error is classified as `wrongPassword`.
  - reads the percentages in the `-bsp1` output and reports them as progress.
  - terminates the process when its task is cancelled.
- The archive listing is read by `ListingParser`. `ArchiveTree` also creates intermediate folders that have no entry of their own in the archive.
- **Paths:** `ArchiveEntry.path` / `ArchiveNode.id` are normalized (`./src//a/` → `src/a`) for the tree, navigation and selection. 7zz matches items only by the raw path it listed, so every command gets `archivePath` (`AppModel.archivePath(for:)`); for an intermediate folder it is derived from a child's raw path (`ArchiveTree.rawPrefix`).
- **Sizes** are summed with `saturatingAdding` so archives that declare absurd sizes cannot overflow `Int64`.
- **Editing:**
  - `7zz rn` and `7zz d` match a folder path as a prefix, so a single command covers every child item even when the folder has no entry of its own (verified by tests).
  - Adding into a subfolder: `AddPlan` copies the files into the target path structure inside a temporary folder (instant on APFS) and runs 7zz there with relative paths.
- **Quarantine:** `Quarantine.propagate` applies the archive's `com.apple.quarantine` value to the items written after the extraction started (by ctime). The "user approved" bit (0x40) is cleared. 7zz does not do this by itself.
- **Safe opening:** `OpenSafety.executableKind` detects risky types and the execute bit; `hasDeceptiveCharacters` detects invisible and direction-changing characters.
- **Temporary files:** `$TMPDIR/Arhivar/session-<UUID>` (0700) is kept per archive and deleted when the archive is closed. `ItemExtractor.sweepStale` removes folders older than 6 hours at launch.
- **Listing parser:** lines are split at the byte level, block fields are kept as `Substring`s, and dates are read with `ListingParser.parseTimestamp` (no DateFormatter). Across daylight saving transitions the result matches DateFormatter; tests check this.
- **Passwords:** never passed as arguments. `SevenZipCommand.passwordInput` writes the password to 7zz's stdin; `l`, `t`, `x`, `d` and `rn` prompt for it themselves, and `a` gets a bare `-p`. If the password is unknown, stdin is empty and 7zz stops with `Break signaled`; this is classified as "password required".
- **Staged extraction:** `StagedExtraction` creates a folder on the same volume as the destination (`itemReplacementDirectory`, or a hidden `.arhivar-staging-*` folder as a fallback). 7zz extracts into it, then the overwrite policy is applied in Swift while moving the items into the destination. It never writes through symbolic links in the destination.
  - `secureSymlinks` removes links that resolve outside the extracted tree and rewrites the absolute links 7zz points into the staging folder as relative ones. "Replace it" uses `.usingNewMetadataOnly` and re-checks the quarantine flag.
  - `contentRoot(in:stripping:)` drops the current folder's path when selected items are extracted from a subfolder; `destination(for:base:archiveName:mode:)` applies the subfolder rule (`SubfolderMode.smart` looks at the extracted top-level items).
- **Nested archives:** `AppModel.archiveStack` keeps the enclosing archives (listing, password, session folder, folder and selection). The nested archive is extracted into the parent's session folder, gets its own session folder and is read-only. `returnToArchive(level:)` and `goUp()` at the root pop the stack and delete the nested sessions.
- **Disk space:** `DiskSpace` / `InsufficientSpaceError` compare the unpacked size of the selection with `volumeAvailableCapacityForImportantUsage` minus a 1 GB reserve. Before writing an archive, `requiredForWriting` asks for the current archive size (7zz writes an updated copy next to it) plus the source size when the result is not compressed (tar, wim, "store", the `.tar.*` intermediate tar); for compressed output the final size is unknown, so sources are not counted.
- **Sandbox:** `SandboxProfile.forOperation` generates SBPL rules for each operation, and `CommandRunner` starts 7zz with `/usr/bin/sandbox-exec -p … -D W0=…`. Paths are resolved with `realpath(3)`, because `URL.resolvingSymlinksInPath()` strips the `/private` prefix and the rule would not match. Personal folders are blocked only while an archive is being read (list, test, extract, delete, rename); they are not blocked for create and add, because the user chooses the sources there. If a profile is set but `sandbox-exec` cannot be run, `CommandRunner` throws `SevenZipError.sandboxUnavailable` and does not start `7zz` (fail-closed); only turning the setting off (no profile) runs `7zz` directly. Tests can pass another launcher through the internal `CommandRunner(executableURL:sandbox:sandboxLauncher:)`.
- **Arhivar update check:** `AppUpdateChecker.parse(_:repository:)` accepts the release page only as `https://github.com/<repository>/releases/…` and a download only as `https://github.com/<repository>/releases/download/…` (exact host, no user info or other port, `..` resolved), because the Download button hands the address to `NSWorkspace.open`. A bad page rejects the response; a bad download falls back to the page.
- **Cold launch:** Finder services and "Open With" can arrive while the app is still starting. If the engine has not been checked yet, `perform` shows "Opening…" and waits for `ensureEngine()`.
- **Log:** `AppLog` (ArhivarCore) is the single logging entry point. Each entry goes to the unified log (`Logger`, subsystem `com.babadogantech.arhivar`, one category per `AppLog.Category`; summary `public`, detail `private`; `info` entries at `OSLogType.info`, which Console hides by default and macOS does not persist, warnings and errors at `.error`), to `~/Library/Logs/Arhivar/Arhivar.log` (0600 in a 0700 folder; tab-separated, escaped; rotated once to `Arhivar.1.log` at 1 MiB) and to memory (last 2,000 entries, also loaded from the files at launch). Summaries never contain file names, paths or passwords; those go to the detail. Under `swift test` the shared log is memory-only (`Bundle.main` is not the app). `CommandRunner` logs every run (`7zz x`, exit code, duration) and the real cause of a launch failure; `AppModel` logs the launch environment (version, macOS, architecture, processor count), engine checks, opened archives, every error it handles and every alert it shows; `DragBatch` logs drag steps. `LogStore` / `LogView` show it in the Log window (Window › Show Log, ⌥⌘L).
- **Engine selection:** a custom 7zz chosen in Settings always wins. Otherwise only the copy in the app bundle is used; the fallback folder (`~/Library/Application Support/Arhivar/engine`), Homebrew and `/usr/local` are never searched or run automatically.

## Document icons

`CFBundleDocumentTypes` in `Support/Info.plist` has one entry per archive type (33), each with its own `CFBundleTypeIconFile` named after the format: `zip`, `7z`, `rar`; the compressed group `tar`, `gz`, `tgz`, `bz2`, `tbz`, `xz`, `txz`, `z`, `zst`, `lz4`, `lz`, `lzma`; the disk-image group `iso`, `dmg`, `vmdk`, `vhd`, `vhdx`, `qcow2`, `squashfs`, `udf`, `wim`; the archive group `cab`, `cpio`, `xar`, `deb`, `rpm`, `split` (labelled `001`), `arj`, `lzh`; and `archive` for the `public.archive` catch-all (no label). Formats in one group share the drawing and colour (orange layers, teal disc, grey box) and differ by the label, so a `.tar.xz` shows "XZ" and a `.tgz` shows "TGZ"; at 16 and 32 px only the group drawing is shown. The icon follows the UTI macOS assigns, so `.tar.gz` and `.gz` both get "GZ" (`org.gnu.gnu-zip-archive`) while `.tgz` gets "TGZ". Every entry keeps `LSHandlerRank = Alternate`, so Arhivar never takes over a type by itself; Finder shows the icons only for types the user makes Arhivar the default for. Each `CFBundleTypeName` must exist in every `InfoPlist.strings` (`infoPlistStringsCoverEveryVisibleName`). `DocumentIconTests` checks that every type has its `.icns`, that the icon set matches the generator's families and that each UTI belongs to exactly one type. The `.icns` files hold 16 to 512 px (`256x256@2x`); the 33 files take about 6 MB.

On the first launch of a new build, `FinderIconRefresh.registerIfBuildChanged()` (called from `applicationDidFinishLaunching`) re-registers the bundle with `LSRegisterURL` and stores the build in `registeredBuild` (not part of `AppSettings.Key.all`). Settings › Advanced › Finder › "Refresh Finder Icons" does the same on demand and then relaunches Finder and Dock after a confirmation. Neither can clear the system icon cache, which belongs to `_iconservices`. If Finder keeps showing an old or system icon after Arhivar was made the default for a type, re-register the installed app and relaunch Finder by hand, and clear the cache if that is not enough (`sudo rm -rf /Library/Caches/com.apple.iconservices.store`):

```bash
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f /Applications/Arhivar.app
killall Finder
```

The icons are drawn in code (no SF Symbols, which Apple's license does not allow in icons). They go up to 512 px (no 1024 px layer) to keep the six icons at about 1.7 MB; one icon per format (33 icons) was tried and came to about 10 MB, so formats share their family's icon.

```bash
swift Scripts/make_document_icons.swift Resources/DocumentIcons --preview /tmp/document-icons.png
```

`build_app.sh` copies `Resources/DocumentIcons/*.icns` into the bundle (and draws them if they are missing). After changing the icons, Finder may keep the old ones until the Launch Services and icon caches refresh (re-register the app or log out and back in).

## Adding strings (localization)

1. Add the key to the `LKey` enum in `Sources/ArhivarCore/Localization.swift`.
2. Add the same key to **all three** files: `Localizable.strings` under `Resources/tr.lproj`, `en.lproj` and `ro.lproj`.
3. Format specifiers (`%@`, `%ld`, `%1$@`) must be the same in all three languages. If the order changes between languages, use positional specifiers (`%1$…`).

`swift test` catches missing or extra keys and mismatched specifiers. Views always get text through `settings.t(.key)`; no hard-coded strings.

## Build, test, package

```bash
swift build                      # quick development build
swift test                       # 351 tests (ArhivarCoreTests + ArhivarAppTests); real-7zz tests use Vendor/7-Zip/7zz
./Scripts/build_app.sh           # universal build/Arhivar.app (ARCHS=native for this Mac only)
./Scripts/package.sh             # tests + .app + dist/Arhivar-<version>.dmg, .dmg.sig, .dmg.relsig, SHA256SUMS.txt
./Scripts/package.sh --update-7zip   # update Vendor/7-Zip first, then package
```

The same tasks can be run from Finder by double-clicking `Paketle.command` and `7-Zip-Guncelle.command`.

### Pre-release stress round

```bash
./Scripts/stress-test.sh                 # real app: large quarantined extraction, cancel, password archives, Quick Look
./Scripts/stress-test.sh --skip-app      # Finder Quick Look only (no accessibility permission needed)
./Scripts/stress-test.sh --files 50000   # larger extraction archive
```

- It drives the installed app (`--app` to choose another) through accessibility with language-independent identifiers (`arhivar.progress`, `arhivar.progress.cancel`, `arhivar.password`, `arhivar.password.cancel`, `arhivar.browser`) and **never sends keystrokes**, so it is safe to keep working in another app.
- The app that runs the script needs the Accessibility permission (System Settings › Privacy & Security › Accessibility, called "Aygıt Denetimi ve Veri Erişimi" on macOS 27). When the script runs inside Claude Code, the permission belongs to Claude Code's inner `claude.app`, not to `Claude.app` or `osascript`.
- macOS only exposes windows on the current desktop to accessibility. Keep Arhivar's window on the current desktop during the app round; otherwise the round is skipped with a clear message.
- The settings it changes (extract folder, subfolder mode, reveal in Finder) are restored on exit, including on failure or Ctrl-C.
- Checks: all files extracted with the quarantine flag, worst UI response under 1500 ms during extraction and cancel, "Cancelling…" shown immediately, nothing written on cancel, a password asked for every password-protected archive, the Quick Look extension starting for every fixture, and no new crash report.

The version number is read from `CFBundleShortVersionString` in `Support/Info.plist`. For a new release, update that field and `CHANGELOG.md`.

## Publishing a release (locally)

Releases are distributed only through GitHub Releases. GitHub Actions is not used; releases are published from this Mac with `Scripts/release.sh` or `Yayimla.command`.

1. `./Scripts/set-version.sh 1.1.0`: changes the version in Info.plist and increments the build number.
2. In `CHANGELOG.md`, add a `## [1.1.0] — <date>` heading below `## [Unreleased]` and move the entries under it. The script takes the release notes from this section.
3. Commit the changes and `git push`.
4. Run `./Scripts/release.sh --dry-run`, then `./Scripts/release.sh` (or `--draft`).

`release.sh` does the following:
- checks that the working copy is clean, that you are on `main`, that the local branch matches `origin/main` and that the tag has not been used yet;
- runs `package.sh`;
- creates and pushes the `v<version>` tag;
- replaces release notes larger than 120,000 bytes (GitHub accepts at most 125,000 characters) with a link to `CHANGELOG.md` at the tag, before packaging and tagging;
- uploads the `.dmg`, its two Ed25519 signatures and `SHA256SUMS.txt` with `gh release create`.

Both signatures come from the same key. `.dmg.sig` covers only the bytes of the `.dmg` and exists for versions up to 1.7.2, which require it. `.dmg.relsig` covers `arhivar-update-v1\n<version>\n<SHA-256 of the dmg>\n` (`update_signing.swift sign-release`), so a disk image signed for one version is refused when offered as another; later versions require it and do not accept `.dmg.sig` on its own. Keep publishing both.

The single source of the repository name is the `ArhivarRepository` key in Info.plist. The About window and the app's update check use it too.

**Privacy:** the app asks for permission on first launch. If allowed, at launch it requests only the public release lists from the GitHub API (`api.github.com/repos/<repo>/releases/latest` and `ip7z/7zip`). While the repository is private, the Arhivar check reports that there is no public release yet.

## 7-Zip update flow

`update-7zip.sh` picks its target as follows:

| Run from | Updated |
| --- | --- |
| The project (`Scripts/`) | `Vendor/7-Zip/` |
| Inside the app (`Arhivar.app/Contents/Resources/`) | That app's `Contents/MacOS/7zz`; the bundle is then ad-hoc re-signed |
| The app bundle is not writable | `~/Library/Application Support/Arhivar/engine/` (the bundle's 7zz version counts as the installed version and the fallback copy is not run to read its version; Arhivar does not use that copy unless it is chosen as the custom 7zz in Settings, and says so after the install) |
| `--dest` / `--app` given | The given targets (more than one is allowed) |

Architecture (`--arch arm64 | x86_64 | universal`): since 7-Zip 26.06 the macOS download is split into `7zNNNN-mac.tar.xz` (arm64 only) and `7zNNNN-mac-x64.tar.xz` (x86_64 only); up to 26.05 there was one universal package. `universal` downloads both, verifies both digests and merges them with `lipo -create` into one `7zz`. Without `--arch`, a target whose current `7zz` is universal stays universal and any other target gets this Mac's architecture (`uname -m`); the project default (`Vendor/7-Zip`), `package.sh --update-7zip` and `7-Zip-Guncelle.command` always use `universal`, because the app is built universal. The `check` output includes `ARCH=`.

Download: the `github.com/…/releases/download/` URL is tried first; if it fails (on 2026-11-08 GitHub's Frankfurt edge answered 504 for every release download), the same asset is fetched from its GitHub API URL (`api.github.com/repos/ip7z/7zip/releases/assets/<id>` with `Accept: application/octet-stream`). Both URLs must belong to `ip7z/7zip`.

Verification steps:
1. The SHA-256 digest reported by the GitHub API is compared with each downloaded file.
2. Each file is checked to be Mach-O, and the (merged) `7zz` must contain the requested architecture(s).
3. The version reported by the downloaded `7zz` is compared with the tag. A `7zz` that does not contain this Mac's architecture cannot be run and is accepted on steps 1 and 2 alone.
4. The file is first copied under a temporary name, then moved into place in a single step, so a half-finished install is never left behind.
5. `package.sh` refuses to package when the bundled `7zz` lacks an architecture the app is built for (`ARCHS`).

`SOURCE.txt` records `version`, `archs`, the package (`asset`, `url`, `sha256`) and, for a merged engine, `asset_x64`, `url_x64`, `sha256_x64`.

## Finder services

The services are defined under `NSServices` in `Support/Info.plist`; their titles come from the `ServicesMenu.strings` files. They are registered with `NSUpdateDynamicServices()` when the app first launches. In Finder they appear under right-click › **Quick Actions** or **Services**. If they are missing, they can be enabled in System Settings › Keyboard › Keyboard Shortcuts › Services.

### Background Extract Here for other apps

Another app (Descarcator) can hand archives to Arhivar without a window and without waiting for it (`ExtractHandoff` in ArhivarCore):

- **Support:** `Support/Info.plist` › `ArhivarExtractHandoff` (integer, contract version, currently 1). Callers read it without launching Arhivar and use the Finder service when it is missing.
- **Request:** the caller builds an open-documents Apple event (`aevt`/`odoc`, the archives as a list of file URLs) with one extra string parameter `'ArXh'` holding its own opaque request ID (1–64 letters, digits or `-`), sets it as `NSWorkspace.OpenConfiguration.appleEvent` and calls `NSWorkspace.openApplication(at:configuration:)` (`activates = false`). Passing the archives to `open(_:withApplicationAt:configuration:)` as well is not needed and could produce a second, plain open. `AppDelegate.application(_:open:)` reads the parameter from the current Apple event; without it (Finder, "Open With", a browser) the archive opens in the window as before. There is no URL scheme, so a web page cannot start an extraction.
- **Work:** each archive is extracted next to itself through the Extract Here queue, with the same subfolder, same-name and quarantine rules. No window opens unless a password is needed; errors and warnings go to the log (Window › Show Log) instead of an alert.
- **Result:** one distributed notification `com.babadogantech.arhivar.extractHandoffFinished` per request, with the request ID as its object and `userInfo` = `["version": 1, "results": [...]]`, one of `extracted`, `warnings`, `failed`, `cancelled`, `skipped` per file in request order. It carries no paths or names, because every process in the session can read distributed notifications.
- **Lifetime:** if a request is what launched Arhivar, Arhivar quits by itself 4 s after the last result notification has been posted (`HandoffAutoQuit`, Descarcator item 506), so back-to-back requests reuse the same process. It never quits after a normal launch or when it was already running, once the user opens an archive or a window, clicks the Dock icon, activates it or uses a Finder service (from then on it keeps the usual rule: closing the last window quits), and the decision is re-checked when the 4 s end, so a password question, a visible window, a queued or running extraction or a new request keeps it open. The App Log records the background-only launch, a takeover by the user and the quit, without paths.
- Tests: `ExtractHandoffTests` (event parsing, payload, Info.plist key, no URL scheme), `AppModelTests.backgroundExtract…` (real 7zz in a temporary folder; the notification is replaced by a recorder, and `onHandoffsSettled` follows it) and `HandoffAutoQuitTests` (the quit decision, the grace period with a manual clock, reopen and activation through `AppDelegate`; nothing is terminated).

## Agent tooling (`.agents/` and Graphify)

Coding agents read [`.agents/AGENTS.md`](.agents/AGENTS.md) first: it holds the invariants (process boundary, sandbox, staged extraction, quarantine, localization), the workflow and a repository map. `.agents/rules/` keeps one file per adopted agent standard (index: `about_rules.md`), `.agents/skills/` the test, snapshot and engine procedures, and `.agents/context/` the domain and code-graph wikis, the roadmap and the rejected specs.

The code knowledge graph comes from [Graphify](https://github.com/Graphify-Labs/graphify) (`uv tool install graphifyy`). It is built from code only, locally and without an LLM:

```bash
GRAPHIFY_NO_TIPS=1 GRAPHIFY_QUERY_LOG_DISABLE=1 GRAPHIFY_BACKEND=off graphify extract . --code-only
GRAPHIFY_BACKEND=off graphify cluster-only . --no-label
graphify query "how does extraction staging work?"
```

The output goes to the git-ignored `graphify-out/`. The Claude Code skill and its pre-search reminder (`CLAUDE.md`, `.claude/`) are versioned; the git hooks that refresh the graph after commits and the `graph.json` merge driver are per clone, so run `graphify hook install` once after cloning. The skill files are Apache-2.0 (see [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)); details and privacy rules are in [`.agents/rules/graphify_knowledge_graph.md`](.agents/rules/graphify_knowledge_graph.md).

## Known limitations and unverified points

- The UI could not be checked with screenshots in this environment; it was verified that the app launches and runs without errors. Drag to Finder, Quick Look and the services menu should be tried by hand.
- ⌘C / ⌘V / ⌘A: SwiftUI's `onCopyCommand` / `onPasteCommand` are never reached from the hierarchical `Table`, and neither `copy:` nor `selectAll:` has a target there, so the Edit menu's pasteboard group is replaced. `AppModel.copyCommand` / `pasteCommand` / `selectAllCommand` send the action on to the first responder while a text field is being edited (`AppModel.isEditingText`) and otherwise copy or add archive items. Covered by `BrowserViewTests` with a private pasteboard; pasting the copied files into Finder has not been tried by hand. The copied files live in the archive's session folder and are deleted when the archive is closed.
- **Drag to Finder lives on the table rows, not in the cells:** `TableRow.draggable` lets `NSOutlineView` drag the whole selection (⌘A) and leaves clicks, selection and the context menu to the table; a `.draggable` inside `NameCell` carried only one row and competed with the table's mouse handling. `TableRow.itemProvider` is not a substitute: it writes only `public.item`, which Finder does not turn into a file, while `TableRow.draggable` with a `Transferable` also provides `public.file-url`. Rows dragged together are extracted in one 7zz run (`DragBatch`). Both types are *promised* (`NSPasteboardWritingOptions.promised`): the target app asks for the file during the drop and SwiftUI answers by blocking the main thread until the `FileRepresentation` export returns (main-queue work does not run meanwhile). Extracting only then froze Arhivar inside the drag-and-drop exchange, and after a few drops into Word dragging stopped until relaunch. `AppModel.dragItem` therefore calls `DragBatch.prefetch()` (off the main thread) right after the drag's rows are collected; selections above `DragBatch.prefetchLimit` (512 MiB) still extract on the first request. `BrowserViewTests.selectedRowsDragToFinderTogether` checks the writers and the file URLs Finder would read, and `singleRowDragsExtractBeforeEachDrop` drags single rows eight times in a row and requires each file to exist before the drop; a real drop into Word and onto the Desktop still has to be tried by hand.
- **Long item lists go through a list file:** macOS limits a process's arguments and environment to 1 MiB together (ARG_MAX), so ⌘A over thousands of items used to stop 7-Zip from starting at all (reported as "engine not found"). `CommandRunner.run` passes `ItemListFile.fitting` over every command; above 256 KiB of item names it writes them to a private list file (`-scsUTF-8 -i@file`, placed before `--` because 7-Zip does not expand `@file` after it). 7-Zip trims leading and trailing whitespace on list lines, unquotes a fully quoted line and fails on an empty list, so such names stay direct. Item names in tests must come from the 7-Zip listing: Foundation writes file names to disk decomposed (NFD), and 7-Zip matches names byte for byte.
- **Table cells must not use `@Environment` for observable objects:** the hierarchical `Table` updates re-inserted rows without the environment objects, which crashed with "No Observable object of type AppModel found". `NameCell` gets the model and settings as properties. `BrowserViewTests` renders `ContentView` in an off-screen window to catch this kind of crash.
- `update-7zip.sh install --force` was run on 2026-10-17 with 26.04 against both a folder target and an app copy. Download, SHA-256, installation and re-signing were verified. On 2026-11-08 the upgrade from 26.05 to 26.06 was run against folder targets and an installed `Arhivar.app` with `--arch arm64`, `x86_64` and `universal`, and through the API fallback with `github.com` unreachable (curl steered to a given GitHub edge with a `CURL_HOME/.curlrc` `resolve` line). Running the x86_64 slice was not possible on that Apple Silicon Mac without Rosetta; it was verified by digest and `lipo`.
- The app is ad-hoc signed and not notarized. On another Mac, Gatekeeper approval is required on first launch. For distribution, a Developer ID signature and notarization should be added (an Xcode Personal Team's "Apple Development" certificate is not enough). Before that, the in-app 7-Zip updater must stop writing `7zz` into the app bundle and re-signing it ad-hoc, which would break the Developer ID signature and the notarization seal; it should write only to `~/Library/Application Support/Arhivar/engine`. See roadmap item 2 (Distribution).
- RAR can only be extracted; the unRAR license forbids creating RAR archives.
- In-place editing is limited to 7z, ZIP, TAR and WIM; split archives cannot be edited.
