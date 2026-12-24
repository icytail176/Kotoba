import CryptoKit
import Foundation
import SwiftData

nonisolated struct LocalBackup: Codable, Identifiable, Equatable, Sendable {
    let id: UUID
    let day: String
    let date: Date
    let byteCount: Int
    let wordCount: Int
    let bookCount: Int
    let logCount: Int
    let digest: Data
}

nonisolated enum LocalBackupError: LocalizedError {
    case invalidFile
    case invalidIndex
    case unavailable

    var errorDescription: String? {
        switch self {
        case .invalidFile: "备份文件不完整或已被修改，请选择其他副本。"
        case .invalidIndex: "无法读取本地备份目录。原有文件已保留。"
        case .unavailable: "这份备份已更新，请重新选择。"
        }
    }
}

/// The index is the commit point. Never replace the only good copy in place.
actor AutomaticBackupStore {
    private struct Index: Codable {
        var entries: [LocalBackup] = []
        var retired: [LocalBackup] = []
    }

    private let container: ModelContainer
    private let directory: URL
    private let calendar: Calendar
    private let writeCandidate: @Sendable (Data, URL) throws -> Void
    private var indexURL: URL { directory.appendingPathComponent("index.json") }

    init(
        container: ModelContainer,
        directory: URL,
        calendar: Calendar = .autoupdatingCurrent,
        writeCandidate: @escaping @Sendable (Data, URL) throws -> Void = {
            try $0.write(to: $1, options: .withoutOverwriting)
        }
    ) {
        self.container = container
        self.directory = directory
        self.calendar = calendar
        self.writeCandidate = writeCandidate
    }

    func list() throws -> [LocalBackup] {
        try loadIndex().entries
    }

    func read(_ entry: LocalBackup) throws -> Data {
        guard try loadIndex().entries.contains(entry) else { throw LocalBackupError.unavailable }
        return try verifiedData(entry)
    }

    func create(
        at date: Date,
        stillCurrent: @Sendable () async -> Bool
    ) async throws -> [LocalBackup]? {
        // A fresh context sees only committed data and never crosses this actor.
        let context = ModelContext(container)
        context.autosaveEnabled = false
        let service = KotobaBackupService()
        let snapshot = try service.makeBackup(in: context, exportedAt: date)
        let bytes = try service.encodeFullBackup(snapshot)
        var local = Calendar(identifier: .gregorian)
        local.timeZone = calendar.timeZone
        let parts = local.dateComponents([.year, .month, .day], from: date)
        let day = String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
        let entry = LocalBackup(
            id: UUID(), day: day, date: date, byteCount: bytes.count,
            wordCount: snapshot.vocabularyWords.count, bookCount: snapshot.wordBooks.count,
            logCount: snapshot.reviewLogs.count, digest: Data(SHA256.hash(data: bytes))
        )

        let files = FileManager.default
        try files.createDirectory(at: directory, withIntermediateDirectories: true)
        let candidate = file(for: entry)
        guard !files.fileExists(atPath: candidate.path) else { throw CocoaError(.fileWriteFileExists) }
        var published = false
        defer { if !published { try? files.removeItem(at: candidate) } }
        try writeCandidate(bytes, candidate)
        let verified = try service.decodeBackup(from: verifiedData(entry))
        guard verified.schemaVersion == KotobaBackupService.schemaVersion,
              verified.wordBooks.count == entry.bookCount,
              verified.vocabularyWords.count == entry.wordCount,
              verified.learningProgress.count == snapshot.learningProgress.count,
              verified.reviewLogs.count == entry.logCount else { throw LocalBackupError.invalidFile }
        guard await stillCurrent() else { return nil }

        var index = try loadIndex()
        let next = [entry] + index.entries.filter { $0.day != day }.prefix(6)
        let kept = Set(next.map(\.id))
        index.retired += index.entries.filter { !kept.contains($0.id) }
        index.entries = next
        try saveIndex(index)
        published = true

        // Retry interrupted cleanup on the next successful publish. Do not scan
        // the directory or delete unregistered, replaced or edited files.
        if !index.retired.isEmpty {
            index.retired = index.retired.filter { old in
                let url = file(for: old)
                guard files.fileExists(atPath: url.path) else { return false }
                do {
                    _ = try verifiedData(old)
                    try files.removeItem(at: url)
                    return false
                } catch { return true }
            }
            try? saveIndex(index)
        }
        return index.entries
    }

    private func file(for entry: LocalBackup) -> URL {
        directory.appendingPathComponent(entry.id.uuidString + ".json")
    }

    private func verifiedData(_ entry: LocalBackup) throws -> Data {
        let url = file(for: entry)
        let info = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard info.isRegularFile == true, info.isSymbolicLink != true, info.fileSize == entry.byteCount else {
            throw LocalBackupError.invalidFile
        }
        let data = try Data(contentsOf: url)
        guard Data(SHA256.hash(data: data)) == entry.digest else { throw LocalBackupError.invalidFile }
        return data
    }

    private func loadIndex() throws -> Index {
        do {
            let index = try JSONDecoder().decode(Index.self, from: Data(contentsOf: indexURL))
            let ids = (index.entries + index.retired).map(\.id)
            guard Set(ids).count == ids.count else { throw LocalBackupError.invalidIndex }
            return index
        } catch CocoaError.fileReadNoSuchFile {
            return Index()
        } catch {
            throw LocalBackupError.invalidIndex
        }
    }

    private func saveIndex(_ index: Index) throws {
        try JSONEncoder().encode(index).write(to: indexURL, options: .atomic)
    }
}
