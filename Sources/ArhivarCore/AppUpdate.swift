// SPDX-License-Identifier: GPL-3.0-only
import CryptoKit
import Foundation

/// GitHub Releases'teki bir Arhivar sürümü.
public struct AppRelease: Sendable, Equatable {
    public let version: String
    public let pageURL: URL
    /// .dmg varsa onun, yoksa .zip'in doğrudan indirme adresi.
    public let downloadURL: URL?
    /// Sürüme bağlı Ed25519 imzası (`.dmg.relsig`) ve `SHA256SUMS.txt`; uygulama içi indirme bunlarla doğrulanır.
    /// Yalnızca DMG baytlarını kapsayan eski `.dmg.sig` 1.7.2 ve öncesi içindir; bu sürümden sonra yeterli sayılmaz.
    public let signatureURL: URL?
    public let checksumsURL: URL?

    public init(version: String, pageURL: URL, downloadURL: URL?, signatureURL: URL? = nil, checksumsURL: URL? = nil) {
        self.version = version
        self.pageURL = pageURL
        self.downloadURL = downloadURL
        self.signatureURL = signatureURL
        self.checksumsURL = checksumsURL
    }

    /// Sürüm uygulama içinde indirilip doğrulanabilir mi? (indirme adresi ve Ed25519 imza dosyası; `SHA256SUMS.txt`
    /// tek başına yetmez, çünkü onu sürümü yayımlayan herkes üretebilir)
    public var canDownloadAndVerify: Bool {
        downloadURL != nil && signatureURL != nil
    }
}

/// Uygulamanın kendi indirdiği ve doğruladığı sürüm dosyası.
public struct VerifiedUpdateResult: Sendable, Equatable {
    public let fileURL: URL
    public let sha256: String
    public let signatureVerified: Bool
    public let checksumVerified: Bool

    public init(fileURL: URL, sha256: String, signatureVerified: Bool, checksumVerified: Bool) {
        self.fileURL = fileURL
        self.sha256 = sha256
        self.signatureVerified = signatureVerified
        self.checksumVerified = checksumVerified
    }

    /// Başarı metni yalnızca gerçekten doğrulanan denetimleri anar (SHA-256 tablosu yoksa yalnızca Ed25519).
    public var successMessageKey: LKey {
        checksumVerified ? .appUpdateVerifiedSuccess : .appUpdateVerifiedSignatureOnly
    }
}

/// Arhivar'ın kendi güncellemesini GitHub Releases üzerinden denetler ve indirilen sürümü SHA-256 + Ed25519 ile doğrular.
/// Uygulama ad-hoc imzalı olduğu için kendini kurmaz; doğrulanan disk kalıbını kullanıcı açar.
public enum AppUpdateChecker {
    public enum CheckError: Error, Equatable, Sendable {
        /// Depo özel ya da henüz sürüm yok (GitHub 404 döndürür).
        case noReleases
        case badResponse(Int)
        case invalidData
    }

    public enum VerifiedDownloadError: Error, Equatable, Sendable, LocalizedError {
        case noDownloadURL
        case downloadFailed(Int)
        case missingPublicKey
        case missingVerificationMetadata
        case missingSignature
        case unsafeFileName
        case checksumMismatch(expected: String, actual: String)
        case signatureInvalid

        public var errorDescription: String? {
            switch self {
            case .noDownloadURL:
                return "No verified download asset URL found."
            case .downloadFailed(let status):
                return "HTTP \(status)"
            case .missingPublicKey:
                return "Embedded Ed25519 public key (\(UpdateSignature.publicKeyInfoKey)) is missing."
            case .missingVerificationMetadata:
                return "Release does not include .relsig or SHA256SUMS verification metadata."
            case .missingSignature:
                return "Release does not include an Ed25519 .relsig signature; the update was refused."
            case .unsafeFileName:
                return "Release asset has an unsafe file name; the update was refused."
            case .checksumMismatch(let expected, let actual):
                return "SHA-256 mismatch (expected \(expected.prefix(12))..., got \(actual.prefix(12))...)."
            case .signatureInvalid:
                return "Ed25519 signature verification failed."
            }
        }
    }

    public static func latestReleaseURL(repository: String) -> URL? {
        URL(string: "https://api.github.com/repos/\(repository)/releases/latest")
    }

