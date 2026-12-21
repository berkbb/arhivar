// SPDX-License-Identifier: GPL-3.0-only
import AppIntents
import ArhivarCore
import Foundation
import UniformTypeIdentifiers

// Kestirmeler eylemleri: "Dosyaları Sıkıştır", "Arşivi Çıkar", "Arşiv İçeriğini Listele". Kestirmeler eylemleri
// `Contents/Resources/Metadata.appintents`'ten tanır; bu klasörü `Scripts/build_app.sh` derleyicinin çıkardığı sabit
// değerlerden `appintentsmetadataprocessor` ile üretir. Başlıklar, açıklamalar ve parametre adları düz dizgelerdir: her biri
// `Localizable.strings`'teki bir LKey anahtarıdır (Kestirmeler onu uygulamanın dil tablosunda arar).
// Eylemler uygulamanın kendi yollarından geçer (kum havuzlu 7zz, hazırlık klasörü, bağlantı ayıklama, karantina, boş alan);
// yalnızca yeni dosya yazar, var olan hiçbir öğeyi ezmez. Parola parametresi yoktur: şifreli arşiv reddedilir, oluşturulan
// arşiv şifrelenmez. İletiler kısadır, dosya adı ya da içerik taşımaz; ayrıntı günlüktedir.

/// Eylemlerin test edilebilir gövdesi.
enum ShortcutActions {
    /// Listelenen en çok öğe; fazlası iletide belirtilir.
    static let maxListedItems = 1000

    /// Kestirmenin göstereceği hata; ileti dosya adı içermez.
    struct Failure: Error, Equatable {
        let message: String
    }

    /// Kestirmeler'in sunduğu biçimler: uygulamanın ek soru sormadan, birden çok dosya ve klasörle yazdığı biçimler.
    static let formats: [ArchiveFormat] = [.sevenZip, .zip, .tarGzip, .tarXz]

    /// Seçilmeyen biçim: uygulamanın varsayılanı (sunulan biçimlerden biriyse), yoksa 7z.
    static func format(_ chosen: ArchiveFormat?, settings: AppSettings) -> ArchiveFormat {
        if let chosen { return chosen }
        return formats.contains(settings.defaultFormat) ? settings.defaultFormat : .sevenZip
    }

