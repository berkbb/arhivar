// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// Bir alt sürecin tamamlanmış çıktısı.
public struct ProcessResult: Sendable, Equatable {
    public let exitCode: Int32
    public let stdout: String
    public let stderr: String

    public init(exitCode: Int32, stdout: String, stderr: String) {
        self.exitCode = exitCode
        self.stdout = stdout
        self.stderr = stderr
    }
}

/// 7zz (ve güncelleme betiği) çalıştırırken oluşabilecek hatalar.
public enum SevenZipError: Error, Equatable, Sendable {
    case engineNotFound
    case timedOut
    case cancelled
    case wrongPassword
    case notArchive
    /// Kum havuzu istendi ama `sandbox-exec` çalıştırılamıyor: 7zz korumasız başlatılmadı.
    case sandboxUnavailable
    case failed(code: Int32, message: String)

    /// 7zz sonucunu sınıflandırır. Başarıda, varsa uyarı metnini döndürür.
    @discardableResult
    public static func check(_ result: ProcessResult) throws -> String? {
        if result.exitCode == 0 { return nil }
        let combined = result.stdout + "\n" + result.stderr
        // "Enter password" istemi parola doğru verilse de çıktıda görünür; tek başına yanlış parola sayılmaz.
        // Parola bilinmiyorsa stdin boştur ve 7zz istemden sonra "Break signaled" ile durur: parola gerekli demektir.
        // İstem olmadan gelen "Break signaled" dışarıdan gönderilen SIGINT/SIGTERM'dir; parola hatası değildir.
        // (Kullanıcının iptali CommandRunner'da ayrıca .cancelled olarak ele alınır.)
        let passwordAborted = combined.range(of: "Break signaled", options: .caseInsensitive) != nil
            && combined.range(of: "Enter password", options: .caseInsensitive) != nil
        if passwordAborted || combined.split(whereSeparator: \.isNewline).contains(where: { reportsWrongPassword($0) }) {
            throw SevenZipError.wrongPassword
        }
        // 7zz çıkış kodları: 1 = uyarı, 2 = ölümcül hata, 7 = komut satırı, 8 = bellek, 255 = kullanıcı durdurdu.
        if result.exitCode == 1 { return diagnostic(from: combined) }
        // 7zz hedef dışını gösteren bağlantıları yazmaz ve 2 ile çıkar; geri kalan her şey çıkarılmıştır.
        // Tek hata buysa işlem uyarıyla tamamlanmış sayılır.
        let errors = combined.split(whereSeparator: \.isNewline).filter { $0.contains("ERROR:") }
        // Arşiv düzeyinde bir hata bloğu ("ERRORS:" başlığı, ör. "Unexpected end of archive"; "Open Errors:") ayrı
        // satırlarda ve "ERROR:" içermeden yazılır: yalnızca bağlantı hatalarına bakıp kesik bir arşivi uyarıya indirgemeyelim.
        let archiveLevelError = combined.range(of: "ERRORS:") != nil || combined.range(of: "Open Errors:") != nil
        // İleti satırın başında aranır, dosya adında değil: "ERROR: CRC Failed : Dangerous link path was ignored.txt"
        // bir CRC hatasıdır ve uyarıya indirgenmez.
        if result.exitCode == 2, !archiveLevelError, !errors.isEmpty,
           errors.allSatisfy({ $0.trimmingCharacters(in: .whitespaces).hasPrefix("ERROR: Dangerous link path was ignored") }) {
            return diagnostic(from: combined)
        }
        // "Cannot open the file as archive", "Cannot open the file as [7z] archive", "Is not archive".
        // Arşiv düzeyinde bir hata bloğu da varsa (ör. yarım inmiş dosya: "Unexpected end of archive") nedeni gösteren
        // genel hata yeğlenir; "arşiv değil" demek yanıltırdı.
        if !archiveLevelError,
           combined.range(of: "open the file as", options: .caseInsensitive) != nil
            || combined.range(of: "is not archive", options: .caseInsensitive) != nil {
            throw SevenZipError.notArchive
        }
        if result.exitCode == 255 { throw SevenZipError.cancelled }
        throw SevenZipError.failed(code: result.exitCode, message: diagnostic(from: combined))
    }