    /// GitHub API yanıtını okur. Taslak ve ön sürümler yok sayılır.
    ///
    /// "İndir" bağlantısı `NSWorkspace` ile açıldığı için sayfa ve indirme adresi yalnızca bu deponun GitHub sürümlerini
    /// gösterebilir (`https://github.com/<depo>/releases/…`). Yanıttaki başka bir site, `file://` ya da bir uygulamayı
    /// açan özel URL şeması kabul edilmez: sayfa geçersizse yanıt reddedilir, indirme adresi geçersizse sayfa açılır.
    public static func parse(_ data: Data, repository: String) throws -> AppRelease {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tag = object["tag_name"] as? String,
              let page = (object["html_url"] as? String).flatMap(URL.init(string:)),
              object["draft"] as? Bool != true, object["prerelease"] as? Bool != true else {
            throw CheckError.invalidData
        }
        guard isReleaseURL(page, repository: repository, download: false) else {
            AppLog.shared.warning(.update, "Ignored a release page outside the GitHub releases of \(repository)", detail: page.absoluteString)
            throw CheckError.invalidData
        }
        let assets = (object["assets"] as? [[String: Any]]) ?? []
        func asset(withSuffix suffix: String) -> URL? { asset { $0.hasSuffix(suffix) } }
        func asset(matching predicate: (String) -> Bool) -> URL? {
            guard let url = assets.first(where: { ($0["name"] as? String).map { predicate($0.lowercased()) } == true })
                .flatMap({ $0["browser_download_url"] as? String })
                .flatMap(URL.init(string:)) else { return nil }
            guard isReleaseURL(url, repository: repository, download: true) else {
                AppLog.shared.warning(.update, "Ignored a download address outside the GitHub releases of \(repository)", detail: url.absoluteString)
                return nil
            }
            return url
        }
        // İndirilen dosyanın adı adresin son bileşeninden gelir; "%2E%2E" ya da "..%2F" taşıyan bir adres hazırlık ve
        // hedef klasörünün dışını gösterirdi. Yalnızca varlık adıyla aynı, güvenli bir dosya adı taşıyan adres indirilir.
        func download(withSuffix suffix: String) -> URL? {
            guard let entry = assets.first(where: { ($0["name"] as? String)?.lowercased().hasSuffix(suffix) == true }),
                  let name = entry["name"] as? String, let url = asset(withSuffix: suffix) else { return nil }
            guard safeFileName(of: url)?.lowercased() == name.lowercased() else {
                AppLog.shared.warning(.update, "Ignored a download whose address does not end in a safe asset name", detail: url.absoluteString)
                return nil
            }
            return url
        }
        return AppRelease(
            version: normalizedVersion(tag),
            pageURL: page,
            downloadURL: download(withSuffix: ".dmg") ?? download(withSuffix: ".zip"),
            signatureURL: asset(withSuffix: ".dmg.relsig"),
            checksumsURL: asset { $0 == "sha256sums.txt" || $0 == "sha256sums" }
        )
    }

    /// Adres bu deponun GitHub sürümlerinden biri mi? Yalnızca `https`, ana makine tam olarak `github.com` (kullanıcı adı,
    /// parola, başka bağlantı noktası yok) ve yol `/<depo>/releases/` (indirmede `/<depo>/releases/download/`) ile başlar;
    /// ".." bileşenleri önce çözülür.
    static func isReleaseURL(_ url: URL, repository: String, download: Bool) -> Bool {
        guard url.scheme?.lowercased() == "https", url.host?.lowercased() == "github.com",
              url.user == nil, url.password == nil, url.port == nil || url.port == 443 else { return false }
        let prefix = "/" + repository.lowercased() + (download ? "/releases/download/" : "/releases/")
        return url.standardized.path.lowercased().hasPrefix(prefix)
    }

    /// Adresin son bileşeni güvenli bir dosya adıysa onu döndürür: yalnızca ASCII harf, rakam, ".", "_" ve "-"; nokta ile
    /// başlamaz (".", "..", gizli dosya) ve yol ayracı içermez. `URL.lastPathComponent` yüzde kodlamasını çözer
    /// ("..%2F..%2Fx.dmg" → "../../x.dmg"); böyle bir ad klasörün dışına taşınırdı.
    static func safeFileName(of url: URL) -> String? {
        let name = url.lastPathComponent
        guard !name.isEmpty, name.utf8.count <= 128, !name.hasPrefix("."),
              name.utf8.allSatisfy({ ($0 >= 0x30 && $0 <= 0x39) || ($0 >= 0x41 && $0 <= 0x5A) || ($0 >= 0x61 && $0 <= 0x7A) || $0 == 0x2E || $0 == 0x5F || $0 == 0x2D })
        else { return nil }
        return name
    }

    /// Kısa bir sürüm numarası mı: "1.2.3", "1.2.3-beta1"; en çok 40 karakter, yalnızca ASCII harf, rakam, nokta, tire, artı.
    /// Sürüm numarası imzalanan iletiye girer; satır sonu ya da başka bir ayraç taşıyan bir etiket kabul edilmez.
    static func isVersionText(_ text: String) -> Bool {
        guard (1...40).contains(text.count), text.first?.isASCII == true, text.first?.isNumber == true else { return false }
        return text.unicodeScalars.allSatisfy { $0.isASCII && (CharacterSet.alphanumerics.contains($0) || $0 == "." || $0 == "-" || $0 == "+") }
    }

