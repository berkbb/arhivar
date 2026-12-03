// SPDX-License-Identifier: GPL-3.0-only
import Darwin
import Foundation
import os

private let trackedArhivarDefaults = OSAllocatedUnfairLock(initialState: [(suite: String, folder: URL)]())
private let installArhivarDefaultsCleanup: Void = {
    atexit {
        for entry in trackedArhivarDefaults.withLock({ $0 }) {
            guard FileManager.default.fileExists(atPath: entry.folder.path) else { continue }
            CFPreferencesAppSynchronize(entry.suite as CFString)
            try? FileManager.default.removeItem(at: entry.folder)
        }
    }
}()

/// Test ayar alanı (`UserDefaults`): kullanıcının `~/Library/Preferences` klasörüne hiçbir şey yazmaz.
final class TestDefaults: @unchecked Sendable {
    let name: String
    let suite: String
    let folder: URL
    let defaults: UserDefaults
    private let ownsFolder: Bool

    convenience init(_ prefix: String) throws {
        let id = UUID().uuidString
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ArhivarDefaults-\(id)", isDirectory: true)
        try self.init(suite: folder.appendingPathComponent("\(prefix)-\(id)").path, ownsFolder: true)
    }

    convenience init(reopening suite: String) throws {
        try self.init(suite: suite, ownsFolder: false)
    }

    private init(suite: String, ownsFolder: Bool) throws {
        guard suite.hasPrefix("/") else { throw CocoaError(.fileWriteInvalidFileName) }
        self.suite = suite
        self.ownsFolder = ownsFolder
        let url = URL(fileURLWithPath: suite)
        name = url.lastPathComponent
        folder = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        guard let defaults = UserDefaults(suiteName: suite) else { throw CocoaError(.fileWriteUnknown) }
        self.defaults = defaults
        if ownsFolder {
            _ = installArhivarDefaultsCleanup
            trackedArhivarDefaults.withLock { $0.append((suite, folder)) }
        }
    }

    func remove() {
        defaults.removePersistentDomain(forName: suite)
        CFPreferencesAppSynchronize(suite as CFString)
        try? FileManager.default.removeItem(at: folder)
    }

    deinit {
        if ownsFolder { remove() }
    }
}