    /// Satır 7zz'nin parola iletilerinden biri mi? İfade yalnızca iletinin yerinde aranır, dosya ya da arşiv adında değil:
    /// "ERROR: CRC Failed : wrong password.txt" bir CRC hatasıdır, parola hatası değil.
    ///   - "ERROR: Wrong password : a.txt" (zip)
    ///   - "ERROR: Data Error in encrypted file. Wrong password? : a.txt" (7z)
    ///   - "ERROR: arşiv.7z : Cannot open encrypted archive. Wrong password?" (adları şifreli 7z; arşiv adı önce gelir)
    static func reportsWrongPassword<S: StringProtocol>(_ line: S) -> Bool {
        var message = line.trimmingCharacters(in: .whitespaces)[...]
        for prefix in ["ERROR:", "WARNING:"] where message.hasPrefix(prefix) {
            message = message.dropFirst(prefix.count).drop(while: { $0 == " " })
        }
        // "Wrong password" ardından yalnızca " :" (dosya adı), "?" ya da satır sonu gelir; "wrong password.7z : …"
        // gibi adı bu sözle başlayan bir arşivin başka hatası sayılmaz.
        let lowered = message.lowercased()
        if lowered.hasPrefix("wrong password") {
            let rest = lowered.dropFirst("wrong password".count)
            if rest.isEmpty || rest.hasPrefix("?") || rest.hasPrefix(" :") { return true }
        }
        if message.hasPrefix("Data Error in encrypted file. Wrong password?") { return true }
        // Adları şifreli arşivde ileti, arşiv adından sonra (" : ") ya da tek başına gelir.
        let encrypted = "Cannot open encrypted archive"
        return message.hasPrefix(encrypted) || message.contains(" : " + encrypted)
    }

    /// Sonuç, parola bilinmediği (ya da yanlış olduğu) için mi başarısız oldu?
    /// `try? check(...)` kullanılmaz: başarıda `check` nil döndürdüğü için `try?` sonucu da nil olur (SE-0230).
    public static func needsPassword(_ result: ProcessResult) -> Bool {
        do {
            try check(result)
            return false
        } catch {
            return error as? SevenZipError == .wrongPassword
        }
    }

    /// Çıktıdaki hata/uyarı satırlarını kısa bir özete indirger.
    static func diagnostic(from output: String) -> String {
        let lines = output
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.contains("\u{8}") }
        let markers = ["ERROR", "WARNING", "Error", "Warning", "Can not", "Cannot"]
        var interesting: [String] = []
        for (index, line) in lines.enumerated() where markers.contains(where: { line.contains($0) }) {
            interesting.append(line)
            // "ERRORS:" / "WARNINGS:" blok başlığının açıklaması bir sonraki satırdadır ("Unexpected end of archive").
            if line.hasSuffix("S:"), index + 1 < lines.count, !interesting.contains(lines[index + 1]) { interesting.append(lines[index + 1]) }
        }
        let chosen = interesting.isEmpty ? Array(lines.suffix(3)) : Array(interesting.prefix(6))
        return chosen.joined(separator: "\n")
    }
}

/// 7zz -bsp1 ilerleme çıktısındaki yüzdeleri okur.
public enum ProgressParser {
    /// Metindeki son ilerleme değerini döndürür (0...100).
    ///
    /// 7zz her güncellemeyi geri silme (\b) karakterleriyle ayrılmış " 26% 3 + dosya" biçiminde yazar.
    /// Yüzde yalnızca bir parçanın başında sayılır; dosya adındaki "50%" gibi metinler yok sayılır.
    public static func lastPercentage(in text: String) -> Int? {
        let segments = text.split(whereSeparator: { $0 == "\u{8}" || $0 == "\r" || $0 == "\n" })
        for segment in segments.reversed() {
            let trimmed = segment.drop(while: { $0 == " " })
            let digits = trimmed.prefix(while: { $0.isASCII && $0.isNumber })
            guard !digits.isEmpty, digits.count <= 3,
                  trimmed.dropFirst(digits.count).first == "%",
                  let value = Int(digits), value <= 100 else { continue }
            return value
        }
        return nil
    }
}