    /// Yeni arşivin yeri: ilk öğenin yanı; ad verilmediyse oluşturma sayfasının önerdiği ad. Aynı adlı öğe varsa boş bir ad.
    static func destination(for sources: [URL], name: String?, format: ArchiveFormat) -> URL {
        let directory = sources[0].deletingLastPathComponent()
        var base = (name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        base = (base as NSString).lastPathComponent
        while base.hasPrefix(".") { base.removeFirst() }
        if base.lowercased().hasSuffix("." + format.fileExtension) { base = String(base.dropLast(format.fileExtension.count + 1)) }
        if base.isEmpty { base = ArchiveNaming.suggestedName(for: sources) }
        let url = directory.appendingPathComponent(base + "." + format.fileExtension)
        return StagedExtraction.itemType(url) == nil ? url : StagedExtraction.uniqueURL(for: url)
    }

    /// Arşivdeki öğelerin yolları (en çok `maxListedItems`) ve ileti. Şifreli adlar ya da şifreli öğeler reddedilir.
    static func listing(_ archive: URL, model: AppModel) async throws -> (paths: [String], message: String) {
        let entries = try await model.shortcutEntries(of: archive)
        let paths = entries.map(\.path)
        let shown = Array(paths.prefix(maxListedItems))
        let message = paths.count > shown.count
            ? model.settings.t(.intentResultListedCapped, shown.count, paths.count)
            : model.settings.t(.intentResultListed, paths.count)
        return (shown, message)
    }

    /// Arşivi yanına çıkarır; sonuç çıkan öğe (klasör ya da tek öğe).
    static func extract(_ archive: URL, model: AppModel) async throws -> (item: URL, message: String) {
        let settings = model.settings
        // Parola sorusu pencere açardı: şifreli arşiv baştan reddedilir.
        _ = try await model.shortcutEntries(of: archive)
        let (status, item) = await model.extractInBackground(archive)
        switch status {
        case .extracted, .warnings:
            guard let item else { throw Failure(message: settings.t(.intentErrorExtractFailed)) }
            return (item, settings.t(status == .extracted ? .intentResultExtracted : .intentResultExtractedWarnings))
        case .skipped:
            throw Failure(message: settings.t(.errorNotArchive))
        case .failed, .cancelled:
            throw Failure(message: settings.t(.intentErrorExtractFailed))
        }
    }

    /// Öğeleri sıkıştırır; sonuç yeni arşiv. Uygulamanın oluşturma yolu (`createArchive`) kullanılır.
    static func compress(_ sources: [URL], format chosen: ArchiveFormat?, name: String?, model: AppModel) async throws -> (archive: URL, message: String) {
        let settings = model.settings
        guard !sources.isEmpty else { throw Failure(message: settings.t(.intentErrorNoFiles)) }
        try await model.requireEngineForShortcut()
        await model.waitUntilIdle()
        let format = format(chosen, settings: settings)
        let options = CreateOptions(
            sources: sources, destination: destination(for: sources, name: name, format: format), format: format,
            level: format.supportsCompressionLevel ? settings.defaultLevel : .normal, multithreaded: settings.multithreaded,
            storeSymlinks: settings.storeSymlinks, excludeMacMetadata: settings.excludeMacMetadata
        )
        model.createArchive(options)
        await model.waitUntilIdle()
        guard StagedExtraction.itemType(options.firstOutput) != nil, model.lastOperationOutcome == .succeeded else {
            // Ayrıntı günlüğe yazıldı; pencere açık değilken bekleyen bir uyarı kalmasın.
            model.alert = nil
            throw Failure(message: settings.t(.intentErrorCompressFailed))
        }
        return (options.firstOutput, settings.t(.intentResultCompressed))
    }

    /// Kestirmenin verdiği dosyalar: yalnızca diskteki öğeler.
    static func urls(_ files: [IntentFile]) -> [URL] {
        files.compactMap(\.fileURL)
    }
}

extension AppModel {
    /// 7zz hazır değilse Kestirmeler hatası.
    func requireEngineForShortcut() async throws {
        await ensureEngine()
        guard engineURL != nil, engineStatus != .missing else {
            throw ShortcutActions.Failure(message: settings.t(.errorEngineNotFound))
        }
    }

    /// Arşivin girdileri, parolasız ve kum havuzunda listelenir (açma yolundaki gibi). Şifreli adlar ya da şifreli
    /// öğeler `intentErrorEncrypted` olur: parola yalnızca Arhivar'ın penceresinde sorulur.
    func shortcutEntries(of archive: URL) async throws -> [ArchiveEntry] {
        guard ArchiveNaming.isArchive(archive) || StagedExtraction.itemType(archive) == .typeRegular else {
            throw ShortcutActions.Failure(message: settings.t(.errorNotArchive))
        }
        try await requireEngineForShortcut()
        guard let engineURL else { throw ShortcutActions.Failure(message: settings.t(.errorEngineNotFound)) }
        let first = ArchiveNaming.firstVolume(of: archive)
        do {
            let runner = confined(CommandRunner(executableURL: engineURL), archive: first)
            let listed = try await runner.run(SevenZipCommand.list(archive: first), input: SevenZipCommand.passwordInput(nil))
            try SevenZipError.check(listed)
            let entries = ListingParser.parse(listed.stdout, fallbackName: ArchiveNaming.streamItemName(for: first)).entries
            if entries.contains(where: \.isEncrypted) { throw SevenZipError.wrongPassword }
            return entries
        } catch SevenZipError.wrongPassword {
            throw ShortcutActions.Failure(message: settings.t(.intentErrorEncrypted))
        } catch SevenZipError.engineNotFound {
            throw ShortcutActions.Failure(message: settings.t(.errorEngineNotFound))
        } catch SevenZipError.notArchive {
            throw ShortcutActions.Failure(message: settings.t(.errorNotArchive))
        } catch {
            AppLog.shared.error(.archive, "Shortcuts listing failed", detail: AppLog.describe(error).1)
            throw ShortcutActions.Failure(message: settings.t(.intentErrorListFailed))
        }
    }
}

/// Kestirmenin gösterdiği hata: uygulamanın dilindeki ileti, dosya adı içermez.
struct ShortcutIntentError: Error, CustomLocalizedStringResourceConvertible {
    let message: String
    var localizedStringResource: LocalizedStringResource { LocalizedStringResource("\(message)") }
}

/// Kestirmeler'de seçilebilen arşiv biçimi.
enum ShortcutArchiveFormat: String, AppEnum {
    case sevenZip
    case zip
    case tarGzip
    case tarXz

    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "intentFormatType")
    // Biçim adları her dilde aynıdır (bkz. `ArchiveFormat.displayName`).
    static let caseDisplayRepresentations: [ShortcutArchiveFormat: DisplayRepresentation] = [
        .sevenZip: "7z",
        .zip: "ZIP",
        .tarGzip: "TAR.GZ",
        .tarXz: "TAR.XZ",
    ]

