// SPDX-License-Identifier: GPL-3.0-only
import CryptoKit
import Foundation
import Testing
@testable import ArhivarCore

private let repository = "berkbb/arhivar-mac-universal"

private func releaseJSON(
    tag: String, draft: Bool = false, prerelease: Bool = false, assets: [String], page: String? = nil, download: String? = nil
) -> Data {
    let assetObjects = assets.map {
        ["name": $0, "browser_download_url": download ?? "https://github.com/\(repository)/releases/download/\(tag)/\($0)"]
    }
    let object: [String: Any] = [
        "tag_name": tag, "html_url": page ?? "https://github.com/\(repository)/releases/tag/\(tag)",
        "draft": draft, "prerelease": prerelease, "assets": assetObjects,
    ]
    return try! JSONSerialization.data(withJSONObject: object)
}

@Test func parsesLatestRelease() throws {
    let release = try AppUpdateChecker.parse(releaseJSON(tag: "v1.2.0", assets: ["Arhivar-1.2.0.zip", "Arhivar-1.2.0.dmg", "Arhivar-1.2.0.sha256"]), repository: repository)
    #expect(release.version == "1.2.0")
    #expect(release.pageURL.absoluteString.hasSuffix("/releases/tag/v1.2.0"))
    // .dmg tercih edilir.
    #expect(release.downloadURL?.lastPathComponent == "Arhivar-1.2.0.dmg")

    let zipOnly = try AppUpdateChecker.parse(releaseJSON(tag: "1.3.0", assets: ["Arhivar-1.3.0.zip"]), repository: repository)
    #expect(zipOnly.downloadURL?.lastPathComponent == "Arhivar-1.3.0.zip")
    #expect(try AppUpdateChecker.parse(releaseJSON(tag: "v2.0.0", assets: []), repository: repository).downloadURL == nil)
}

@Test func ignoresDraftsPrereleasesAndGarbage() {
    #expect(throws: AppUpdateChecker.CheckError.invalidData) {
        try AppUpdateChecker.parse(releaseJSON(tag: "v9.0.0", draft: true, assets: []), repository: repository)
    }
    #expect(throws: AppUpdateChecker.CheckError.invalidData) {
        try AppUpdateChecker.parse(releaseJSON(tag: "v9.0.0-beta", prerelease: true, assets: []), repository: repository)
    }
    #expect(throws: AppUpdateChecker.CheckError.invalidData) {
        try AppUpdateChecker.parse(Data("{\"message\":\"Not Found\"}".utf8), repository: repository)
    }
}

/// "İndir" bağlantısı NSWorkspace ile açılır: yanıttaki sayfa ve indirme adresi yalnızca bu deponun GitHub sürümlerini
/// gösterebilir. Başka site, http, file:// ya da özel URL şeması, başka depo, kullanıcı adı hilesi ve ".." kabul edilmez.
@Test func rejectsReleaseAddressesOutsideTheRepository() throws {
    let badPages = [
        "https://evil.example/berkbb/arhivar-mac-universal/releases/tag/v9.0.0",
        "http://github.com/berkbb/arhivar-mac-universal/releases/tag/v9.0.0",
        "file:///Applications/Calculator.app",
        "x-apple.systempreferences:com.apple.preference.security",
        "https://github.com.evil.example/berkbb/arhivar-mac-universal/releases/tag/v9.0.0",
        "https://github.com@evil.example/berkbb/arhivar-mac-universal/releases/tag/v9.0.0",
        "https://github.com:8443/berkbb/arhivar-mac-universal/releases/tag/v9.0.0",
        "https://github.com/attacker/arhivar-mac-universal/releases/tag/v9.0.0",
        "https://github.com/berkbb/arhivar-mac-universal/releases/../../../attacker/repo/releases/tag/v9.0.0",
    ]
    for page in badPages {
        #expect(throws: AppUpdateChecker.CheckError.invalidData, "\(page)") {
            try AppUpdateChecker.parse(releaseJSON(tag: "v9.0.0", assets: ["Arhivar-9.0.0.dmg"], page: page), repository: repository)
        }
    }
    let badDownloads = [
        "https://evil.example/Arhivar-9.0.0.dmg",
        "file:///Applications/Calculator.app",
        "https://github.com/attacker/repo/releases/download/v9.0.0/Arhivar-9.0.0.dmg",
        "https://github.com/berkbb/arhivar-mac-universal/releases/tag/v9.0.0",
        "https://github.com/berkbb/arhivar-mac-universal/releases/download/../../../../attacker/x.dmg",
    ]
    for download in badDownloads {
        let release = try AppUpdateChecker.parse(releaseJSON(tag: "v9.0.0", assets: ["Arhivar-9.0.0.dmg"], download: download), repository: repository)
        #expect(release.downloadURL == nil, "\(download)")
        #expect(release.pageURL.absoluteString == "https://github.com/berkbb/arhivar-mac-universal/releases/tag/v9.0.0")
    }
    // GitHub depo adlarında büyük/küçük harf ayırmaz.
    let mixedCase = try AppUpdateChecker.parse(releaseJSON(
        tag: "v9.0.0", assets: ["Arhivar-9.0.0.dmg"],
        page: "https://github.com/BerkBB/Arhivar-Mac-Universal/releases/tag/v9.0.0",
        download: "https://GitHub.com/BerkBB/Arhivar-Mac-Universal/releases/download/v9.0.0/Arhivar-9.0.0.dmg"
    ), repository: repository)
    #expect(mixedCase.downloadURL?.lastPathComponent == "Arhivar-9.0.0.dmg")
}