/// Alt süreçleri çalıştırır; ilerleme, zaman aşımı ve iptal desteği sunar.
public struct CommandRunner: Sendable {
    public let executableURL: URL
    /// Doluysa program sandbox-exec altında bu kurallarla çalıştırılır.
    public let sandbox: SandboxProfile?
    /// Kum havuzu başlatıcısı (`/usr/bin/sandbox-exec`); testler çalıştırılamayan bir yol verebilir.
    let sandboxLauncher: URL

    public init(executableURL: URL, sandbox: SandboxProfile? = nil) {
        self.init(executableURL: executableURL, sandbox: sandbox, sandboxLauncher: SandboxProfile.launcher)
    }

    init(executableURL: URL, sandbox: SandboxProfile?, sandboxLauncher: URL) {
        self.executableURL = executableURL
        self.sandbox = sandbox
        self.sandboxLauncher = sandboxLauncher
    }

    /// Süreci çalıştırır. Sıfırdan farklı çıkış kodu hata sayılmaz; sınıflandırma çağırana aittir.
    /// - Parameters:
    ///   - timeout: Saniye; aşılırsa süreç sonlandırılır ve `timedOut` fırlatılır.
    ///   - workingDirectory: Göreli yollar için çalışma klasörü.
    ///   - input: stdin'e yazılacak veri (ör. parola). Yoksa stdin boştur; parola sorulursa 7zz takılmaz, durur.
    ///   - onProgress: 0...1 aralığında ilerleme (stdout'taki yüzdelerden).
    /// Bir alt sürecin stdout'ta biriktirilebilecek en çok baytı. Kötü niyetli bir arşiv, metaverisinde on milyonlarca
    /// küçük girdi bildirip `7zz l -slt` ile gigabaytlarca çıktı ürettirebilir; tüm çıktı bellekte biriktiği için bu,
    /// arşiv yalnızca AÇILIRKEN belleği tüketirdi. Sınır aşılırsa süreç durdurulur ve işlem hatayla biter.
    public static let maxOutputBytes = 512 << 20