    var format: ArchiveFormat {
        switch self {
        case .sevenZip: .sevenZip
        case .zip: .zip
        case .tarGzip: .tarGzip
        case .tarXz: .tarXz
        }
    }
}

struct CompressFilesIntent: AppIntent {
    static let title: LocalizedStringResource = "intentCompressTitle"
    static let description = IntentDescription("intentCompressDescription")
    static let supportedModes: IntentModes = .background

    @Parameter(title: "intentFilesParameter", supportedContentTypes: [.item, .folder], inputConnectionBehavior: .connectToPreviousIntentResult)
    var files: [IntentFile]

    @Parameter(title: "intentFormatParameter")
    var format: ShortcutArchiveFormat?

    @Parameter(title: "intentNameParameter")
    var name: String?

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> & ProvidesDialog {
        do {
            let result = try await ShortcutActions.compress(ShortcutActions.urls(files), format: format?.format, name: name, model: .shared)
            return .result(value: IntentFile(fileURL: result.archive), dialog: IntentDialog(LocalizedStringResource("\(result.message)")))
        } catch let failure as ShortcutActions.Failure {
            throw ShortcutIntentError(message: failure.message)
        }
    }
}

struct ExtractArchiveIntent: AppIntent {
    static let title: LocalizedStringResource = "intentExtractTitle"
    static let description = IntentDescription("intentExtractDescription")
    static let supportedModes: IntentModes = .background

    @Parameter(title: "intentArchiveParameter", supportedContentTypes: [.item], inputConnectionBehavior: .connectToPreviousIntentResult)
    var archive: IntentFile

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> & ProvidesDialog {
        do {
            guard let url = archive.fileURL else { throw ShortcutActions.Failure(message: AppModel.shared.settings.t(.intentErrorNoFiles)) }
            let result = try await ShortcutActions.extract(url, model: .shared)
            return .result(value: IntentFile(fileURL: result.item), dialog: IntentDialog(LocalizedStringResource("\(result.message)")))
        } catch let failure as ShortcutActions.Failure {
            throw ShortcutIntentError(message: failure.message)
        }
    }
}

struct ListArchiveContentsIntent: AppIntent {
    static let title: LocalizedStringResource = "intentListTitle"
    static let description = IntentDescription("intentListDescription")
    static let supportedModes: IntentModes = .background

    @Parameter(title: "intentArchiveParameter", supportedContentTypes: [.item], inputConnectionBehavior: .connectToPreviousIntentResult)
    var archive: IntentFile

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<[String]> & ProvidesDialog {
        do {
            guard let url = archive.fileURL else { throw ShortcutActions.Failure(message: AppModel.shared.settings.t(.intentErrorNoFiles)) }
            let result = try await ShortcutActions.listing(url, model: .shared)
            return .result(value: result.paths, dialog: IntentDialog(LocalizedStringResource("\(result.message)")))
        } catch let failure as ShortcutActions.Failure {
            throw ShortcutIntentError(message: failure.message)
        }
    }
}
