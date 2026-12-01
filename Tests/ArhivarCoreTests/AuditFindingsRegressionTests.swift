// SPDX-License-Identifier: GPL-3.0-only
import CryptoKit
import Foundation
import Testing
@testable import ArhivarCore

/// Güvenlik denetiminde bulunan sorunların geri dönmemesi için sınamalar.

private let repository = "berkbb/arhivar-mac-universal"
private let packageRoot = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

/// Ağ yerine sabit yanıtlar döndürür ve istenen adresleri kaydeder; yalnızca bu dosyadaki tek sınama kullanır.
private final class RecordingUpdateURLProtocol: URLProtocol {
    nonisolated(unsafe) static var responses: [URL: (status: Int, body: Data)] = [:]
    nonisolated(unsafe) static var requested: [URL] = []
    static let lock = NSLock()
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let url = request.url!
        let entry = Self.lock.withLock {
            Self.requested.append(url)
            return Self.responses[url] ?? (404, Data())
        }
        let response = HTTPURLResponse(url: url, statusCode: entry.status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: entry.body)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

/// Ed25519 imzası zorunludur: `SHA256SUMS.txt` aynı sürümden gelir ve tek başına bir şey kanıtlamaz. İmza dosyası ya da
/// gömülü anahtar yoksa indirme hiç başlamaz; dosya adı hazırlık ve hedef klasörünün dışını gösteremez.
@Test func updateRequiresSignatureAndSafeFileNameBeforeAnyDownload() async throws {
    let key = Curve25519.Signing.PrivateKey()
    let publicKey = key.publicKey.rawRepresentation.base64EncodedString()
    let payload = Data("arhivar-audit-dmg-payload".utf8)
    let digest = SHA256.hash(data: payload).map { String(format: "%02x", $0) }.joined()
    let legacySignature = Data(try key.signature(for: payload).base64EncodedString().utf8)
    let signature = Data(try key.signature(for: Data("arhivar-update-v1\n9.9.0\n\(digest)\n".utf8)).base64EncodedString().utf8)

    let base = "https://github.com/\(repository)/releases/download/v9.9.0/"
    let dmgURL = URL(string: base + "Arhivar-9.9.0.dmg")!
    let sigURL = URL(string: base + "Arhivar-9.9.0.dmg.relsig")!
    let legacySigURL = URL(string: base + "Arhivar-9.9.0.dmg.sig")!
    let sumURL = URL(string: base + "SHA256SUMS.txt")!
    let escapingURL = URL(string: base + "..%2Fvictim.dmg")!
    let dotsURL = URL(string: base + "%2E%2E")!

    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [RecordingUpdateURLProtocol.self]
    let session = URLSession(configuration: configuration)
    let fileManager = FileManager.default
    let root = fileManager.temporaryDirectory.appendingPathComponent("arhivar-audit-update-\(UUID().uuidString)", isDirectory: true)
    let destination = root.appendingPathComponent("downloads", isDirectory: true)
    try fileManager.createDirectory(at: destination, withIntermediateDirectories: true)
    defer { try? fileManager.removeItem(at: root) }
    // Hedef klasörün yanındaki dosya: "..%2Fvictim.dmg" adresi onu silip yerine indirileni koyardı.
    let victim = root.appendingPathComponent("victim.dmg")
    try Data("victim".utf8).write(to: victim)

    RecordingUpdateURLProtocol.lock.withLock {
        RecordingUpdateURLProtocol.responses = [
            dmgURL: (200, payload), sigURL: (200, signature),
            legacySigURL: (200, legacySignature), sumURL: (200, Data("\(digest)  Arhivar-9.9.0.dmg\n".utf8)),
            escapingURL: (200, payload), dotsURL: (200, payload),
        ]
        RecordingUpdateURLProtocol.requested = []
    }
    func requested() -> [URL] { RecordingUpdateURLProtocol.lock.withLock { RecordingUpdateURLProtocol.requested } }
    func rejected(_ release: AppRelease, key: String? = publicKey) async -> AppUpdateChecker.VerifiedDownloadError? {
        do {
            _ = try await AppUpdateChecker.downloadAndVerify(
                release: release, destinationDirectory: destination, publicKeyOverride: key, session: session
            )
            Issue.record("the download was accepted")
            return nil
        } catch {
            return error as? AppUpdateChecker.VerifiedDownloadError
        }
    }

    // Yalnızca SHA256SUMS: özet tutsa da reddedilir ve hiçbir şey indirilmez.
    let checksumOnly = AppRelease(version: "9.9.0", pageURL: dmgURL, downloadURL: dmgURL, checksumsURL: sumURL)
    #expect(!checksumOnly.canDownloadAndVerify)
    #expect(await rejected(checksumOnly) == .missingSignature)
    // Yalnızca eski tür imza (`.dmg.sig`, sürüm numarasını kapsamaz) taşıyan sürüm de aynı biçimde reddedilir.
    let legacyOnly = try AppUpdateChecker.parse(JSONSerialization.data(withJSONObject: [
        "tag_name": "v9.9.0", "html_url": "https://github.com/\(repository)/releases/tag/v9.9.0", "draft": false, "prerelease": false,
        "assets": [dmgURL, legacySigURL, sumURL].map { ["name": $0.lastPathComponent, "browser_download_url": $0.absoluteString] },
    ] as [String: Any]), repository: repository)
    #expect(legacyOnly.downloadURL == dmgURL && legacyOnly.checksumsURL == sumURL)
    #expect(!legacyOnly.canDownloadAndVerify)
    #expect(await rejected(legacyOnly) == .missingSignature)
    // Gömülü anahtar yoksa da indirme başlamaz.
    let signed = AppRelease(version: "9.9.0", pageURL: dmgURL, downloadURL: dmgURL, signatureURL: sigURL, checksumsURL: sumURL)
    #expect(await rejected(signed, key: "") == .missingPublicKey)
    // Klasörün dışını gösteren dosya adları: geçerli imzayla bile reddedilir.
    for url in [escapingURL, dotsURL] {
        #expect(await rejected(AppRelease(version: "9.9.0", pageURL: dmgURL, downloadURL: url, signatureURL: sigURL)) == .unsafeFileName)
    }
    #expect(requested().isEmpty)
    #expect(try Data(contentsOf: victim) == Data("victim".utf8))
    #expect(((try? fileManager.contentsOfDirectory(atPath: destination.path)) ?? []).isEmpty)

    // Geçerli imza yeter; özet tablosu yoksa başarı metni yalnızca imzayı anar.
    let signatureOnly = try await AppUpdateChecker.downloadAndVerify(
        release: AppRelease(version: "9.9.0", pageURL: dmgURL, downloadURL: dmgURL, signatureURL: sigURL),
        destinationDirectory: destination, publicKeyOverride: publicKey, session: session
    )
    #expect(signatureOnly.signatureVerified && !signatureOnly.checksumVerified)
    #expect(signatureOnly.successMessageKey == .appUpdateVerifiedSignatureOnly)
    let both = try await AppUpdateChecker.downloadAndVerify(
        release: signed, destinationDirectory: destination, publicKeyOverride: publicKey, session: session
    )
    #expect(both.signatureVerified && both.checksumVerified)
    #expect(both.successMessageKey == .appUpdateVerifiedSuccess)
}

/// Sürüm yanıtındaki indirme adresi varlık adıyla bitmiyorsa (yüzde kodlu "..", "/") uygulama içi indirme önerilmez.
@Test func releaseParsingIgnoresDownloadsWithUnsafeFileNames() throws {
    func release(download: String) throws -> AppRelease {
        let object: [String: Any] = [
            "tag_name": "v9.9.0", "html_url": "https://github.com/\(repository)/releases/tag/v9.9.0", "draft": false, "prerelease": false,
            "assets": [
                ["name": "Arhivar-9.9.0.dmg", "browser_download_url": download],
                ["name": "Arhivar-9.9.0.dmg.relsig", "browser_download_url": "https://github.com/\(repository)/releases/download/v9.9.0/Arhivar-9.9.0.dmg.relsig"],
            ],
        ]
        return try AppUpdateChecker.parse(JSONSerialization.data(withJSONObject: object), repository: repository)
    }
    let base = "https://github.com/\(repository)/releases/download/v9.9.0/"
    for name in ["..%2F..%2FArhivar-9.9.0.dmg", "%2E%2E", "a%2FArhivar-9.9.0.dmg", ".Arhivar-9.9.0.dmg", "Other-9.9.0.dmg"] {
        let parsed = try release(download: base + name)
        #expect(parsed.downloadURL == nil, "\(name)")
        #expect(!parsed.canDownloadAndVerify, "\(name)")
    }
    let good = try release(download: base + "Arhivar-9.9.0.dmg")
    #expect(good.downloadURL?.lastPathComponent == "Arhivar-9.9.0.dmg")
    #expect(good.canDownloadAndVerify)
}

/// Motor yalnızca kullanıcının seçtiği yoldan ya da uygulama paketinden gelir. `~/Library/Application Support/Arhivar/engine`,
/// Homebrew ve /usr/local aday değildir: oraya bırakılan bir 7zz açılışta sürüm denetimi için çalıştırılırdı.
@Test func engineIsNeverTakenFromApplicationSupportOrHomebrew() throws {
    let fileManager = FileManager.default
    let root = fileManager.temporaryDirectory.appendingPathComponent("arhivar-audit-engine-\(UUID().uuidString)", isDirectory: true)
    defer { try? fileManager.removeItem(at: root) }
    let app = root.appendingPathComponent("Arhivar.app")
    let bundled = app.appendingPathComponent("Contents/MacOS/7zz")
    try fileManager.createDirectory(at: bundled.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data("#!/bin/sh\n".utf8).write(to: bundled)
    try fileManager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: bundled.path)
    let bundle = try #require(Bundle(url: app))

    let outside = [EngineLocator.managedEngineDirectory.path + "/", "/opt/homebrew/", "/usr/local/"]
    for candidates in [EngineLocator.candidates(customPath: nil), EngineLocator.candidates(customPath: nil, bundle: bundle)] {
        for candidate in candidates {
            #expect(!outside.contains { candidate.path.hasPrefix($0) }, "\(candidate.path)")
        }
    }
    let located = try #require(EngineLocator.locate(customPath: nil, bundle: bundle))
    #expect(located.resolvingSymlinksInPath().path == bundled.resolvingSymlinksInPath().path)
    // Kullanıcının açıkça seçtiği yol her zaman ilk adaydır.
    #expect(EngineLocator.candidates(customPath: "/opt/homebrew/bin/7zz", bundle: bundle).first?.path == "/opt/homebrew/bin/7zz")
}

/// Paket yazılamadığında betik 7zz'yi yedek klasöre kurar; o kopya kendiliğinden kullanılmadığı için arayüz bunu ayırt eder.
@Test func updaterResultKnowsWhenTheEngineWasInstalledOutsideTheApp() throws {
    let managed = FileManager.default.temporaryDirectory.appendingPathComponent("arhivar-audit-managed-\(UUID().uuidString)", isDirectory: true)
    let fallback = try #require(EngineUpdateResult.parse("LATEST=26.07\nINSTALLED=\(managed.path)/7zz\nSTATUS=installed\n"))
    #expect(fallback.isInstalledOutsideApp(managedDirectory: managed))
    let inApp = try #require(EngineUpdateResult.parse("LATEST=26.07\nINSTALLED=/Applications/Arhivar.app/Contents/MacOS/7zz\nSTATUS=installed\n"))
    #expect(!inApp.isInstalledOutsideApp(managedDirectory: managed))
    let upToDate = try #require(EngineUpdateResult.parse("LATEST=26.07\nINSTALLED=\(managed.path)/7zz\nSTATUS=up-to-date\n"))
    #expect(!upToDate.isInstalledOutsideApp(managedDirectory: managed))
}

/// 7zz'nin 2 çıkış kodu yalnızca reddedilen bağlantılar içinse uyarıya iner. İleti dosya adında geçiyorsa (bozuk bir
/// "Dangerous link path was ignored.txt" girdisi) hata, hata olarak kalır.
@Test func failureOnAnEntryNamedLikeTheLinkMessageIsNotDowngradedToAWarning() throws {
    let summary = "\nSub items Errors: 1\n\nArchives with Errors: 1\n"
    for line in [
        "ERROR: CRC Failed : Dangerous link path was ignored.txt",
        "ERROR: Data Error : a/Dangerous link path was ignored : b",
    ] {
        #expect(throws: SevenZipError.self, "\(line)") {
            try SevenZipError.check(ProcessResult(exitCode: 2, stdout: summary, stderr: line + "\n"))
        }
    }
    // Gerçek bağlantı iletisi (tek başına ya da birden çok) uyarı olmayı sürdürür.
    let links = "ERROR: Dangerous link path was ignored : esc : ../../../outside\nERROR: Dangerous link path was ignored : b : /etc/hosts\n"
    let warning = try SevenZipError.check(ProcessResult(exitCode: 2, stdout: summary, stderr: links))
    #expect(warning?.contains("Dangerous link path was ignored") == true)
    // Bağlantı iletisinin yanında gerçek bir hata varsa işlem başarısızdır.
    #expect(throws: SevenZipError.self) {
        try SevenZipError.check(ProcessResult(exitCode: 2, stdout: summary, stderr: links + "ERROR: CRC Failed : Dangerous link path was ignored.txt\n"))
    }
}

