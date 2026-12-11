import Foundation
import MonitorCore

enum MonitorEdition {
    static var name: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "Preprint Monitor" }
    static var storageName: String { Bundle.main.object(forInfoDictionaryKey: "MonitorStorageName") as? String ?? "Preprint Monitor" }

    static var testLibraryURL: URL? {
        guard Bundle.main.object(forInfoDictionaryKey: "MonitorAllowLibraryOverride") as? Bool == true,
              let path = ProcessInfo.processInfo.environment["PAPER_MONITOR_LIBRARY"] else { return nil }
        return URL(fileURLWithPath: path, isDirectory: true)
    }

    static func readingDefaults() throws -> ReadingDefaults {
        guard let url = Bundle.main.url(forResource: "PersonalDefaults", withExtension: "json") else { return ReadingDefaults() }
        return try JSONDecoder().decode(ReadingDefaults.self, from: Data(contentsOf: url))
    }
}
