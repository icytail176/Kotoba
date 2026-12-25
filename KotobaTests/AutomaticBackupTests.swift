import Foundation
import SwiftData
import XCTest
@testable import Kotoba

@MainActor
final class AutomaticBackupTests: XCTestCase {
    @MainActor
    private final class Fixture {
        let root: URL
        let url: URL
        let directory: URL
        let container: ModelContainer
        let suite = "Kotoba.AutomaticBackupTests." + UUID().uuidString
        let defaults: UserDefaults
        var date = Date(timeIntervalSinceReferenceDate: 800_000_000)
        let files: AutomaticBackupStore
        var context: ModelContext { container.mainContext }

        init() throws {
            root = FileManager.default.temporaryDirectory.appendingPathComponent("Backup-" + UUID().uuidString)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            url = root.appendingPathComponent("test.store")
            directory = root.appendingPathComponent("Automatic Backups/test.store", isDirectory: true)
            container = try KotobaStore.makeContainer(at: url)
            defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = .gmt
            files = AutomaticBackupStore(container: container, directory: directory, calendar: calendar)
            context.autosaveEnabled = false
        }

        func coordinator(using service: AutomaticBackupStore? = nil) -> AutomaticBackupCoordinator {
            AutomaticBackupCoordinator(
                container: container, storeURL: url, defaults: defaults, now: { self.date }, files: service ?? files
            )
        }

        @discardableResult
        func addWord() throws -> VocabularyWord {
            let book = WordBook(name: "测试")
            let word = VocabularyWord(
                japanese: "春", kana: "はる", chineseMeaning: "春天", jlptLevel: "N5", wordBook: book
            )
            word.progress = LearningProgress(dueAt: date, word: word)
            context.insert(book)
            context.insert(word)
            try context.save()
            return word
        }
    }

    private func fixture() throws -> Fixture {
        let fixture = try Fixture()
        let url = fixture.root
        let suite = fixture.suite
        addTeardownBlock {
            UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
            try FileManager.default.removeItem(at: url)
        }
        return fixture
    }

    func testOnlyCommittedChangesScheduleWithQuietPeriodAndUpperBound() async throws {
        let f = try fixture()
        let word = try f.addWord()
        let backups = f.coordinator()
        await backups.start(observing: f.context)
        XCTAssertTrue(backups.isEnabled)
        XCTAssertFalse(backups.isPending)
        word.isFavorite = true
        f.context.rollback()
        XCTAssertNil(backups.scheduledAt)
        let start = f.date
        for offset in [0, 22, 45, 68, 89, 109] {
            f.date = start.addingTimeInterval(Double(offset))
            word.isFavorite.toggle()
            try f.context.save()
            XCTAssertEqual(backups.scheduledAt, start.addingTimeInterval(Double(min(120, offset + 30))))
        }
        await backups.backUpNow()
        XCTAssertNil(backups.lastError)
        XCTAssertFalse(backups.isPending)
        XCTAssertNil(backups.scheduledAt)
        XCTAssertEqual(backups.entries.first?.wordCount, 1)
    }

    func testElapsedDeadlineRunsWithoutManualRequestAndTracksDeletion() async throws {
        let f = try fixture()
        let backups = f.coordinator()
        await backups.start(observing: f.context)
        let word = try f.addWord()
        f.date = f.date.addingTimeInterval(121)
        word.isFavorite = true
        try f.context.save()
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while backups.isPending && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTAssertEqual(backups.entries.count, 1)
        XCTAssertFalse(backups.isPending)
        let saved = try XCTUnwrap(backups.entries.first)
        let data = try await backups.data(for: saved)
        XCTAssertEqual(try KotobaBackupService().decodeBackup(from: data).vocabularyWords.first?.isFavorite, true)
        f.context.delete(word)
        try f.context.save()
        XCTAssertTrue(backups.isPending)
    }

