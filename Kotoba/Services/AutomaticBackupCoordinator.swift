import Combine
import Foundation
import Observation
import SwiftData

/// One instance belongs to the app's shared database, not to a settings window.
@MainActor
@Observable
final class AutomaticBackupCoordinator {
    private(set) var entries: [LocalBackup] = []
    private(set) var isEnabled: Bool
    private(set) var isReady = false
    private(set) var isSaving = false
    private(set) var isRestoring = false
    private(set) var isPending: Bool
    private(set) var lastError: String?
    private(set) var restoreVersion = 0
    private(set) var scheduledAt: Date?

    private let files: AutomaticBackupStore
    private let defaults: UserDefaults
    private let key: String
    private let now: () -> Date
    @ObservationIgnored private var observation: AnyCancellable?
    @ObservationIgnored private var timer: Task<Void, Never>?
    @ObservationIgnored private var running: Task<Void, Never>?
    private var firstChange: Date?
    private var revision = 0

    init(
        container: ModelContainer,
        storeURL: URL,
        defaults: UserDefaults = .standard,
        now: @escaping () -> Date = Date.init,
        files: AutomaticBackupStore? = nil
    ) {
        let root = storeURL.deletingLastPathComponent()
            .appendingPathComponent("Automatic Backups", isDirectory: true)
            .appendingPathComponent(storeURL.lastPathComponent, isDirectory: true)
        self.files = files ?? AutomaticBackupStore(container: container, directory: root)
        self.now = now
        self.defaults = defaults
        let prefix = "backup." + storeURL.standardizedFileURL.path + "."
        key = prefix
        isEnabled = !defaults.bool(forKey: prefix + "disabled")
        isPending = defaults.bool(forKey: prefix + "pending")
        lastError = defaults.string(forKey: prefix + "error")
    }

    /// Subscribe after seed and legacy migration. Failed saves and read-only
    /// visits never post a committed change to the main context.
    func start(observing context: ModelContext) async {
        guard observation == nil else { return }
        observation = NotificationCenter.default.publisher(for: ModelContext.didSave, object: context)
            .sink { [weak self] note in
                let keys: [ModelContext.NotificationKey] = [
                    .insertedIdentifiers, .updatedIdentifiers, .deletedIdentifiers
                ]
                guard keys.contains(where: { key in
                    let value = note.userInfo?[key.rawValue] ?? note.userInfo?[key]
                    return (value as? [PersistentIdentifier])?.isEmpty == false
                }) else { return }
                self?.recordChange()
            }
        do { entries = try await files.list() }
        catch { report(error) }
        isReady = true
        if isEnabled && isPending { await backUpNow() }
    }

    func setEnabled(_ enabled: Bool) {
        guard isEnabled != enabled else { return }
        isEnabled = enabled
        defaults.set(!enabled, forKey: key + "disabled")
        if enabled { scheduleIfNeeded() }
        else { cancelTimer() }
    }

    private func recordChange() {
        revision += 1
        guard isEnabled || isSaving else { return }
        if !isPending {
            defaults.set(true, forKey: key + "pending")
            isPending = true
        }
        if firstChange == nil { firstChange = now() }
        scheduleIfNeeded()
    }

    private func cancelTimer() {
        timer?.cancel()
        timer = nil
        scheduledAt = nil
    }

    private func scheduleIfNeeded() {
        guard isEnabled, isReady, isPending, !isSaving, !isRestoring else { return }
        cancelTimer()
        let current = now()
        let deadline = min(current.addingTimeInterval(30), (firstChange ?? current).addingTimeInterval(120))
        scheduledAt = deadline
        let delay = max(0, deadline.timeIntervalSince(current))
        timer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, let self, self.isEnabled else { return }
            await self.backUpNow()
        }
    }

    func backUpNow() async {
        guard isReady, !isRestoring else { return }
        if let running {
            await running.value
            return
        }
        cancelTimer()
        isSaving = true
        firstChange = nil
        let requested = revision
        let date = now()
        let task = Task { [self] in
            do {
                if let saved = try await files.create(at: date, stillCurrent: { [weak self] in
                    await self?.canPublish(requested) == true
                }) {
                    entries = saved
                    if revision == requested {
                        isPending = false
                        defaults.removeObject(forKey: key + "pending")
                        lastError = nil
                        defaults.removeObject(forKey: key + "error")
                    }
                }
            } catch { report(error) }
            isSaving = false
            running = nil
            // A failed write stays pending for explicit retry or the next save.
            if revision != requested { scheduleIfNeeded() }
        }
        running = task
        await task.value
    }

    private func canPublish(_ requested: Int) -> Bool {
        revision == requested && !isRestoring
    }

    func data(for entry: LocalBackup) async throws -> Data {
        try await files.read(entry)
    }

    func beginRestore() async throws {
        guard !isRestoring else { throw KotobaBackupImportError.alreadyInProgress }
        isRestoring = true
        cancelTimer()
        await running?.value
    }

    func finishRestore(changed: Bool) {
        isRestoring = false
        if changed {
            restoreVersion += 1
            recordChange()
        } else {
            scheduleIfNeeded()
        }
    }

    private func report(_ error: Error) {
        lastError = error.localizedDescription
        defaults.set(lastError, forKey: key + "error")
    }
}