    public func run(
        _ arguments: [String],
        timeout: TimeInterval? = nil,
        maxOutputBytes: Int = CommandRunner.maxOutputBytes,
        workingDirectory: URL? = nil,
        input: Data? = nil,
        onProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> ProcessResult {
        let label = Self.logLabel(executable: executableURL, arguments: arguments)
        let clock = ContinuousClock.now
        do {
            let result = try await launch(
                arguments, label: label, timeout: timeout, maxOutputBytes: maxOutputBytes,
                workingDirectory: workingDirectory, input: input, onProgress: onProgress
            )
            AppLog.shared.info(.engine, "\(label) exited with code \(result.exitCode) in \(AppLog.milliseconds(since: clock)) ms")
            return result
        } catch {
            // Başlatılamama nedeniyle birlikte `launch` içinde yazıldı.
            if (error as? SevenZipError) != .engineNotFound {
                let (kind, detail) = AppLog.describe(error)
                let level: AppLog.Level = AppLog.isCancellation(error) ? .info : (error as? SevenZipError) == .timedOut ? .warning : .error
                AppLog.shared.log(level, .engine, "\(label): \(kind) after \(AppLog.milliseconds(since: clock)) ms", detail: detail)
            }
            throw error
        }
    }

    /// Günlükteki ad: programın adı ve (7zz için) alt komut, ör. "7zz x". Yollar, parola ve öğe adları yazılmaz;
    /// yalnızca kısa harf dizisi olan ilk argüman (7zz'nin "l", "x", "a", "rn" gibi komutları) eklenir.
    static func logLabel(executable: URL, arguments: [String]) -> String {
        let name = executable.lastPathComponent
        guard let command = arguments.first, (1...3).contains(command.count), command.allSatisfy({ $0.isASCII && $0.isLetter }) else {
            return name
        }
        return name + " " + command
    }

    private func launch(
        _ arguments: [String], label: String, timeout: TimeInterval?, maxOutputBytes: Int, workingDirectory: URL?,
        input: Data?, onProgress: (@Sendable (Double) -> Void)?
    ) async throws -> ProcessResult {
        // ⌘A ile seçilen binlerce öğe argüman sınırını (ARG_MAX) aşmasın: gerekirse liste dosyasıyla verilir.
        let fitted = try ItemListFile.fitting(arguments)
        defer { fitted.remove() }
        let launch: (URL, [String])
        if var sandbox {
            // Kum havuzu istenip uygulanamıyorsa 7zz korumasız başlatılmaz: kullanıcı ayarı kapatmadıkça yalıtım hep vardır.
            guard FileManager.default.isExecutableFile(atPath: sandboxLauncher.path) else { throw SevenZipError.sandboxUnavailable }
            // Geçici klasör yasaklı bir kişisel klasörün içinde olsa da 7zz liste dosyasını okuyabilsin.
            if let list = fitted.listFile { sandbox.readableFiles.append(SandboxProfile.resolved(list)) }
            launch = (sandboxLauncher, sandbox.launchArguments(executable: executableURL, arguments: fitted.arguments))
        } else {
            launch = (executableURL, fitted.arguments)
        }
        let box = try ProcessBox(executableURL: launch.0, arguments: launch.1, input: input)
        if let workingDirectory { box.process.currentDirectoryURL = workingDirectory }
        let state = RunState(onProgress: onProgress, maxOutputBytes: maxOutputBytes)
        // Çıktı sınırı aşılırsa süreci durdur; drain EOF alır, bekleyen devam hata ile döner.
        state.onLimitExceeded = { box.terminate() }

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<ProcessResult, Error>) in
                let readers = DispatchGroup()
                readers.enter()
                readers.enter()

                box.process.terminationHandler = { finished in
                    let exitCode = finished.terminationStatus
                    // Tüm çıktı okunduktan sonra sonucu teslim et.
                    readers.notify(queue: .global()) {
                        continuation.resume(with: state.finish(exitCode: exitCode))
                    }
                }

                do {
                    try box.process.run()
                } catch {
                    box.process.terminationHandler = nil
                    // Asıl neden (ör. POSIX 7 "Argument list too long", 2 "No such file") uyarıda "motor bulunamadı"
                    // diye görünür; günlükte kodu açık, iletisi (yol içerebilir) gizli yazılır.
                    let cause = error as NSError
                    AppLog.shared.error(.engine, "\(label) could not be started (\(cause.domain) \(cause.code))", detail: cause.localizedDescription)
                    continuation.resume(throwing: SevenZipError.engineNotFound)
                    return
                }

                DispatchQueue.global().async {
                    box.drain(box.stdoutPipe) { state.appendStdout($0) }
                    readers.leave()
                }
                DispatchQueue.global().async {
                    box.drain(box.stderrPipe) { state.appendStderr($0) }
                    readers.leave()
                }

                if state.isCancelled { box.terminate() }
                if let timeout {
                    DispatchQueue.global(qos: .userInteractive).asyncAfter(deadline: .now() + timeout) {
                        if box.isRunning {
                            state.markTimedOut()
                            box.terminate()
                        }
                    }
                }
            }
        } onCancel: {
            state.markCancelled()
            box.terminate()
        }
    }
}

/// Process ve borularını eşzamanlı kapanışlara güvenle taşımak için kutu.
private final class ProcessBox: @unchecked Sendable {
    let process = Process()
    let stdoutPipe = Pipe()
    let stderrPipe = Pipe()