    func testBuiltInBooksCanBeBackedUpWhileRatingANewWord() async throws {
        let f = try fixture()
        try BuiltInWordBookService(userDefaults: f.defaults).loadIfNeeded(in: f.context, now: f.date)
        let backups = f.coordinator()
        await backups.start(observing: f.context)
        XCTAssertFalse(backups.isPending)
        let book = try XCTUnwrap(f.context.fetch(FetchDescriptor<WordBook>()).first)
        let sessions = StudySessionCoordinator(store: StudyCheckpointStore(storeURL: f.url))
        sessions.observe(f.context)
        let session = StudySessionViewModel(coordinator: sessions)
        session.loadSession(context: f.context, wordBookID: book.id, now: f.date)

        let first = Task { await backups.backUpNow() }
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while !backups.isSaving && ContinuousClock.now < deadline { await Task.yield() }
        // Give the worker time to begin reading the separate disk context.
        try await Task.sleep(for: .milliseconds(20))
        var times: [Duration] = []
        for index in 1...5 {
            session.showAnswer()
            XCTAssertTrue(backups.isSaving)
            let start = ContinuousClock.now
            session.submitRating(.good, context: f.context, now: f.date)
            times.append(start.duration(to: .now))
            XCTAssertEqual(session.completedGroupWordCount, index)
            await Task.yield()
        }
        times.sort()
        session.pause()
        await first.value
        XCTAssertTrue(backups.isPending)
        XCTAssertNotNil(backups.scheduledAt)
        let retry = ContinuousClock.now
        await backups.backUpNow()
        print("M5 backup 10609 words \(retry.duration(to: .now)), rating median \(times[2]), max \(times[4])")
        XCTAssertNil(backups.lastError)
        XCTAssertFalse(backups.isPending)
        let entry = try XCTUnwrap(backups.entries.first)
        XCTAssertEqual(entry.wordCount, 10_609)
        XCTAssertEqual(entry.bookCount, 5)
        XCTAssertEqual(entry.logCount, 5)
        let bytes = try await backups.data(for: entry)
        let restored = try KotobaBackupService().decodeBackup(from: bytes)
        XCTAssertEqual(restored.learningProgress.count, 10_609)
        XCTAssertEqual(Set(restored.reviewLogs.map(\.id)).count, 5)
        XCTAssertTrue(restored.reviewLogs.allSatisfy { $0.rating == .good })
    }

    func testRestoreToEmptyStoreContainsOnlyCommittedStateAndLinkedHistory() async throws {
        let f = try fixture()
        let backups = f.coordinator()
        await backups.start(observing: f.context)
        let word = try f.addWord()
        let session = StudySessionViewModel()
        session.loadSession(context: f.context, wordBookID: word.wordBook?.id, now: f.date)
        session.showAnswer()
        session.submitRating(.good, context: f.context, now: f.date)
        word.chineseMeaning = "尚未保存"
        await backups.backUpNow()
        let entry = try XCTUnwrap(backups.entries.first)
        let data = try await backups.data(for: entry)
        let target = try KotobaStore.makeContainer(at: f.root.appendingPathComponent("restored.store"))
        let importer = KotobaBackupImportCoordinator(modelContainer: target)
        let result = try await importer.importBackup(from: data, strategy: .merge)
        XCTAssertEqual(result.insertedWordCount, 1)
        let fresh = ModelContext(target)
        let restored = try XCTUnwrap(fresh.fetch(FetchDescriptor<VocabularyWord>()).first)
        XCTAssertEqual(restored.chineseMeaning, "春天")
        XCTAssertEqual(restored.id, word.id)
        XCTAssertEqual(restored.progress?.reviewCount, 1)
        XCTAssertEqual(restored.wordBook?.id, word.wordBook?.id)
        XCTAssertEqual(restored.reviewLogs.map(\.id), word.reviewLogs.map(\.id))
        XCTAssertEqual(restored.reviewLogs.count, 1)
    }

