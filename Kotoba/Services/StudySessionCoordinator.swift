import Combine
import Foundation
import Observation
import SwiftData

/// One coordinator per database in WindowGroup. Every mutation is synchronous on
/// the main actor, so a second key event cannot interleave with a rating save.
@MainActor
@Observable
final class StudySessionCoordinator {
    let store: StudyCheckpointStore
    private let now: () -> Date
    private(set) var checkpoint: StudyCheckpoint?
    private(set) var owner: UUID?
    private(set) var conflicts = Set<UUID>()
    private(set) var missingBook = false
    private(set) var quarantined = false
    private(set) var isImporting = false
    private(set) var readError: String?
    private(set) var writeError: String?
    private var unsaved: StudyCheckpoint?
    private var committing = false
    @ObservationIgnored private var observation: AnyCancellable?

    init(store: StudyCheckpointStore, now: @escaping () -> Date = Date.init) {
        self.store = store
        self.now = now
    }

    var hasGroup: Bool { checkpoint != nil || quarantined }
    var isBlocked: Bool {
        isImporting || readError != nil || writeError != nil || missingBook || !conflicts.isEmpty || quarantined
    }
    var warning: String? {
        if let writeError { return writeError }
        if let readError { return readError }
        if quarantined { return StudyCheckpointError.invalid.localizedDescription }
        if missingBook { return "原词书已不存在。可恢复原词书后重试，或结束本组。" }
        if !conflicts.isEmpty {
            return "有 \(conflicts.count) 个词已删除、移动、归档，或答案、学习记录已改变。可跳过这些词，已保存的评价保持不变。"
        }
        return nil
    }

    func observe(_ context: ModelContext) {
        guard observation == nil else { return }
        refresh(in: context)
        observation = NotificationCenter.default.publisher(for: ModelContext.didSave, object: context)
            .sink { [weak self, weak context] _ in
                guard let self, let context, !self.committing, !self.isImporting else { return }
                self.recheck(in: context)
            }
    }

    func refresh(in context: ModelContext) {
        guard owner == nil, unsaved == nil, !isImporting else { return }
        do {
            try store.acquire()
            defer { store.release() }
            try reload(in: context)
        } catch {
            readError = error.localizedDescription
        }
    }

    private func reload(in context: ModelContext) throws {
        readError = nil
        quarantined = false
        do {
            checkpoint = try store.read()
        } catch StudyCheckpointError.invalid {
            checkpoint = nil
            quarantined = true
        }
        recheck(in: context)
    }

    private func recheck(in context: ModelContext) {
        conflicts = []
        missingBook = false
        guard let point = unsaved ?? checkpoint, !point.finished else { return }
        do {
            // A backup restore uses a sibling context. Read committed values, even
            // if a window still holds references fetched before that restore.
            let recovery = try StudyRecovery(point, in: ModelContext(context.container))
            conflicts = recovery.conflicts
            missingBook = recovery.missingBook
            readError = nil
        } catch {
            readError = error.localizedDescription
        }
    }

    func beginImport() throws {
        guard !isImporting else { throw KotobaBackupImportError.alreadyInProgress }
        isImporting = true
    }

    func finishImport(changed: Bool, context: ModelContext) {
        if changed { recheck(in: context) }
        isImporting = false
    }

    /// Re-read under the lock so a second window cannot use a stale confirmation.
    func claim(_ token: UUID, resuming id: UUID?, in context: ModelContext) throws {
        guard owner == nil, unsaved == nil, !isImporting else { throw StudyCheckpointError.busy }
        let sequence = checkpoint?.sequence
        try store.acquire()
        do {
            try reload(in: context)
            guard !quarantined, readError == nil, checkpoint?.id == id, checkpoint?.sequence == sequence
            else { throw StudyCheckpointError.changed }
            owner = token
        } catch {
            store.release()
            throw error
        }
    }

    func pause(_ token: UUID) {
        guard token == owner else { return }
        owner = nil
        // Keep a failed write in memory for an explicit retry from the dashboard.
        if unsaved == nil { store.release() }
    }

    func canAct(_ token: UUID) -> Bool { owner == token && !isBlocked }

    func save(_ value: StudyCheckpoint, by token: UUID, preparing: Bool = false) throws {
        guard owner == token, unsaved == nil else { throw StudyCheckpointError.changed }
        var point = value
        point.sequence += 1
        point.updated = now()
        do {
            try store.write(point)
            checkpoint = point.finished ? nil : point
            conflicts.formIntersection(point.words.keys)
        } catch {
            // A failed intent never reaches SwiftData. Retry via the rating UI.
            if !preparing {
                unsaved = point
                writeError = "续学进度尚未写入，请重试。退出应用可能丢失最近的操作。\n\(error.localizedDescription)"
            }
            throw error
        }
    }

    func retryWrite(in context: ModelContext) {
        guard let point = unsaved, !isImporting else { return }
        do {
            try store.write(point)
            checkpoint = point.finished ? nil : point
            unsaved = nil
            writeError = nil
            if owner == nil { store.release() }
            recheck(in: context)
        } catch {
            writeError = "续学进度仍未写入，请重试。\n\(error.localizedDescription)"
        }
    }

    func commitChanges(_ save: () throws -> Void) throws {
        committing = true
        defer { committing = false }
        try save()
    }

    func discard(in context: ModelContext) throws {
        guard owner == nil, !isImporting, unsaved == nil else { throw StudyCheckpointError.busy }
        let previous = checkpoint
        let wasQuarantined = quarantined
        try store.acquire()
        defer { store.release() }
        try reload(in: context)
        guard hasGroup, previous?.id == checkpoint?.id, previous?.sequence == checkpoint?.sequence,
              wasQuarantined == quarantined else { throw StudyCheckpointError.changed }
        try store.discard(quarantined: quarantined)
        checkpoint = nil
        quarantined = false
        conflicts = []
        missingBook = false
        readError = nil
    }
}
