// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import Testing
@testable import Arhivar
@testable import ArhivarCore

/// Projedeki Vendor/7-Zip/7zz (yoksa ARHIVAR_7ZZ).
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
private final class ShortcutFixture {
    let workspace: URL
    let testDefaults: TestDefaults
    let settings: AppSettings
    let model: AppModel

    init() throws {
        testDefaults = try TestDefaults("ArhivarShortcutTests")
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
struct ShortcutActionsTests {
    @Test func compressWritesNewArchiveWithFreeName() async throws {
        let fixture = try ShortcutFixture()
        defer { fixture.cleanUp() }
        let sources = [fixture.url("source")]

        let first = try await ShortcutActions.compress(sources, format: .zip, name: "bundle", model: fixture.model)
        #expect(first.archive == fixture.url("bundle.zip"))
        #expect(first.message == fixture.settings.t(.intentResultCompressed))
        let original = try Data(contentsOf: first.archive)

        // The same name again: the existing archive stays untouched and the new one gets a free name.
        let second = try await ShortcutActions.compress(sources, format: .zip, name: "bundle.zip", model: fixture.model)
        #expect(second.archive == fixture.url("bundle_1.zip"))
        #expect(try Data(contentsOf: first.archive) == original)

        // The result lists the source items and is not encrypted.
        let listed = try await ShortcutActions.listing(second.archive, model: fixture.model)
        #expect(Set(listed.paths).isSuperset(of: ["source/note.txt", "source/sub/b.txt"]))
    }

    @Test func compressDefaultsToSevenZipAndSanitisesTheName() async throws {
        let fixture = try ShortcutFixture()
        defer { fixture.cleanUp() }
        fixture.settings.defaultFormat = .gzip
        #expect(ShortcutActions.format(nil, settings: fixture.settings) == .sevenZip)
        fixture.settings.defaultFormat = .tarXz
        #expect(ShortcutActions.format(nil, settings: fixture.settings) == .tarXz)

        let sources = [fixture.url("source")]
        #expect(ShortcutActions.destination(for: sources, name: "../.hidden", format: .sevenZip) == fixture.url("hidden.7z"))
        #expect(ShortcutActions.destination(for: sources, name: "  ", format: .sevenZip).lastPathComponent == ArchiveNaming.suggestedName(for: sources) + ".7z")
    }

    @Test func compressWithoutFilesIsRefused() async throws {
        let fixture = try ShortcutFixture()
        defer { fixture.cleanUp() }
        await #expect(throws: ShortcutActions.Failure(message: fixture.settings.t(.intentErrorNoFiles))) {
            _ = try await ShortcutActions.compress([], format: nil, name: nil, model: fixture.model)
        }
    }

    @Test func extractGoesNextToArchiveAndNeverReplaces() async throws {
        let fixture = try ShortcutFixture()
        defer { fixture.cleanUp() }
        fixture.settings.overwriteMode = .replace
        let archive = try await fixture.makeArchive("pack.7z", format: .sevenZip)
        // A folder with the archive's name already exists and must stay as it is.
        try FileManager.default.createDirectory(at: fixture.url("pack"), withIntermediateDirectories: false)
        try "keep\n".write(to: fixture.url("pack/keep.txt"), atomically: true, encoding: .utf8)

        let result = try await ShortcutActions.extract(archive, model: fixture.model)
        #expect(result.message == fixture.settings.t(.intentResultExtracted))
        #expect(result.item != fixture.url("pack"))
        #expect(result.item.deletingLastPathComponent().standardizedFileURL == fixture.workspace.standardizedFileURL)
        #expect(FileManager.default.fileExists(atPath: result.item.appendingPathComponent("source/note.txt").path))
        #expect(try String(contentsOf: fixture.url("pack/keep.txt"), encoding: .utf8) == "keep\n")
        #expect(!FileManager.default.fileExists(atPath: fixture.url("pack/source").path))
        #expect(fixture.model.alert == nil)
    }

    @Test func encryptedArchivesAreRefused() async throws {
        let fixture = try ShortcutFixture()
        defer { fixture.cleanUp() }
        let refused = ShortcutActions.Failure(message: fixture.settings.t(.intentErrorEncrypted))
        let lockedNames = try await fixture.makeArchive("names.7z", format: .sevenZip, password: "test-only", encryptNames: true)
        let lockedItems = try await fixture.makeArchive("items.zip", format: .zip, password: "test-only")

        for archive in [lockedNames, lockedItems] {
            await #expect(throws: refused) { _ = try await ShortcutActions.listing(archive, model: fixture.model) }
            await #expect(throws: refused) { _ = try await ShortcutActions.extract(archive, model: fixture.model) }
        }
        // Nothing was extracted and no password question was opened.
        #expect(!FileManager.default.fileExists(atPath: fixture.url("names").path))
        #expect(!FileManager.default.fileExists(atPath: fixture.url("items").path))
        #expect(fixture.model.passwordRequest == nil)
    }

    @Test func listingIsCappedWithANote() async throws {
        let fixture = try ShortcutFixture()
        defer { fixture.cleanUp() }
        let many = fixture.url("source/many")
        try FileManager.default.createDirectory(at: many, withIntermediateDirectories: false)
        for index in 0...ShortcutActions.maxListedItems {
            try Data().write(to: many.appendingPathComponent("f\(index)"))
        }
        let archive = try await fixture.makeArchive("many.zip", format: .zip)
        let listed = try await ShortcutActions.listing(archive, model: fixture.model)
        #expect(listed.paths.count == ShortcutActions.maxListedItems)
        let total = try await fixture.model.shortcutEntries(of: archive).count
        #expect(total > ShortcutActions.maxListedItems)
        #expect(listed.message == fixture.settings.t(.intentResultListedCapped, ShortcutActions.maxListedItems, total))
    }

    @Test func nonArchiveIsRefused() async throws {
        let fixture = try ShortcutFixture()
        defer { fixture.cleanUp() }
        await #expect(throws: ShortcutActions.Failure.self) {
            _ = try await ShortcutActions.listing(fixture.url("source/note.txt"), model: fixture.model)
        }
        await #expect(throws: ShortcutActions.Failure.self) {
            _ = try await ShortcutActions.extract(fixture.url("source"), model: fixture.model)
        }
    }
}

