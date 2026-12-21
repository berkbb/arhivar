// SPDX-License-Identifier: GPL-3.0-only
import ArhivarCore
import Darwin
import Foundation

// Komut satırı aracı: `Arhivar.app/Contents/MacOS/arhivar-cli`. Bu ad uygulamanın kendi ikilisine giden bir bağlantıdır;
// ikili bu adla (ya da bu ada giden başka bir bağlantıyla) çalıştırıldığında pencere açmaz, komutu çalıştırıp çıkar.
// Üç komut Kestirmeler eylemleriyle aynı gövdeleri kullanır (`ShortcutActions`): kum havuzlu 7zz, hazırlık klasörü,
// bağlantı ayıklama, karantina, boş alan. Yalnızca yeni dosya yazılır, var olan hiçbir öğe ezilmez. Parola seçeneği
// yoktur: şifreli arşiv reddedilir, oluşturulan arşiv şifrelenmez. Sonuç (yol ya da liste) standart çıktıya, iletiler
// standart hataya yazılır; iletiler uygulamanın dilindedir. Arşivden gelen adlar güvenilmez veridir: terminale
// yazılmadan önce denetim karakterleri görünür yer tutuculara çevrilir.
enum CommandLineTool {
    /// Paketteki bağlantının adı.
    static let name = "arhivar-cli"

    /// Çıkış kodları (sysexits): 0 başarı, 64 kullanım hatası, 66 girdi yok, 70 işlem başarısız, 130 durduruldu.
    enum ExitCode {
        static let success: Int32 = 0
        static let usage: Int32 = 64
        static let noInput: Int32 = 66
        static let failure: Int32 = 70
        static let interrupted: Int32 = 130
    }

    /// Yanlış yazılmış komut ya da seçenek.
    private struct UsageError: Error {
        let message: String
    }

    /// Verilen dosya yok.
    private struct InputError: Error {
        let message: String
    }

    // MARK: - Çağrılma biçimi

    /// İkili araç olarak mı çağrıldı? Çalıştırılan yoldan başlayıp bağlantılar izlenir; adımlardan birinin adı
    /// `arhivar-cli` ise sonuç zincirin sonundaki gerçek ikilidir, değilse nil (uygulama penceresiyle açılır).
    static func realBinary(invokedAt path: String, fileManager: FileManager = .default) -> String? {
        var current = path
        var isTool = false
        for _ in 0..<32 {
            if (current as NSString).lastPathComponent == name { isTool = true }
            guard let target = try? fileManager.destinationOfSymbolicLink(atPath: current) else { break }
            current = target.hasPrefix("/") ? target : ((current as NSString).deletingLastPathComponent as NSString).appendingPathComponent(target)
        }
        return isTool ? current : nil
    }

    /// Sürecin çalıştırıldığı yol (bağlantılar çözülmeden).
    static var executablePath: String {
        var size = UInt32(0)
        _NSGetExecutablePath(nil, &size)
        var buffer = [CChar](repeating: 0, count: Int(size) + 1)
        guard _NSGetExecutablePath(&buffer, &size) == 0 else { return CommandLine.arguments.first ?? "" }
        return String(cString: buffer)
    }

    // MARK: - Komutlar