/// Derleme ve paketleme betikleri: sertleştirilmiş çalışma zamanı her imzada açık, `.sig` üretilemezse paketleme durur,
/// motor güncelleyicisi yedek klasördeki kopyayı sürüm okumak için çalıştırmaz ve paketi yeniden imzalarken korumayı düşürmez.
@Test func buildAndPackagingScriptsKeepTheReleaseChainStrict() throws {
    func script(_ name: String) throws -> String {
        try String(contentsOf: packageRoot.appendingPathComponent("Scripts/\(name)"), encoding: .utf8)
    }
    let build = try script("build_app.sh")
    #expect(build.contains(#"SIGN_ARGS=(--force --sign "$SIGN_IDENTITY" --options runtime)"#))
    #expect(!build.contains(#"SIGN_ARGS+=(--options runtime"#))

    let package = try script("package.sh")
    #expect(!package.contains("UYARI:"))
    #expect(package.contains(".sig üretilemedi.\" >&2\n  exit 1"))
    #expect(package.contains(#"[ -n "$APP_PUBLIC_KEY" ] || {"#))
    #expect(!package.contains(#"if [ -f "$DMG_PATH.sig" ]"#))
    // Eski tür imza (.sig, kurulu sürümler için) aynen kalır; sürüme bağlı imza (.relsig) ayrıca üretilir ve doğrulanır.
    #expect(package.contains(#""${SIGNING_TOOL[@]}" sign "$DMG_PATH" > "$DMG_PATH.sig""#))
    #expect(package.contains(#""${SIGNING_TOOL[@]}" verify "$DMG_PATH" "$(cat "$DMG_PATH.sig")" "$APP_PUBLIC_KEY""#))
    #expect(package.contains(#""${SIGNING_TOOL[@]}" sign-release "$VERSION" "$DMG_PATH" > "$DMG_PATH.relsig""#))
    #expect(package.contains(#""${SIGNING_TOOL[@]}" verify-release "$VERSION" "$DMG_PATH" "$(cat "$DMG_PATH.relsig")" "$APP_PUBLIC_KEY""#))
    #expect(package.contains(".relsig) üretilemedi.\" >&2; exit 1; }"))
    #expect(package.contains(".relsig) doğrulanamadı.\" >&2; exit 1; }"))

    // Yayım betiği iki imzayı da ister ve yükler; uzun sürüm notu etiketten önce CHANGELOG.md bağlantısına indirgenir.
    let release = try script("release.sh")
    #expect(release.contains(#"ASSETS=("dist/$NAME.dmg" "dist/$NAME.dmg.sig" "dist/$NAME.dmg.relsig" "dist/SHA256SUMS.txt")"#))
    #expect(release.contains(#"for asset in "${ASSETS[@]}"; do [ -f "$asset" ] || fail "$asset oluşmadı"; done"#))
    #expect(release.contains(#"if [ "$(wc -c < "$NOTES")" -gt 120000 ]; then"#))
    #expect(release.contains("[CHANGELOG.md](https://github.com/%s/blob/%s/CHANGELOG.md)"))
    let shortened = try #require(release.range(of: "-gt 120000"))
    let footer = try #require(release.range(of: "**Installation:**"))
    let tagging = try #require(release.range(of: #"run git tag -a "$TAG""#))
    #expect(shortened.lowerBound < footer.lowerBound && footer.lowerBound < tagging.lowerBound)

    // İmzalama aracı uygulamayla aynı iletiyi imzalar.
    let signing = try script("update_signing.swift")
    #expect(signing.contains(#"Data("\#(UpdateSignature.messagePrefix)\n\(version)\n\(digest)\n".utf8)"#))
    #expect(signing.contains(#"case ("sign-release", let args) where args.count == 2:"#))
    #expect(signing.contains(#"case ("verify-release", let args) where args.count == 4:"#))
    #expect(signing.contains(#"case ("sign", let args) where args.count == 1:"#))

    let updater = try script("update-7zip.sh")
    #expect(!updater.contains(#"if [ ! -x "$BINARY" ] && [ -n "${TARGET_ORIGINALS[$i]}" ]"#))
    #expect(updater.contains(#"codesign --force --options runtime --sign - "$app""#))
    #expect(!updater.contains(#"codesign --force --sign - "$app""#))
}
