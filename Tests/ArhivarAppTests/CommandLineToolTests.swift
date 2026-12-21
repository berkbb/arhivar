// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import Testing
@testable import Arhivar
@testable import ArhivarCore

/// The project's Vendor/7-Zip/7zz (or ARHIVAR_7ZZ).
private let packageRoot = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
private let engineURL: URL? = {
    let candidates = [
        ProcessInfo.processInfo.environment["ARHIVAR_7ZZ"],
        packageRoot.appendingPathComponent("Vendor/7-Zip/7zz").path,
    ].compactMap { $0 }
    return candidates.map { URL(fileURLWithPath: $0) }.first { FileManager.default.isExecutableFile(atPath: $0.path) }
}()

/// Each test gets its own temporary folder, its own defaults suite and an AppModel that runs the real 7zz.
@MainActor
private final class ToolFixture {
    let workspace: URL
    let testDefaults: TestDefaults
    let settings: AppSettings
    let model: AppModel
    private(set) var out: [String] = []
    private(set) var err: [String] = []

    init() throws {
        testDefaults = try TestDefaults("ArhivarToolTests")
        workspace = FileManager.default.temporaryDirectory.appendingPathComponent(testDefaults.name, isDirectory: true)
        try FileManager.default.createDirectory(at: workspace.appendingPathComponent("source/sub"), withIntermediateDirectories: true)
        try "hello\n".write(to: workspace.appendingPathComponent("source/note.txt"), atomically: true, encoding: .utf8)
        try "nested\n".write(to: workspace.appendingPathComponent("source/sub/b.txt"), atomically: true, encoding: .utf8)
        settings = AppSettings(defaults: testDefaults.defaults, bundle: .main)
        settings.customEnginePath = engineURL?.path
        settings.revealAfterOperation = false
        settings.subfolderMode = .always
        model = AppModel(settings: settings, defaults: testDefaults.defaults)
    }

    func url(_ path: String) -> URL { workspace.appendingPathComponent(path) }

    func cleanUp() {
        try? FileManager.default.removeItem(at: workspace)
        testDefaults.remove()
    }

    /// Runs the tool with fresh output buffers and returns its exit code.
    func run(_ arguments: String..., interrupted: Bool = false) async -> Int32 {
        out = []
        err = []
        return await CommandLineTool.run(
            arguments, model: model, interrupted: { interrupted }, out: { self.out.append($0) }, err: { self.err.append($0) }
        )
    }