@Test func comparesAppVersions() {
    #expect(AppUpdateChecker.isNewer("1.0.1", than: "1.0.0"))
    #expect(AppUpdateChecker.isNewer("v1.0.10", than: "1.0.9"))
    #expect(AppUpdateChecker.isNewer("2.0", than: "1.9.9"))
    #expect(!AppUpdateChecker.isNewer("1.1", than: "1.1.0"))
    #expect(!AppUpdateChecker.isNewer("1.0.0", than: "1.0.1"))
    #expect(AppUpdateChecker.normalizedVersion("v1.2.3") == "1.2.3")
    #expect(AppUpdateChecker.latestReleaseURL(repository: "berkbb/arhivar-mac-universal")?.absoluteString
        == "https://api.github.com/repos/berkbb/arhivar-mac-universal/releases/latest")
}

@Test func updateChecksumsParsingAndCalculation() throws {
    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("arhivar-test-\(UUID().uuidString).txt")
    defer { try? FileManager.default.removeItem(at: tmp) }
    try "hello arhivar".data(using: .utf8)!.write(to: tmp)

    let hex = try UpdateChecksums.sha256(of: tmp)
    #expect(!hex.isEmpty)
    #expect(hex.count == 64)

    let checksumsText = """
    \(hex)  Arhivar-1.2.0.dmg
    e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855 *Arhivar-1.2.0.zip
    """
    let map = UpdateChecksums.parse(checksumsText)
    #expect(map["Arhivar-1.2.0.dmg"] == hex)
    #expect(map["Arhivar-1.2.0.zip"] == "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
}

@Test func updateSignatureVerification() throws {
    let key = Curve25519.Signing.PrivateKey()
    let pubKey = key.publicKey.rawRepresentation.base64EncodedString()

    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("arhivar-test-dmg-\(UUID().uuidString).bin")
    defer { try? FileManager.default.removeItem(at: tmp) }
    let data = Data(repeating: 0x42, count: 1024)
    try data.write(to: tmp)

    let sig = try key.signature(for: data).base64EncodedString()
    #expect(try UpdateSignature.isValid(fileURL: tmp, signatureBase64: sig, publicKeyBase64: pubKey))

    // Corrupted signature or payload
    let badSig = sig.reversed().map(String.init).joined()
    #expect(try !UpdateSignature.isValid(fileURL: tmp, signatureBase64: badSig, publicKeyBase64: pubKey))

    let otherKey = Curve25519.Signing.PrivateKey()
    let otherPub = otherKey.publicKey.rawRepresentation.base64EncodedString()
    #expect(try !UpdateSignature.isValid(fileURL: tmp, signatureBase64: sig, publicKeyBase64: otherPub))

    // Sürüme bağlı imza: ileti önek, sürüm ve küçük harfli özetten oluşur; başka sürüm ya da başka özet için geçmez.
    let digest = try UpdateChecksums.sha256(of: tmp)
    #expect(UpdateSignature.message(version: "1.2.3", sha256: digest.uppercased()) == Data("arhivar-update-v1\n1.2.3\n\(digest)\n".utf8))
    let releaseSig = try key.signature(for: UpdateSignature.message(version: "1.2.3", sha256: digest)).base64EncodedString()
    #expect(UpdateSignature.isValid(version: "1.2.3", sha256: digest, signatureBase64: releaseSig + "\n", publicKeyBase64: pubKey))
    #expect(!UpdateSignature.isValid(version: "9.9.9", sha256: digest, signatureBase64: releaseSig, publicKeyBase64: pubKey))
    #expect(!UpdateSignature.isValid(version: "1.2.3", sha256: String(repeating: "0", count: 64), signatureBase64: releaseSig, publicKeyBase64: pubKey))
    #expect(!UpdateSignature.isValid(version: "1.2.3", sha256: digest, signatureBase64: releaseSig, publicKeyBase64: otherPub))
    // Eski tür imza sürüm imzası yerine geçmez.
    #expect(!UpdateSignature.isValid(version: "1.2.3", sha256: digest, signatureBase64: sig, publicKeyBase64: pubKey))

    for version in ["1.7.3", "10.0", "1.2.3-beta1", "2.0.0+build5"] { #expect(AppUpdateChecker.isVersionText(version), "\(version)") }
    for version in ["", "v1.2.3", "1.2.3\n9.9.9", "1.2 3", "1/2", "١.٢", String(repeating: "1", count: 41)] {
        #expect(!AppUpdateChecker.isVersionText(version), "\(version)")
    }
}

@Test func embeddedUpdatePublicKeyIsValid() throws {
    let infoPlistURL = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Support/Info.plist")
    let data = try Data(contentsOf: infoPlistURL)
    let plist = try PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any]
    let base64Key = plist?["ArhivarUpdatePublicEDKey"] as? String
    let unwrappedKey = try #require(base64Key)
    let keyData = try #require(Data(base64Encoded: unwrappedKey))
    #expect(keyData.count == 32)
    _ = try Curve25519.Signing.PublicKey(rawRepresentation: keyData)
}