    /// "v1.2.3" → "1.2.3"
    public static func normalizedVersion(_ tag: String) -> String {
        tag.hasPrefix("v") || tag.hasPrefix("V") ? String(tag.dropFirst()) : tag
    }

    /// Sayısal karşılaştırma; eksik bileşenler 0 sayılır ("1.1" == "1.1.0", "1.0.10" > "1.0.9").
    public static func isNewer(_ candidate: String, than current: String) -> Bool {
        func parts(_ value: String) -> [Int] {
            normalizedVersion(value).split(separator: ".").map { Int($0.prefix { $0.isNumber }) ?? 0 }
        }
        let lhs = parts(candidate), rhs = parts(current)
        for index in 0..<max(lhs.count, rhs.count) {
            let left = index < lhs.count ? lhs[index] : 0
            let right = index < rhs.count ? rhs[index] : 0
            if left != right { return left > right }
        }
        return false
    }

    /// Yalnızca herkese açık sürüm listesi istenir; kullanıcı verisi gönderilmez.
    public static func latest(repository: String, session: URLSession = .shared) async throws -> AppRelease {
        guard let url = latestReleaseURL(repository: repository) else { throw CheckError.invalidData }
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 404 { throw CheckError.noReleases }
        guard (200..<300).contains(status) else { throw CheckError.badResponse(status) }
        return try parse(data, repository: repository)
    }

    /// Sürüm arşivini geçici bir dosyaya indirir; Ed25519 `.relsig` imzasını (zorunlu) ve varsa SHA-256 özetini doğruladıktan sonra hedef klasöre taşır.
    /// İmza sürüm numarasını ve dosyanın özetini kapsar: başka bir sürüm için imzalanmış eski bir DMG yeni sürüm diye kabul edilmez.
    /// İmza dosyası ya da gömülü açık anahtar yoksa indirme hiç başlamaz.
    /// Dosyayı uygulama kendisi indirdiği için karantina özniteliği taşımaz; bütünlük denetimi yalnızca bu doğrulamadır.
    public static func downloadAndVerify(
        release: AppRelease,
        destinationDirectory: URL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory,
        publicKeyOverride: String? = nil,
        session: URLSession = .shared
    ) async throws -> VerifiedUpdateResult {
        guard let downloadURL = release.downloadURL else {
            throw VerifiedDownloadError.noDownloadURL
        }
        guard release.signatureURL != nil || release.checksumsURL != nil else {
            throw VerifiedDownloadError.missingVerificationMetadata
        }
        // SHA256SUMS aynı sürüm kanalından gelir ve tek başına bir şey kanıtlamaz; Ed25519 imzası olmayan sürüm reddedilir.
        guard let signatureURL = release.signatureURL else {
            throw VerifiedDownloadError.missingSignature
        }
        guard let publicKey = publicKeyOverride ?? UpdateSignature.bundledPublicKey, !publicKey.isEmpty else {
            throw VerifiedDownloadError.missingPublicKey
        }
        guard let fileName = safeFileName(of: downloadURL), isVersionText(release.version) else {
            throw VerifiedDownloadError.unsafeFileName
        }

        let fm = FileManager.default
        let stagingDir = fm.temporaryDirectory.appendingPathComponent("ArhivarUpdate-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: stagingDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: stagingDir) }

        let (archiveTempURL, archiveResponse) = try await session.download(from: downloadURL)
        let archiveStatus = (archiveResponse as? HTTPURLResponse)?.statusCode ?? 200
        guard (200..<300).contains(archiveStatus) else {
            try? fm.removeItem(at: archiveTempURL)
            throw VerifiedDownloadError.downloadFailed(archiveStatus)
        }

        let stagedFileURL = stagingDir.appendingPathComponent(fileName)
        if fm.fileExists(atPath: stagedFileURL.path) {
            try fm.removeItem(at: stagedFileURL)
        }
        try fm.moveItem(at: archiveTempURL, to: stagedFileURL)

        let actualSHA = try UpdateChecksums.sha256(of: stagedFileURL)
        var checksumVerified = false

        if let checksumsURL = release.checksumsURL {
            let (sumData, sumResponse) = try await session.data(from: checksumsURL)
            let sumStatus = (sumResponse as? HTTPURLResponse)?.statusCode ?? 200
            guard (200..<300).contains(sumStatus) else {
                throw VerifiedDownloadError.downloadFailed(sumStatus)
            }
            let table = UpdateChecksums.parse(String(decoding: sumData, as: UTF8.self))
            guard let expectedSHA = table[fileName] ?? table["./\(fileName)"] else {
                throw VerifiedDownloadError.checksumMismatch(expected: "missing", actual: actualSHA)
            }
            guard expectedSHA.caseInsensitiveCompare(actualSHA) == .orderedSame else {
                throw VerifiedDownloadError.checksumMismatch(expected: expectedSHA, actual: actualSHA)
            }
            checksumVerified = true
        }

        let (sigData, sigResponse) = try await session.data(from: signatureURL)
        let sigStatus = (sigResponse as? HTTPURLResponse)?.statusCode ?? 200
        guard (200..<300).contains(sigStatus) else {
            throw VerifiedDownloadError.downloadFailed(sigStatus)
        }
        let sigText = String(decoding: sigData, as: UTF8.self)
        let isValid = UpdateSignature.isValid(version: release.version, sha256: actualSHA, signatureBase64: sigText, publicKeyBase64: publicKey)
        guard isValid else {
            throw VerifiedDownloadError.signatureInvalid
        }

        try fm.createDirectory(at: destinationDirectory, withIntermediateDirectories: true)
        let finalURL = destinationDirectory.appendingPathComponent(fileName)
        if fm.fileExists(atPath: finalURL.path) {
            try fm.removeItem(at: finalURL)
        }
        try fm.moveItem(at: stagedFileURL, to: finalURL)

        AppLog.shared.info(.update, "Verified update downloaded to \(finalURL.path)", detail: "SHA-256: \(actualSHA), checksum table: \(checksumVerified), Ed25519: true")
        return VerifiedUpdateResult(
            fileURL: finalURL,
            sha256: actualSHA,
            signatureVerified: true,
            checksumVerified: checksumVerified
        )
    }
}

// MARK: - Ed25519 Update Signatures

public enum UpdateSignature {
    public static let publicKeyInfoKey = "ArhivarUpdatePublicEDKey"