    init(executableURL: URL, arguments: [String], input: Data?) throws {
        process.executableURL = executableURL
        process.arguments = arguments
        if let input {
            // Veri süreç başlamadan boruya yazılıp yazma ucu kapatılır: çocuk süreç veriyi ve ardından EOF okur.
            // Böylece kapanmış boruya yazma (SIGPIPE) olamaz. Veri küçüktür, boru tamponuna sığar.
            let stdinPipe = Pipe()
            try stdinPipe.fileHandleForWriting.write(contentsOf: input)
            try stdinPipe.fileHandleForWriting.close()
            process.standardInput = stdinPipe
        } else {
            // Parola sorulursa 7zz takılmasın; boş girdi alır ve "Break signaled" ile durur.
            process.standardInput = FileHandle.nullDevice
        }
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe
    }

    var isRunning: Bool { process.isRunning }

    /// SIGTERM'i yok sayan (ör. bozuk başlıkta takılan) süreç bu süre sonunda SIGKILL ile durdurulur.
    static let killGracePeriod: TimeInterval = 2

    func terminate() {
        guard process.isRunning else { return }
        process.terminate()
        let pid = process.processIdentifier
        DispatchQueue.global().asyncAfter(deadline: .now() + Self.killGracePeriod) { [self] in
            // Süreç hâlâ çalışıyorsa zorla durdur; böylece sonlanma işleyicisi çalışır ve bekleyen devam (continuation) döner.
            if process.isRunning { kill(pid, SIGKILL) }
        }
    }

    func drain(_ pipe: Pipe, _ consume: (Data) -> Void) {
        let handle = pipe.fileHandleForReading
        while true {
            let data = handle.availableData
            if data.isEmpty { break }
            consume(data)
        }
    }
}

/// Çıktıyı biriktiren ve ilerlemeyi bildiren, kilitle korunan durum.
private final class RunState: @unchecked Sendable {
    private let lock = NSLock()
    private var stdout = Data()
    private var stderr = Data()
    private var progressTail = ""
    private var lastProgress = -1
    private var cancelled = false
    private var timedOut = false
    private var overflowed = false
    private let maxOutputBytes: Int
    /// Çıktı sınırı aşıldığında bir kez çağrılır (süreci durdurmak için). Drain başlamadan ayarlanır.
    var onLimitExceeded: (@Sendable () -> Void)?
    private let onProgress: (@Sendable (Double) -> Void)?

    init(onProgress: (@Sendable (Double) -> Void)?, maxOutputBytes: Int = CommandRunner.maxOutputBytes) {
        self.onProgress = onProgress
        self.maxOutputBytes = maxOutputBytes
    }

    var isCancelled: Bool { lock.withLock { cancelled } }

    func markCancelled() { lock.withLock { cancelled = true } }
    func markTimedOut() { lock.withLock { timedOut = true } }

    func appendStdout(_ data: Data) {
        var report: Int?
        var fireLimit = false
        lock.withLock {
            if overflowed { return }
            if stdout.count + data.count > maxOutputBytes {
                // Sınır aşıldı: bu parçayı ve sonrasını biriktirme, süreci durdur.
                overflowed = true
                fireLimit = true
                return
            }
            stdout.append(data)
            guard onProgress != nil else { return }
            // Yüzdeler parçalar arasında bölünebilir; son birkaç karakter saklanır.
            progressTail = String((progressTail + String(decoding: data, as: UTF8.self)).suffix(64))
            if let value = ProgressParser.lastPercentage(in: progressTail), value != lastProgress {
                lastProgress = value
                report = value
            }
        }
        if fireLimit { onLimitExceeded?() }
        if let report { onProgress?(Double(report) / 100) }
    }

    func appendStderr(_ data: Data) {
        lock.withLock { stderr.append(data) }
    }

    func finish(exitCode: Int32) -> Result<ProcessResult, Error> {
        lock.withLock {
            if cancelled { return .failure(SevenZipError.cancelled) }
            if timedOut { return .failure(SevenZipError.timedOut) }
            if overflowed {
                return .failure(SevenZipError.failed(code: exitCode, message: "Archive output exceeded the size limit and was stopped."))
            }
            return .success(ProcessResult(
                exitCode: exitCode,
                stdout: String(decoding: stdout, as: UTF8.self),
                stderr: String(decoding: stderr, as: UTF8.self)
            ))
        }
    }
}