@Test func parseFindsTheSignatureAndChecksumAssets() throws {
    let release = try AppUpdateChecker.parse(
        releaseJSON(tag: "v9.9.0", assets: ["Arhivar-9.9.0.dmg", "Arhivar-9.9.0.dmg.sig", "Arhivar-9.9.0.dmg.relsig", "SHA256SUMS.txt"]),
        repository: repository
    )
    #expect(release.downloadURL?.lastPathComponent == "Arhivar-9.9.0.dmg")
    // Sürüme bağlı imza (`.dmg.relsig`) okunur; eski `.dmg.sig` yalnızca önceki sürümler içindir.
    #expect(release.signatureURL?.lastPathComponent == "Arhivar-9.9.0.dmg.relsig")
    #expect(release.checksumsURL?.lastPathComponent == "SHA256SUMS.txt")
    #expect(release.canDownloadAndVerify)

    // Yalnızca eski tür imza taşıyan sürüm uygulama içinde indirilmez.
    let legacy = try AppUpdateChecker.parse(
        releaseJSON(tag: "v9.9.0", assets: ["Arhivar-9.9.0.dmg", "Arhivar-9.9.0.dmg.sig", "SHA256SUMS.txt"]),
        repository: repository
    )
    #expect(legacy.signatureURL == nil)
    #expect(!legacy.canDownloadAndVerify)

    let bare = try AppUpdateChecker.parse(releaseJSON(tag: "v9.9.0", assets: ["Arhivar-9.9.0.dmg"]), repository: repository)
    #expect(bare.signatureURL == nil && bare.checksumsURL == nil)
    #expect(!bare.canDownloadAndVerify)
}