    /// Komutu çalıştırır ve çıkış kodunu verir.
    /// - Parameters:
    ///   - interrupted: Kullanıcı durdurdu mu (Ctrl-C)? Başarısızlık o zaman "durduruldu" olarak bildirilir.
    ///   - out: Sonuç satırı (standart çıktı).
    ///   - err: İleti satırı (standart hata).
    static func run(
        _ arguments: [String], model: AppModel, interrupted: () -> Bool = { false },
        out: (String) -> Void, err: (String) -> Void
    ) async -> Int32 {
        let settings = model.settings
        guard let command = arguments.first else {
            err(settings.t(.cliUsage))
            return ExitCode.usage
        }
        let rest = Array(arguments.dropFirst())
        let lastLogged = AppLog.shared.entries.last?.id
        // Araç Finder penceresi açmaz ve uygulamanın son arşivler listesini değiştirmez; hiçbir ayar kaydedilmez.
        model.isCommandLineTool = true
        do {
            switch command {
            case "help", "--help", "-h":
                out(settings.t(.cliUsage))
            case "version", "--version":
                out(AppInfo.version)
            case "list":
                let archive = try singleArchive(rest, settings: settings)
                for path in try await model.shortcutEntries(of: archive).map(\.path) { out(terminalSafe(path)) }
            case "extract":
                let archive = try singleArchive(rest, settings: settings)
                let result = try await extract(archive, model: model)
                if result.message != settings.t(.intentResultExtracted) {
                    err(result.message)
                    reportProblems(after: lastLogged, err: err)
                }
                out(result.item.path)
            case "compress":
                let request = try compressRequest(rest, settings: settings)
                let result = try await ShortcutActions.compress(request.sources, format: request.format, name: request.name, model: model)
                // Uyarı (ör. atlanan bağlantılar) pencerede gösterilecekti; araçta standart hataya yazılır.
                if let warning = model.alert {
                    err(terminalSafe(warning.message, keepingLines: true))
                    model.alert = nil
                }
                out(result.archive.path)
            default:
                throw UsageError(message: settings.t(.cliErrorUnknownCommand, terminalSafe(command)))
            }
            return ExitCode.success
        } catch let error as UsageError {
            err(error.message)
            err(settings.t(.cliHelpHint))
            return ExitCode.usage
        } catch let error as InputError {
            err(error.message)
            return ExitCode.noInput
        } catch let failure as ShortcutActions.Failure {
            if interrupted() {
                err(settings.t(.errorCancelled))
                return ExitCode.interrupted
            }
            err(failure.message)
            reportProblems(after: lastLogged, err: err)
            return ExitCode.failure
        } catch {
            err(terminalSafe(error.localizedDescription, keepingLines: true))
            return ExitCode.failure
        }
    }

    /// `extract` ve `list`: tam bir arşiv yolu. Var olmayan dosya girdi hatasıdır.
    private static func singleArchive(_ arguments: [String], settings: AppSettings) throws -> URL {
        let paths = try operands(arguments, options: [:], settings: settings).paths
        guard paths.count == 1 else { throw UsageError(message: settings.t(.cliErrorOneArchive)) }
        return try existingFile(paths[0], settings: settings)
    }

    /// `compress`: seçenekler ve en az bir kaynak.
    private static func compressRequest(_ arguments: [String], settings: AppSettings) throws -> (sources: [URL], format: ArchiveFormat?, name: String?) {
        let parsed = try operands(arguments, options: ["--format": true, "--name": true], settings: settings)
        guard !parsed.paths.isEmpty else { throw UsageError(message: settings.t(.cliErrorNoFiles)) }
        var format: ArchiveFormat?
        if let value = parsed.values["--format"] {
            guard let known = ShortcutActions.formats.first(where: { $0.fileExtension == value.lowercased() }) else {
                throw UsageError(message: settings.t(.cliErrorUnknownFormat, terminalSafe(value)))
            }
            format = known
        }
        return (try parsed.paths.map { try existingFile($0, settings: settings) }, format, parsed.values["--name"])
    }

    /// Seçenekleri ve yolları ayırır. `--` sonrasındaki her şey yoldur (adı "-" ile başlayan dosyalar için).
    /// - Parameter options: Tanınan seçenekler; değer alıyorsa `true`.
    private static func operands(_ arguments: [String], options: [String: Bool], settings: AppSettings) throws -> (paths: [String], values: [String: String]) {
        var paths: [String] = []
        var values: [String: String] = [:]
        var index = 0
        var onlyPaths = false
        while index < arguments.count {
            let argument = arguments[index]
            index += 1
            if onlyPaths || !argument.hasPrefix("-") || argument == "-" {
                paths.append(argument)
            } else if argument == "--" {
                onlyPaths = true
            } else if options[argument] == true {
                guard index < arguments.count else { throw UsageError(message: settings.t(.cliErrorMissingValue, argument)) }
                values[argument] = arguments[index]
                index += 1
            } else {
                throw UsageError(message: settings.t(.cliErrorUnknownOption, terminalSafe(argument)))
            }
        }
        return (paths, values)
    }

    /// Yol, çalışma klasörüne göre çözülür; öğe yoksa girdi hatası.
    private static func existingFile(_ path: String, settings: AppSettings) throws -> URL {
        let url = URL(fileURLWithPath: path).standardizedFileURL
        guard StagedExtraction.itemType(url) != nil else {
            throw InputError(message: settings.t(.cliErrorFileNotFound, terminalSafe(path)))
        }
        return url
    }