    /// An archive made directly with 7zz (optionally encrypted), next to the source folder.
    func makeArchive(_ name: String, format: ArchiveFormat, password: String? = nil, encryptNames: Bool = false) async throws -> URL {
        let options = CreateOptions(
            sources: [url("source")], destination: url(name), format: format, level: .fast, password: password, encryptFileNames: encryptNames
        )
        let runner = CommandRunner(executableURL: try #require(engineURL))
        try SevenZipError.check(try await runner.run(SevenZipCommand.create(options), input: options.input))
        return url(name)
    }
}

@Suite(.enabled(if: engineURL != nil, "7zz not found"), .serialized)
@MainActor
struct CommandLineToolTests {
    @Test func compressListAndExtractRoundTrip() async throws {
        let fixture = try ToolFixture()
        defer { fixture.cleanUp() }
        let source = fixture.url("source").path

        #expect(await fixture.run("compress", "--format", "zip", "--name", "bundle", source) == CommandLineTool.ExitCode.success)
        #expect(fixture.out == [fixture.url("bundle.zip").path])
        #expect(fixture.err.isEmpty)
        let original = try Data(contentsOf: fixture.url("bundle.zip"))

        // The same name again: the existing archive stays untouched and the new one gets a free name.
        #expect(await fixture.run("compress", "--format", "ZIP", "--name", "bundle", "--", source) == CommandLineTool.ExitCode.success)
        #expect(fixture.out == [fixture.url("bundle_1.zip").path])
        #expect(try Data(contentsOf: fixture.url("bundle.zip")) == original)

        #expect(await fixture.run("list", fixture.url("bundle.zip").path) == CommandLineTool.ExitCode.success)
        #expect(Set(fixture.out).isSuperset(of: ["source/note.txt", "source/sub/b.txt"]))
        #expect(fixture.err.isEmpty)

        // A folder with the archive's name already exists and must stay as it is.
        try FileManager.default.createDirectory(at: fixture.url("bundle"), withIntermediateDirectories: false)
        try "keep\n".write(to: fixture.url("bundle/keep.txt"), atomically: true, encoding: .utf8)
        #expect(await fixture.run("extract", fixture.url("bundle.zip").path) == CommandLineTool.ExitCode.success)
        let item = URL(fileURLWithPath: try #require(fixture.out.first))
        #expect(fixture.out.count == 1)
        #expect(item != fixture.url("bundle"))
        #expect(FileManager.default.fileExists(atPath: item.appendingPathComponent("source/note.txt").path))
        #expect(try String(contentsOf: fixture.url("bundle/keep.txt"), encoding: .utf8) == "keep\n")
        #expect(!FileManager.default.fileExists(atPath: fixture.url("bundle/source").path))
        #expect(fixture.model.alert == nil)
    }

    @Test func toolLeavesFinderRecentsAndSettingsAlone() async throws {
        let fixture = try ToolFixture()
        defer { fixture.cleanUp() }
        #expect(!fixture.model.isCommandLineTool)
        #expect(await fixture.run("compress", "--format", "7z", fixture.url("source").path) == CommandLineTool.ExitCode.success)
        #expect(fixture.model.isCommandLineTool)
        // The new archive is not added to the app's recent archives, and the reveal setting is as it was.
        #expect(fixture.model.recentArchives.isEmpty)
        #expect(fixture.testDefaults.defaults.object(forKey: "recentArchives") == nil)
        #expect(fixture.testDefaults.defaults.object(forKey: "revealAfterOperation") as? Bool == false)
    }

    @Test func encryptedArchivesAreRefused() async throws {
        let fixture = try ToolFixture()
        defer { fixture.cleanUp() }
        let lockedNames = try await fixture.makeArchive("names.7z", format: .sevenZip, password: "test-only", encryptNames: true)
        let lockedItems = try await fixture.makeArchive("items.zip", format: .zip, password: "test-only")

        for archive in [lockedNames, lockedItems] {
            for command in ["list", "extract"] {
                #expect(await fixture.run(command, archive.path) == CommandLineTool.ExitCode.failure)
                #expect(fixture.out.isEmpty)
                #expect(fixture.err.first == fixture.settings.t(.intentErrorEncrypted))
            }
        }
        // Nothing was extracted and no password question stays open.
        #expect(!FileManager.default.fileExists(atPath: fixture.url("names").path))
        #expect(!FileManager.default.fileExists(atPath: fixture.url("items").path))
        #expect(fixture.model.passwordRequest == nil)
    }

    @Test func aStoppedCommandReportsTheInterruption() async throws {
        let fixture = try ToolFixture()
        defer { fixture.cleanUp() }
        // A failure after the user stopped the tool is reported as the stop, not as a broken archive.
        #expect(await fixture.run("list", fixture.url("source/note.txt").path, interrupted: true) == CommandLineTool.ExitCode.interrupted)
        #expect(fixture.err == [fixture.settings.t(.errorCancelled)])
        #expect(await fixture.run("list", fixture.url("source/note.txt").path) == CommandLineTool.ExitCode.failure)
    }

    @Test func wrongUsageAndMissingFilesHaveTheirOwnExitCodes() async throws {
        let fixture = try ToolFixture()
        defer { fixture.cleanUp() }
        let settings = fixture.settings
        let source = fixture.url("source").path
        let hint = settings.t(.cliHelpHint)

        #expect(await fixture.run() == CommandLineTool.ExitCode.usage)
        #expect(fixture.err == [settings.t(.cliUsage)])
        #expect(fixture.out.isEmpty)

        for flag in ["help", "--help", "-h"] {
            #expect(await fixture.run(flag) == CommandLineTool.ExitCode.success)
            #expect(fixture.out == [settings.t(.cliUsage)])
            #expect(fixture.err.isEmpty)
        }
        #expect(await fixture.run("version") == CommandLineTool.ExitCode.success)
        #expect(fixture.out == [AppInfo.version])

        #expect(await fixture.run("shred", source) == CommandLineTool.ExitCode.usage)
        #expect(fixture.err == [settings.t(.cliErrorUnknownCommand, "shred"), hint])
        #expect(await fixture.run("compress") == CommandLineTool.ExitCode.usage)
        #expect(fixture.err == [settings.t(.cliErrorNoFiles), hint])
        #expect(await fixture.run("compress", "--format", "rar", source) == CommandLineTool.ExitCode.usage)
        #expect(fixture.err == [settings.t(.cliErrorUnknownFormat, "rar"), hint])
        #expect(await fixture.run("compress", source, "--name") == CommandLineTool.ExitCode.usage)
        #expect(fixture.err == [settings.t(.cliErrorMissingValue, "--name"), hint])
        #expect(await fixture.run("compress", "--password", "x", source) == CommandLineTool.ExitCode.usage)
        #expect(fixture.err == [settings.t(.cliErrorUnknownOption, "--password"), hint])
        #expect(await fixture.run("list") == CommandLineTool.ExitCode.usage)
        #expect(fixture.err == [settings.t(.cliErrorOneArchive), hint])
        #expect(await fixture.run("extract", source, source) == CommandLineTool.ExitCode.usage)
        #expect(fixture.err == [settings.t(.cliErrorOneArchive), hint])

        let missing = fixture.url("absent.zip").path
        for command in ["list", "extract", "compress"] {
            #expect(await fixture.run(command, missing) == CommandLineTool.ExitCode.noInput)
            #expect(fixture.err == [settings.t(.cliErrorFileNotFound, missing)])
            #expect(fixture.out.isEmpty)
        }
        // Nothing was written by any refused command.
        #expect(try FileManager.default.contentsOfDirectory(atPath: fixture.workspace.path) == ["source"])
    }

    @Test func entryNamesCannotSteerTheTerminal() async throws {
        let fixture = try ToolFixture()
        defer { fixture.cleanUp() }
        // An entry whose name carries an escape sequence and a line break.
        let hostile = "red\u{1B}[31m\nline.txt"
        try "x\n".write(to: fixture.url("source").appendingPathComponent(hostile), atomically: true, encoding: .utf8)
        let archive = try await fixture.makeArchive("hostile.zip", format: .zip)
        let entries = try await fixture.model.shortcutEntries(of: archive).count

        #expect(await fixture.run("list", archive.path) == CommandLineTool.ExitCode.success)
        #expect(fixture.out.count == entries)
        for line in fixture.out {
            #expect(!line.unicodeScalars.contains { $0.properties.generalCategory == .control })
        }

        #expect(CommandLineTool.terminalSafe("a\u{1B}[2J\nb\u{7}") == "a⟦U+001B⟧[2J⟦U+000A⟧b⟦U+0007⟧")
        #expect(CommandLineTool.terminalSafe("a\u{1B}\nb\u{7}", keepingLines: true) == "a⟦U+001B⟧\nb⟦U+0007⟧")
        #expect(CommandLineTool.terminalSafe("plain name.txt") == "plain name.txt")
    }
}

/// The binary runs as the tool only when it is started through the name `arhivar-cli`, directly or through further links.
@MainActor @Test func toolInvocationIsRecognisedThroughLinks() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ArhivarToolLinks-\(UUID().uuidString)", isDirectory: true)
    let macOS = folder.appendingPathComponent("Arhivar.app/Contents/MacOS", isDirectory: true)
    let bin = folder.appendingPathComponent("bin", isDirectory: true)
    try FileManager.default.createDirectory(at: macOS, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let binary = macOS.appendingPathComponent("Arhivar")
    try Data().write(to: binary)
    // The link inside the bundle is relative, as the build script writes it; the user's own link is absolute.
    try FileManager.default.createSymbolicLink(atPath: macOS.appendingPathComponent("arhivar-cli").path, withDestinationPath: "Arhivar")
    try FileManager.default.createSymbolicLink(at: bin.appendingPathComponent("arhivar"), withDestinationURL: macOS.appendingPathComponent("arhivar-cli"))
    try FileManager.default.createSymbolicLink(atPath: bin.appendingPathComponent("loop").path, withDestinationPath: "loop")
    try FileManager.default.createSymbolicLink(at: bin.appendingPathComponent("other"), withDestinationURL: binary)

    #expect(CommandLineTool.realBinary(invokedAt: binary.path) == nil)
    #expect(CommandLineTool.realBinary(invokedAt: bin.appendingPathComponent("other").path) == nil)
    #expect(CommandLineTool.realBinary(invokedAt: bin.appendingPathComponent("loop").path) == nil)
    #expect(CommandLineTool.realBinary(invokedAt: macOS.appendingPathComponent("arhivar-cli").path) == binary.path)
    #expect(CommandLineTool.realBinary(invokedAt: bin.appendingPathComponent("arhivar").path) == binary.path)
}

/// The tool's texts exist in all three tables as real translations, and the help names every command in each language.
@MainActor @Test func toolStringsAreTranslated() throws {
    let keys = LKey.allCases.map(\.rawValue).filter { $0.hasPrefix("cli") }
    #expect(keys.count == 9)
    var tables: [String: [String: String]] = [:]
    for code in AppLanguage.supportedCodes {
        let url = packageRoot.appendingPathComponent("Resources/\(code).lproj/Localizable.strings")
        tables[code] = try #require(StringTable.load(contentsOf: url))
    }
    for key in keys {
        for code in AppLanguage.supportedCodes { #expect(tables[code]?[key]?.isEmpty == false, "\(code): \(key)") }
        #expect(tables["tr"]?[key] != tables["en"]?[key], "tr: \(key)")
        #expect(tables["ro"]?[key] != tables["en"]?[key], "ro: \(key)")
    }
    for code in AppLanguage.supportedCodes {
        let usage = try #require(tables[code]?["cliUsage"])
        for command in ["compress", "extract", "list", "version", "help"] {
            #expect(usage.contains("\(CommandLineTool.name) \(command)"), "\(code): \(command)")
        }
        for format in ShortcutActions.formats { #expect(usage.contains(format.fileExtension), "\(code): \(format.fileExtension)") }
    }
}