/// Every title, description and parameter name in the actions is an LKey, so Shortcuts finds it in all three tables.
@Test func shortcutStringsAreLocalizationKeys() throws {
    let source = try String(contentsOf: packageRoot.appendingPathComponent("Sources/Arhivar/ShortcutActions.swift"), encoding: .utf8)
    let regex = try NSRegularExpression(pattern: #"(?:title: |IntentDescription\(|name: |LocalizedStringResource = )"(intent[A-Za-z]+)""#)
    let keys = Set(regex.matches(in: source, range: NSRange(source.startIndex..., in: source)).map {
        String(source[Range($0.range(at: 1), in: source)!])
    })
    #expect(keys.count == 11)
    let known = Set(LKey.allCases.map(\.rawValue))
    #expect(keys.subtracting(known).isEmpty)
    var tables: [String: [String: String]] = [:]
    for code in AppLanguage.supportedCodes {
        let url = packageRoot.appendingPathComponent("Resources/\(code).lproj/Localizable.strings")
        tables[code] = try #require(StringTable.load(contentsOf: url))
    }
    for key in keys {
        for code in AppLanguage.supportedCodes { #expect(tables[code]?[key]?.isEmpty == false, "\(code): \(key)") }
    }
    // Turkish and Romanian carry real translations of the action texts (the format word is the same in English and Romanian).
    for key in keys where key != "intentFormatParameter" {
        #expect(tables["tr"]?[key] != tables["en"]?[key], "tr: \(key)")
        #expect(tables["ro"]?[key] != tables["en"]?[key], "ro: \(key)")
    }
}