    /// The base64 Ed25519 public key that release DMGs must be signed with.
    public static var bundledPublicKey: String? {
        Bundle.main.object(forInfoDictionaryKey: publicKeyInfoKey) as? String
    }

    /// Sürüm imzasının kapsadığı ileti: sabit bir önek, sürüm numarası ve dosyanın SHA-256 özeti. `Scripts/update_signing.swift`
    /// (`sign-release`) aynı iletiyi imzalar; biri değişirse öbürü de değişmelidir.
    public static let messagePrefix = "arhivar-update-v1"

    public static func message(version: String, sha256: String) -> Data {
        Data("\(messagePrefix)\n\(version)\n\(sha256.lowercased())\n".utf8)
    }

    /// İmza, bu sürüm numarası ve bu özet için geçerli mi.
    public static func isValid(version: String, sha256: String, signatureBase64: String, publicKeyBase64: String) -> Bool {
        guard
            let signature = Data(base64Encoded: signatureBase64.trimmingCharacters(in: .whitespacesAndNewlines)),
            let publicKeyData = Data(base64Encoded: publicKeyBase64),
            let publicKey = try? Curve25519.Signing.PublicKey(rawRepresentation: publicKeyData)
        else {
            return false
        }
        return publicKey.isValidSignature(signature, for: message(version: version, sha256: sha256))
    }

    /// Returns true when `signatureBase64` is a valid Ed25519 signature of the file for `publicKeyBase64`
    /// (the legacy `.dmg.sig` kind, kept for versions up to 1.7.2; the app itself no longer accepts it for updates).
    public static func isValid(fileURL: URL, signatureBase64: String, publicKeyBase64: String) throws -> Bool {
        guard
            let signature = Data(base64Encoded: signatureBase64.trimmingCharacters(in: .whitespacesAndNewlines)),
            let publicKeyData = Data(base64Encoded: publicKeyBase64),
            let publicKey = try? Curve25519.Signing.PublicKey(rawRepresentation: publicKeyData)
        else {
            return false
        }
        let data = try Data(contentsOf: fileURL, options: .mappedIfSafe)
        return publicKey.isValidSignature(signature, for: data)
    }
}

// MARK: - SHA-256 Checksums

public enum UpdateChecksums {
    /// Parses `shasum -a 256` output into a file name → lowercase hex digest map.
    public static func parse(_ text: String) -> [String: String] {
        var result: [String: String] = [:]
        for line in text.split(whereSeparator: \.isNewline) {
            let parts = line.split(maxSplits: 1, whereSeparator: \.isWhitespace)
            guard parts.count == 2 else { continue }
            let digest = parts[0].lowercased()
            guard digest.count == 64, digest.allSatisfy(\.isHexDigit) else { continue }
            var fileName = parts[1].trimmingCharacters(in: .whitespaces)
            if fileName.hasPrefix("*") {
                fileName.removeFirst()
            }
            result[fileName] = digest
        }
        return result
    }

    /// Streams the file through SHA-256 and returns the lowercase hex digest.
    public static func sha256(of fileURL: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: fileURL)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty {
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