    func testRotationUsesSevenDistinctLocalDatesAndLeavesManualFilesAlone() async throws {
        let f = try fixture()
        let backups = f.coordinator()
        await backups.start(observing: f.context)
        let firstWord = try f.addWord()
        await backups.backUpNow()
        let first = try XCTUnwrap(backups.entries.first)
        let manual = f.directory.appendingPathComponent("manual.json")
        let manualData = Data("private file".utf8)
        try manualData.write(to: manual)
        firstWord.isFavorite = true
        try f.context.save()
        await backups.backUpNow()
        XCTAssertEqual(backups.entries.count, 1)
        XCTAssertNotEqual(backups.entries.first?.id, first.id)
        let latest = try XCTUnwrap(backups.entries.first)
        let data = try await backups.data(for: latest)
        XCTAssertEqual(try KotobaBackupService().decodeBackup(from: data).vocabularyWords.first?.isFavorite, true)
        for day in [1, 2, 5, 6, 7, 8, 9] {
            f.date = first.date.addingTimeInterval(Double(day) * 86_400)
            await backups.backUpNow()
        }
        XCTAssertEqual(backups.entries.count, 7)
        XCTAssertEqual(Set(backups.entries.map(\.day)).count, 7)
        XCTAssertFalse(backups.entries.contains(latest))
        XCTAssertEqual(try Data(contentsOf: manual), manualData)
        let names = try FileManager.default.contentsOfDirectory(atPath: f.directory.path)
        let expected = backups.entries.map { $0.id.uuidString + ".json" } + ["manual.json", "index.json"]
        XCTAssertEqual(Set(names), Set(expected))
    }

    func testDiskFullAndTruncatedWriteKeepPreviousBackupRestorable() async throws {
        let f = try fixture()
        try f.addWord()
        let initial = try await f.files.create(at: f.date, stillCurrent: { true })
        let good = try XCTUnwrap(initial?.first)
        let original = try await f.files.read(good)
        for diskFull in [true, false] {
            let broken = AutomaticBackupStore(container: f.container, directory: f.directory) { bytes, url in
                try bytes.prefix(18).write(to: url)
                if diskFull { throw CocoaError(.fileWriteOutOfSpace) }
            }
            let backups = f.coordinator(using: broken)
            await backups.start(observing: f.context)
            await backups.backUpNow()
            XCTAssertNotNil(backups.lastError)
            XCTAssertEqual(backups.entries, [good])
            let reloaded = try await f.files.read(good)
            XCTAssertEqual(reloaded, original)
            let empty = try makeInMemoryTestContainer()
            let result = try KotobaBackupService().importBackup(from: reloaded, strategy: .merge, in: empty.mainContext)
            XCTAssertEqual(result.insertedWordCount, 1)
        }
        let retry = f.coordinator()
        await retry.start(observing: f.context)
        XCTAssertNotNil(retry.lastError)
        await retry.backUpNow()
        XCTAssertNil(retry.lastError)
        XCTAssertNotEqual(retry.entries.first?.id, good.id)
    }

    func testModifiedFilesAreNeitherRestoredNorDeletedDuringRotation() async throws {
        let f = try fixture()
        let backups = f.coordinator()
        await backups.start(observing: f.context)
        try f.addWord()
        await backups.backUpNow()
        let entry = try XCTUnwrap(backups.entries.first)
        let file = f.directory.appendingPathComponent(entry.id.uuidString + ".json")
        let changed = Data(repeating: 65, count: entry.byteCount)
        try changed.write(to: file)
        let model = SettingsViewModel()
        await model.prepareLocalBackup(entry, from: backups, action: .restore)
        XCTAssertNotNil(model.errorMessage)
        XCTAssertFalse(model.isBackupImportConfirmationPresented)
        await backups.backUpNow()
        XCTAssertEqual(try Data(contentsOf: file), changed)
        XCTAssertNotEqual(backups.entries.first?.id, entry.id)
    }

