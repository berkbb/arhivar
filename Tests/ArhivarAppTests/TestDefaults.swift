// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// Test ayar alanı (`UserDefaults`): kullanıcının `~/Library/Preferences` klasörüne hiçbir şey yazmaz.
final class TestDefaults: @unchecked Sendable {
    let name: String
    let suite: String
    let folder: URL
    let defaults: UserDefaults

    convenience init(_ prefix: String) throws {
        let id = UUID().uuidString
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ArhivarDefaults-\(id)", isDirectory: true)
        try self.init(suite: folder.appendingPathComponent("\(prefix)-\(id)").path)
    }

    convenience init(reopening suite: String) throws {
        try self.init(suite: suite)
    }

    private init(suite: String) throws {
        guard suite.hasPrefix("/") else { throw CocoaError(.fileWriteInvalidFileName) }
        self.suite = suite
        let url = URL(fileURLWithPath: suite)
        name = url.lastPathComponent
        folder = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        guard let defaults = UserDefaults(suiteName: suite) else { throw CocoaError(.fileWriteUnknown) }
        self.defaults = defaults
    }

    func remove() {
        defaults.removePersistentDomain(forName: suite)
        CFPreferencesAppSynchronize(suite as CFString)
        try? FileManager.default.removeItem(at: folder)
    }

    deinit {
        remove()
    }
}
