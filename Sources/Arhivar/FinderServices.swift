// SPDX-License-Identifier: GPL-3.0-only
import AppKit

/// Info.plist'teki NSServices girdilerinin hedefi. Finder'da seçili dosyalar panodan okunur.
final class FinderServices: NSObject {
    /// Kullanıcının servis isteği; penceresiz bir açılış artık kendiliğinden kapanmaz (bkz. `HandoffAutoQuit`).
    var onUserRequest: () -> Void = {}

    /// "Arhivar ile Buraya Çıkar"
    @objc func extractHere(_ pasteboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        let urls = fileURLs(from: pasteboard)
        guard !urls.isEmpty else { return }
        onUserRequest()
        requestActivationFromBackground()
        AppModel.shared.presentMainWindow()
        AppModel.shared.extractHere(urls)
    }

    /// "Arhivar ile Sıkıştır"
    @objc func compress(_ pasteboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        let urls = fileURLs(from: pasteboard)
        guard !urls.isEmpty else { return }
        onUserRequest()
        requestActivationFromBackground()
        AppModel.shared.presentMainWindow()
        AppModel.shared.beginCreate(sources: urls)
    }

    /// "Arhivar ile Aç"
    @objc func openArchive(_ pasteboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        guard let url = fileURLs(from: pasteboard).first else { return }
        onUserRequest()
        requestActivationFromBackground()
        AppModel.shared.presentMainWindow()
        AppModel.shared.openArchive(url)
    }

    /// Servisler sağlayıcıyı Finder öndeyken arka planda başlatır ve macOS 14+ `activate()` isteğini reddedebilir.
    /// Kendi paketimizi LaunchServices ile yeniden açmak uygulamayı etkinleştirir; `presentMainWindow()` içindeki
    /// `activate()` çağrısı yedek olarak kalır.
    private func requestActivationFromBackground() {
        let bundleURL = Bundle.main.bundleURL
        guard bundleURL.pathExtension == "app" else { return }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.openApplication(at: bundleURL, configuration: configuration)
    }

    private func fileURLs(from pasteboard: NSPasteboard) -> [URL] {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        return pasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [URL] ?? []
    }
}
