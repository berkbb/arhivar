// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import Testing

@Suite struct TestDefaultsTests {
    static let preferences = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Preferences", isDirectory: true)

    private var packageRoot: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }

    @Test func settingsStayInTheTestsTemporaryFolder() async throws {
        let store = try TestDefaults("ArhivarDefaultsCheck")
        defer { store.remove() }
        let file = store.folder.appendingPathComponent(store.name + ".plist")
        let userFile = Self.preferences.appendingPathComponent(store.name + ".plist")
        #expect(store.suite.hasPrefix(FileManager.default.temporaryDirectory.path))

        store.defaults.set("tr", forKey: "language")
        CFPreferencesAppSynchronize(store.suite as CFString)
        #expect(FileManager.default.fileExists(atPath: file.path))
        #expect(!FileManager.default.fileExists(atPath: userFile.path))

        let reopened = try TestDefaults(reopening: store.suite)
        #expect(reopened.defaults.string(forKey: "language") == "tr")

        store.remove()
        reopened.remove()
        try await Task.sleep(for: .milliseconds(300))
        CFPreferencesAppSynchronize(store.suite as CFString)
        #expect(!FileManager.default.fileExists(atPath: store.folder.path))
        #expect(!FileManager.default.fileExists(atPath: userFile.path))
    }

    @Test func everyTestOpensItsSettingsThroughTestDefaults() throws {
        let forbidden = try NSRegularExpression(pattern: #"(UserDefaults|NSUserDefaults)\s*(\.init)?\s*\(\s*suiteName|CFPreferencesSet(App)?Value|UserDefaults\.standard\.(set|removeObject|setValue)"#)
        let tests = packageRoot.appendingPathComponent("Tests", isDirectory: true)
        let files = try #require(FileManager.default.enumerator(at: tests, includingPropertiesForKeys: nil))
            .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
        #expect(files.count > 20, "the scan reaches the test sources")
        var offenders: [String] = []
        for file in files where file.lastPathComponent != "TestDefaults.swift" && file.lastPathComponent != "TestDefaultsTests.swift" {
            let text = try String(contentsOf: file, encoding: .utf8)
            guard ["suiteName", "CFPreferencesSet", "UserDefaults.standard"].contains(where: { text.contains($0) }) else { continue }
            for (index, line) in text.components(separatedBy: "\n").enumerated() {
                if line.contains("legacyDomain") { continue }
                let range = NSRange(line.startIndex..., in: line)
                if forbidden.firstMatch(in: line, range: range) != nil {
                    offenders.append("\(file.lastPathComponent):\(index + 1): \(line.trimmingCharacters(in: .whitespaces))")
                }
            }
        }
        #expect(offenders.isEmpty, "open test settings with TestDefaults:\n\(offenders.joined(separator: "\n"))")
    }
}
