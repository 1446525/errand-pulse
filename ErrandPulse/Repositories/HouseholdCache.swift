import Foundation

struct HouseholdSnapshot: Codable, Hashable, Sendable {
    var household: Household
    var errands: [Errand]
}

protocol HouseholdCache {
    func loadSnapshot() throws -> HouseholdSnapshot?
    func saveSnapshot(_ snapshot: HouseholdSnapshot) throws
    func clear() throws
}

enum LocalCacheError: Error, LocalizedError, Equatable {
    case cacheDirectoryUnavailable

    var errorDescription: String? {
        "The local cache folder is not available."
    }
}

/// Stores the latest household snapshot as JSON in the App Group container.
final class LocalHouseholdCache: HouseholdCache {
    static let cacheFileName = "household-cache.json"

    private let fileURL: URL?
    private let fileManager: FileManager
    private let lock = NSLock()

    init(
        appGroupIdentifier: String = AppConfiguration.appGroupIdentifier,
        fileManager: FileManager = .default,
        directoryURL: URL? = nil
    ) {
        self.fileManager = fileManager
        if let directoryURL {
            self.fileURL = directoryURL.appendingPathComponent(Self.cacheFileName, isDirectory: false)
        } else if let containerURL = fileManager.containerURL(
            forSecurityApplicationGroupIdentifier: appGroupIdentifier
        ) {
            self.fileURL = containerURL.appendingPathComponent(Self.cacheFileName, isDirectory: false)
        } else {
            let fallbackURL = fileManager.urls(for: .cachesDirectory, in: .userDomainMask).first
            self.fileURL = fallbackURL?.appendingPathComponent(Self.cacheFileName, isDirectory: false)
        }
    }

    func loadSnapshot() throws -> HouseholdSnapshot? {
        lock.lock()
        defer { lock.unlock() }
        guard let fileURL else {
            throw LocalCacheError.cacheDirectoryUnavailable
        }
        guard fileManager.fileExists(atPath: fileURL.path) else {
            return nil
        }
        let data = try Data(contentsOf: fileURL)
        return try JSONDecoder().decode(HouseholdSnapshot.self, from: data)
    }

    func saveSnapshot(_ snapshot: HouseholdSnapshot) throws {
        lock.lock()
        defer { lock.unlock() }
        guard let fileURL else {
            throw LocalCacheError.cacheDirectoryUnavailable
        }
        try fileManager.createDirectory(
            at: fileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let data = try JSONEncoder().encode(snapshot)
        try data.write(to: fileURL, options: [.atomic])
    }

    func clear() throws {
        lock.lock()
        defer { lock.unlock() }
        guard let fileURL else {
            return
        }
        if fileManager.fileExists(atPath: fileURL.path) {
            try fileManager.removeItem(at: fileURL)
        }
    }
}