    func testOrphanProgressCannotReplaceValidBackupOrProduceRawCopy() async throws {
        let f = try fixture()
        let backups = f.coordinator()
        await backups.start(observing: f.context)
        try f.addWord()
        await backups.backUpNow()
        let valid = try XCTUnwrap(backups.entries.first)
        f.context.insert(LearningProgress(reviewCount: 3))
        try f.context.save()
        await backups.backUpNow()
        XCTAssertTrue(backups.isPending)
        XCTAssertTrue(backups.lastError?.contains("学习进度") == true)
        XCTAssertEqual(backups.entries, [valid])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: f.directory.path).count, 2)
        XCTAssertEqual(try f.context.fetchCount(FetchDescriptor<LearningProgress>()), 2)
    }

    func testDisableAndReopenPreserveFilesAndCatchUpWithPendingChanges() async throws {
        let f = try fixture()
        do {
            let first = f.coordinator()
            await first.start(observing: f.context)
            let word = try f.addWord()
            await first.backUpNow()
            first.setEnabled(false)
            word.isFavorite = true
            try f.context.save()
            XCTAssertFalse(first.isPending)
            XCTAssertNil(first.scheduledAt)
        }
        do {
            let second = f.coordinator()
            await second.start(observing: f.context)
            XCTAssertFalse(second.isEnabled)
            XCTAssertEqual(second.entries.count, 1)
            second.setEnabled(true)
            try f.addWord()
            XCTAssertTrue(second.isPending)
        }
        f.date = f.date.addingTimeInterval(86_400)
        let afterRestart = f.coordinator()
        await afterRestart.start(observing: f.context)
        XCTAssertEqual(afterRestart.entries.map(\.wordCount), [2, 1])
        XCTAssertFalse(afterRestart.isPending)
        XCTAssertNil(afterRestart.lastError)
    }

    func testChangeDuringSnapshotDiscardsStaleCandidate() async throws {
        let f = try fixture()
        try f.addWord()
        let backups = f.coordinator()
        await backups.start(observing: f.context)
        await backups.backUpNow()
        let first = backups.entries
        let result = try await f.files.create(at: f.date) {
            await MainActor.run {
                do { try f.addWord() }
                catch { XCTFail(error.localizedDescription) }
                return !backups.isPending
            }
        }
        XCTAssertNil(result)
        XCTAssertTrue(backups.isPending)
        let stillValid = try await f.files.list()
        XCTAssertEqual(stillValid, first)
        await backups.backUpNow()
        XCTAssertFalse(backups.isPending)
        XCTAssertNotEqual(backups.entries, first)
    }

    func testImportPausesScheduledWorkAndRejectsOtherWindows() async throws {
        let f = try fixture()
        let backups = f.coordinator()
        await backups.start(observing: f.context)
        try f.addWord()
        try await backups.beginRestore()
        XCTAssertNil(backups.scheduledAt)
        await backups.backUpNow()
        XCTAssertTrue(backups.entries.isEmpty)
        do {
            try await backups.beginRestore()
            XCTFail("A second import must wait")
        } catch KotobaBackupImportError.alreadyInProgress {}
        backups.finishRestore(changed: false)
        XCTAssertNotNil(backups.scheduledAt)
        XCTAssertEqual(backups.restoreVersion, 0)
    }

    func testSettingsExportCancelAndConfirmedRestoreUseSelectedBytes() async throws {
        let f = try fixture()
        let backups = f.coordinator()
        await backups.start(observing: f.context)
        let word = try f.addWord()
        await backups.backUpNow()
        let saved = try XCTUnwrap(backups.entries.first)
        let bytes = try await backups.data(for: saved)
        let model = SettingsViewModel()
        await model.prepareLocalBackup(saved, from: backups, action: .export)
        XCTAssertEqual(model.backupDocument?.data, bytes)
        XCTAssertTrue(model.defaultBackupFileName.contains(saved.day))
        model.handleBackupExportCompletion(.success(f.root))
        model.isBackupExporterPresented = false

        word.chineseMeaning = "已编辑"
        try f.context.save()
        await model.prepareLocalBackup(saved, from: backups, action: .restore)
        XCTAssertTrue(model.isBackupImportConfirmationPresented)
        XCTAssertTrue(model.backupImportSummary?.contains("1 个词条") == true)
        model.cancelBackupImport()
        XCTAssertEqual(word.chineseMeaning, "已编辑")
        XCTAssertEqual(backups.restoreVersion, 0)
        await model.prepareLocalBackup(saved, from: backups, action: .restore)
        model.backupImportStrategy = .overwriteByID
        model.confirmBackupImport(context: f.context, automaticBackups: backups)
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while model.isImportingBackup && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertFalse(model.isImportingBackup)
        XCTAssertNil(model.errorMessage)
        XCTAssertFalse(backups.isRestoring)
        XCTAssertEqual(backups.restoreVersion, 1)
        XCTAssertTrue(backups.isPending)
        let fresh = ModelContext(f.container)
        XCTAssertEqual(try fresh.fetch(FetchDescriptor<VocabularyWord>()).first?.chineseMeaning, "春天")
    }
}
