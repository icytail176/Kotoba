import CryptoKit
import Darwin
import Foundation

enum StudyCheckpointError: LocalizedError {
    case invalid, busy, changed, conflict, unavailable

    var errorDescription: String? {
        switch self {
        case .invalid: return "续学文件损坏、版本不兼容或不属于此数据库，已隔离。结束本组只会丢弃临时进度。"
        case .busy: return "另一个窗口正在学习，请先在该窗口暂停。"
        case .changed: return "学习组已发生变化，请重新检查后再继续。"
        case .conflict: return "词条或学习进度已变化，请回到首页核对。"
        case .unavailable: return "暂时无法读取续学文件，请重试。"
        }
    }
}

/// A lease covers both the SwiftData save and the two surrounding atomic writes.
/// Keep the lock on a separate inode because replacing the checkpoint changes its inode.
@MainActor
final class StudyCheckpointStore {
    private struct Envelope: Codable {
        let version: Int
        let payload: Data
        let digest: Data
    }

    let database: String
    let url: URL
    var quarantineURL: URL { url.appendingPathExtension("quarantine") }
    private let files = FileManager.default
    private let beforeWrite: (StudyCheckpoint) throws -> Void
    private var descriptor: Int32 = -1
    private var lastID: UUID?
    private var lastSequence = 0

    init(storeURL: URL, beforeWrite: @escaping (StudyCheckpoint) throws -> Void = { _ in }) {
        database = storeURL.standardizedFileURL.path
        url = storeURL.deletingLastPathComponent()
            .appendingPathComponent("Study Sessions", isDirectory: true)
            .appendingPathComponent(storeURL.lastPathComponent + ".checkpoint")
        self.beforeWrite = beforeWrite
    }

    deinit {
        if descriptor >= 0 { _ = Darwin.close(descriptor) }
    }

    func acquire() throws {
        guard descriptor < 0 else { throw StudyCheckpointError.busy }
        try files.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        descriptor = Darwin.open(
            url.appendingPathExtension("lock").path,
            O_RDWR | O_CREAT | O_EXLOCK | O_NONBLOCK | O_CLOEXEC, mode_t(0o600)
        )
        guard descriptor >= 0 else {
            let code = errno
            if code == EWOULDBLOCK { throw StudyCheckpointError.busy }
            throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
        }
    }

    func release() {
        if descriptor >= 0 { _ = Darwin.close(descriptor) }
        descriptor = -1
    }

    func read() throws -> StudyCheckpoint? {
        guard descriptor >= 0 else { throw StudyCheckpointError.busy }
        lastID = nil
        lastSequence = 0
        guard !files.fileExists(atPath: quarantineURL.path) else { throw StudyCheckpointError.invalid }
        guard files.fileExists(atPath: url.path) else { return nil }
        let data = try Data(contentsOf: url)
        let point: StudyCheckpoint
        do {
            let decoder = PropertyListDecoder()
            let envelope = try decoder.decode(Envelope.self, from: data)
            guard envelope.version == 1, Data(SHA256.hash(data: envelope.payload)) == envelope.digest
            else { throw StudyCheckpointError.invalid }
            point = try decoder.decode(StudyCheckpoint.self, from: envelope.payload)
            try point.validate(database: database)
        } catch {
            try files.moveItem(at: url, to: quarantineURL)
            throw StudyCheckpointError.invalid
        }
        if point.finished {
            try files.removeItem(at: url)
            return nil
        }
        lastID = point.id
        lastSequence = point.sequence
        return point
    }

    func write(_ point: StudyCheckpoint) throws {
        guard descriptor >= 0, lastID == nil || lastID == point.id, point.sequence == lastSequence + 1
        else { throw StudyCheckpointError.changed }
        try point.validate(database: database)
        try beforeWrite(point)
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        let payload = try encoder.encode(point)
        let envelope = Envelope(version: 1, payload: payload, digest: Data(SHA256.hash(data: payload)))
        try encoder.encode(envelope).write(to: url, options: .atomic)
        lastID = point.id
        lastSequence = point.sequence
        // If cleanup is interrupted, read() will see the durable completion marker.
        if point.finished { try? files.removeItem(at: url) }
    }

    func discard(quarantined: Bool) throws {
        guard descriptor >= 0 else { throw StudyCheckpointError.busy }
        try files.removeItem(at: quarantined ? quarantineURL : url)
    }
}