/// Ağ yerine sabit yanıtlar döndürür; yalnızca `updateDownloadIsVerifiedBeforeItReachesTheDestination` kullanır.
private final class MockUpdateURLProtocol: URLProtocol {
    nonisolated(unsafe) static var responses: [URL: (status: Int, body: Data)] = [:]
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let url = request.url!
        let entry = Self.responses[url] ?? (404, Data())
        let response = HTTPURLResponse(url: url, statusCode: entry.status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: entry.body)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@Test func updateDownloadIsVerifiedBeforeItReachesTheDestination() async throws {
    let key = Curve25519.Signing.PrivateKey()
    let publicKey = key.publicKey.rawRepresentation.base64EncodedString()
    let payload = Data("arhivar-verified-dmg-payload".utf8)
    let digest = SHA256.hash(data: payload).map { String(format: "%02x", $0) }.joined()
    // İmza sürüm numarasını ve dosyanın özetini kapsar; ileti burada elle kurulur ki biçim değişirse sınama fark etsin.
    func releaseSignature(version: String) throws -> Data {
        Data(try key.signature(for: Data("arhivar-update-v1\n\(version)\n\(digest)\n".utf8)).base64EncodedString().utf8)
    }
    let signature = try releaseSignature(version: "9.9.0")
    let checksums = Data("\(digest)  Arhivar-9.9.0.dmg\n".utf8)

    let base = "https://github.com/\(repository)/releases/download/v9.9.0/"
    let dmgURL = URL(string: base + "Arhivar-9.9.0.dmg")!
    let sigURL = URL(string: base + "Arhivar-9.9.0.dmg.relsig")!
    let sumURL = URL(string: base + "SHA256SUMS.txt")!
    let full = AppRelease(version: "9.9.0", pageURL: dmgURL, downloadURL: dmgURL, signatureURL: sigURL, checksumsURL: sumURL)

    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [MockUpdateURLProtocol.self]
    let session = URLSession(configuration: configuration)
    let destination = FileManager.default.temporaryDirectory.appendingPathComponent("arhivar-update-test-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: destination) }
    let finalPath = destination.appendingPathComponent("Arhivar-9.9.0.dmg").path

    func verify(_ release: AppRelease, key: String? = publicKey) async throws -> VerifiedUpdateResult {
        try await AppUpdateChecker.downloadAndVerify(
            release: release, destinationDirectory: destination, publicKeyOverride: key, session: session
        )
    }
    func expectRejected(_ expected: AppUpdateChecker.VerifiedDownloadError?, _ release: AppRelease, key: String? = publicKey) async {
        try? FileManager.default.removeItem(at: destination)
        do {
            _ = try await verify(release, key: key)
            Issue.record("the download was accepted")
        } catch let error as AppUpdateChecker.VerifiedDownloadError {
            if let expected { #expect(error == expected) }
        } catch {
            Issue.record("unexpected error: \(error)")
        }
        // Doğrulanmayan dosya hedef klasöre hiç ulaşmamalı.
        #expect(!FileManager.default.fileExists(atPath: finalPath))
    }

    // Geçerli SHA-256 + Ed25519
    MockUpdateURLProtocol.responses = [dmgURL: (200, payload), sigURL: (200, signature), sumURL: (200, checksums)]
    let verified = try await verify(full)
    #expect(verified.signatureVerified && verified.checksumVerified)
    #expect(verified.sha256 == digest)
    #expect(try Data(contentsOf: verified.fileURL) == payload)

    // Değiştirilmiş arşiv: özet tutmaz.
    MockUpdateURLProtocol.responses[dmgURL] = (200, Data("tampered".utf8))
    await expectRejected(nil, full)
    // Özet dosyası da saldırganın elindeyse imza yine reddeder.
    let tamperedDigest = SHA256.hash(data: Data("tampered".utf8)).map { String(format: "%02x", $0) }.joined()
    MockUpdateURLProtocol.responses[sumURL] = (200, Data("\(tamperedDigest)  Arhivar-9.9.0.dmg\n".utf8))
    await expectRejected(.signatureInvalid, full)

    // Başka bir anahtarla atılmış imza ve gömülü anahtarın eksikliği.
    MockUpdateURLProtocol.responses = [dmgURL: (200, payload), sigURL: (200, signature), sumURL: (200, checksums)]
    await expectRejected(.signatureInvalid, full, key: Curve25519.Signing.PrivateKey().publicKey.rawRepresentation.base64EncodedString())
    await expectRejected(.missingPublicKey, full, key: "")

    // Başka bir sürüm için atılmış imza: eski, geçerli imzalı bir DMG yeni sürüm diye sunulamaz.
    MockUpdateURLProtocol.responses[sigURL] = (200, try releaseSignature(version: "1.0.0"))
    await expectRejected(.signatureInvalid, full)
    MockUpdateURLProtocol.responses[sigURL] = (200, signature)
    await expectRejected(.signatureInvalid, AppRelease(version: "9.9.9", pageURL: dmgURL, downloadURL: dmgURL, signatureURL: sigURL, checksumsURL: sumURL))
    // Eski tür imza (yalnızca DMG baytları) `.relsig` yerine konsa da yetmez.
    MockUpdateURLProtocol.responses[sigURL] = (200, Data(try key.signature(for: payload).base64EncodedString().utf8))
    await expectRejected(.signatureInvalid, full)
    // Sürüm numarası düz sürüm metni değilse indirme başlamaz.
    await expectRejected(.unsafeFileName, AppRelease(version: "9.9.0\n1.0.0", pageURL: dmgURL, downloadURL: dmgURL, signatureURL: sigURL, checksumsURL: sumURL))
    MockUpdateURLProtocol.responses[sigURL] = (200, signature)

    // Özet tablosunda dosya yoksa, HTTP hatasında ve doğrulama dosyası hiç yoksa indirme reddedilir.
    MockUpdateURLProtocol.responses[sumURL] = (200, Data("\(digest)  Other.dmg\n".utf8))
    await expectRejected(.checksumMismatch(expected: "missing", actual: digest), full)
    MockUpdateURLProtocol.responses[sumURL] = (200, checksums)
    MockUpdateURLProtocol.responses[sigURL] = (500, Data())
    await expectRejected(.downloadFailed(500), full)
    MockUpdateURLProtocol.responses[dmgURL] = (404, Data())
    await expectRejected(.downloadFailed(404), full)
    await expectRejected(.missingVerificationMetadata, AppRelease(version: "9.9.0", pageURL: dmgURL, downloadURL: dmgURL))
    await expectRejected(.noDownloadURL, AppRelease(version: "9.9.0", pageURL: dmgURL, downloadURL: nil, signatureURL: sigURL))
}