    /// Arşivi yanına çıkarır. Parola sorusu pencere isterdi: listede görünmeyen bir şifreleme çıkarma sırasında parola
    /// isterse soru kapatılır ve arşiv şifreli sayılıp reddedilir (araç yanıtsız bir soruyu beklemez).
    private static func extract(_ archive: URL, model: AppModel) async throws -> (item: URL, message: String) {
        let asked = PasswordQuestion()
        let watcher = Task {
            while !Task.isCancelled {
                if model.passwordRequest != nil {
                    asked.wasAsked = true
                    model.cancelPasswordRequest()
                }
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
        defer { watcher.cancel() }
        do {
            return try await ShortcutActions.extract(archive, model: model)
        } catch is ShortcutActions.Failure where asked.wasAsked {
            throw ShortcutActions.Failure(message: model.settings.t(.intentErrorEncrypted))
        }
    }

    private final class PasswordQuestion {
        var wasAsked = false
    }

    // MARK: - Çıktı

    /// İşlem sırasında günlüğe yazılan sorunların ayrıntısı (ör. 7zz'nin iletisi) standart hataya da yazılır.
    private static func reportProblems(after lastLogged: Int?, err: (String) -> Void) {
        let process = ProcessInfo.processInfo.processIdentifier
        for entry in AppLog.shared.entries where entry.level.isProblem && entry.process == process && entry.id > (lastLogged ?? Int.min) {
            if let detail = entry.detail, !detail.isEmpty { err(terminalSafe(detail, keepingLines: true)) }
        }
    }

    /// Terminale yazılacak metin: yanıltıcı görünmez karakterler ve denetim karakterleri (kaçış dizileri, satır sonu)
    /// "⟦U+001B⟧" biçiminde görünür olur. Arşivdeki bir ad terminali yönlendiremez, listede iki satıra bölünemez.
    /// - Parameter keepingLines: Çok satırlı ileti (ör. 7zz'nin hata metni): satır sonları kalır, her satır ayrı temizlenir.
    static func terminalSafe(_ text: String, keepingLines: Bool = false) -> String {
        if keepingLines {
            return text.components(separatedBy: "\n").map { terminalSafe($0) }.joined(separator: "\n")
        }
        var result = ""
        for scalar in OpenSafety.visibleName(text).unicodeScalars {
            if scalar.properties.generalCategory == .control {
                result += String(format: "⟦U+%04X⟧", scalar.value)
            } else {
                result.unicodeScalars.append(scalar)
            }
        }
        return result
    }

    // MARK: - Süreç girişi

    /// Aracın süreç girişi: komutu çalıştırır ve çıkış koduyla süreci bitirir.
    /// - Parameter binary: Bağlantı zincirinin sonundaki gerçek ikili (`realBinary(invokedAt:)`).
    static func main(binary: String) -> Never {
        // Araç paketin dışındaki bir bağlantıyla çağrıldıysa ana paket bulunamaz (ayarlar, dil tabloları, 7zz):
        // paketteki bağlantı üzerinden yeniden başlatılır.
        if Bundle.main.bundleIdentifier == nil {
            let link = ((binary as NSString).deletingLastPathComponent as NSString).appendingPathComponent(name)
            if link != executablePath, FileManager.default.fileExists(atPath: link) {
                execv(link, CommandLine.unsafeArgv)
            }
        }
        let model = AppModel.shared
        let interruption = Interruption()
        // Ctrl-C ve sonlandırma isteği süreci hemen öldürmez: süren işlem iptal edilir, hazırlık klasörü silinir.
        // Sinyal yok sayılmaz, boş bir işleyiciye bağlanır: yok sayma 7zz'ye de geçerdi ve onu durdurulamaz kılardı.
        var sources: [any DispatchSourceSignal] = []
        for number in [SIGINT, SIGTERM] {
            signal(number) { _ in }
            let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
            source.setEventHandler {
                MainActor.assumeIsolated { interruption.begin(model: model) }
            }
            source.resume()
            sources.append(source)
        }
        Task {
            let code = await run(
                Array(CommandLine.arguments.dropFirst()), model: model, interrupted: { interruption.isActive },
                out: { write($0, to: .standardOutput) }, err: { write($0, to: .standardError) }
            )
            exit(code)
        }
        withExtendedLifetime(sources) { dispatchMain() }
    }

    private static func write(_ line: String, to handle: FileHandle) {
        try? handle.write(contentsOf: Data((line + "\n").utf8))
    }

    /// Durdurma isteği: süren ve sıradaki işlemler, komut bitene kadar iptal edilir (adımlar arasına denk gelen bir istek
    /// de kaçmasın).
    private final class Interruption {
        private(set) var isActive = false

        func begin(model: AppModel) {
            guard !isActive else { return }
            isActive = true
            Task {
                while true {
                    model.cancelOperation()
                    try? await Task.sleep(for: .milliseconds(50))
                }
            }
        }
    }
}
