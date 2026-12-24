import Darwin
import Foundation
import SwiftData
import XCTest
@testable import Kotoba

/// M0 feasibility checks. Only the test target writes these single-card receipts.
/// Reopening the disk store discards the view model and its in-memory progress.
@MainActor
final class StudyRecoveryProbeTests: XCTestCase {
    private enum Stop { case beforeSave, afterSave, afterAdvance }
    private enum Decision { case askAgain, advanceOnce, alreadyAdvanced, conflict }
    private struct Interrupted: Error {}

    private struct Receipt: Codable {
        let wordID: UUID
        let logID: UUID
        let rating: ReviewRating
        let reviewedAt: Date
        var advanced = false
    }

    private let now = Date(timeIntervalSinceReferenceDate: 800_000_000)

    #if DEBUG
    func testDevelopmentAppHasSeparatePreferencesAndDefaultStore() {
        XCTAssertEqual(Bundle.main.bundleIdentifier, "com.fumi.Kotoba.dev")
        guard ProcessInfo.processInfo.environment["KOTOBA_STORE_URL_OVERRIDE"] == nil else { return }
        let directory = KotobaStore.defaultStoreURL.deletingLastPathComponent()
        XCTAssertEqual(directory.deletingLastPathComponent().lastPathComponent, "Kotoba Dev")
        XCTAssertEqual(KotobaStore.backupRootURL.deletingLastPathComponent(), directory)
    }
    #endif

    func testInterruptedBeforeSaveReturnsToUnratedCard() throws {
        let store = try makeStore()
        try rate(in: store, stop: .beforeSave)
        try checkPersistedRating(in: store, count: 0)
        XCTAssertEqual(try reconcile(store), .askAgain)
        // Only a new explicit rating should change the database.
        try checkPersistedRating(in: store, count: 0)
        try rate(in: store, stop: .afterAdvance)
        XCTAssertEqual(try reconcile(store), .alreadyAdvanced)
        try checkPersistedRating(in: store, count: 1)
    }

    func testInterruptedAfterSaveAdvancesOnceWithoutResubmittingRating() throws {
        let store = try makeStore()
        try rate(in: store, stop: .afterSave)
        XCTAssertEqual(try reconcile(store), .advanceOnce)
        XCTAssertEqual(try reconcile(store), .alreadyAdvanced)
        try checkPersistedRating(in: store, count: 1)
    }

    func testInterruptedAfterAdvanceDoesNotAdvanceTwice() throws {
        let store = try makeStore()
        try rate(in: store, stop: .afterAdvance)
        XCTAssertEqual(try reconcile(store), .alreadyAdvanced)
        try checkPersistedRating(in: store, count: 1)
    }

    func testReceiptFromDifferentRatingCannotAdvanceTheGroup() throws {
        let store = try makeStore()
        try rate(in: store, stop: .afterSave)
        let saved = try readReceipt(store)
        let mismatch = Receipt(wordID: saved.wordID, logID: saved.logID, rating: .again, reviewedAt: now)
        try write(mismatch, to: store)
        XCTAssertEqual(try reconcile(store), .conflict)
        XCTAssertFalse(try readReceipt(store).advanced)
        try checkPersistedRating(in: store, count: 1)
    }

    func testSecondWindowCannotWriteUntilFirstReleasesTheSameStore() throws {
        let store = try makeStore()
        let other = try makeStore()
        let first = try withWriter(for: store) {
            let second = try withWriter(for: store) { XCTFail("Overlapping writer entered") }
            XCTAssertFalse(second)
            XCTAssertTrue(try withWriter(for: other) { try self.rate(in: other, stop: .afterAdvance) })
            try rate(in: store, stop: .afterSave)
        }
        XCTAssertTrue(first)
        XCTAssertTrue(try withWriter(for: store) {
            XCTAssertEqual(try self.reconcile(store), .advanceOnce)
        })
        try checkPersistedRating(in: store, count: 1)
        try checkPersistedRating(in: other, count: 1)
    }

    private func makeStore() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("KotobaProbe-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("study.store")
        let container = try KotobaStore.makeContainer(at: url)
        let book = WordBook(name: "N3")
        let word = VocabularyWord(
            japanese: "雰囲気", kana: "ふんいき", chineseMeaning: "气氛", jlptLevel: "N3", wordBook: book
        )
        word.progress = LearningProgress(state: .new, dueAt: now, word: word)
        container.mainContext.insert(book)
        container.mainContext.insert(word)
        try container.mainContext.save()
        return url
    }

    private func rate(in store: URL, stop: Stop) throws {
        let container = try KotobaStore.makeContainer(at: store)
        let context = container.mainContext
        context.autosaveEnabled = false
        let word = try XCTUnwrap(context.fetch(FetchDescriptor<VocabularyWord>()).first)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        let model = StudySessionViewModel(
            queueService: StudyQueueService(calendar: calendar),
            scheduler: DefaultReviewScheduler(calendar: calendar),
            saveRatingChanges: { context in
                // Observe the real log ID before the atomic progress + log save.
                let log = try XCTUnwrap(context.insertedModelsArray.compactMap { $0 as? ReviewLog }.first)
                let pending = Receipt(
                    wordID: word.id, logID: log.id, rating: log.rating, reviewedAt: log.reviewedAt
                )
                try self.write(pending, to: store)
                if stop == .beforeSave { throw Interrupted() }
                try context.save()
            }
        )
        model.loadSession(context: context, wordBookID: word.wordBook?.id, now: now)
        model.showAnswer()
        model.submitRating(.good, context: context, now: now)
        XCTAssertEqual(model.hasRecoverableRatingSaveFailure, stop == .beforeSave)
        XCTAssertEqual(model.completedGroupWordCount, stop == .beforeSave ? 0 : 1)
        if stop == .afterAdvance {
            var receipt = try readReceipt(store)
            receipt.advanced = true
            try write(receipt, to: store)
        }
    }

    private func reconcile(_ store: URL) throws -> Decision {
        var receipt = try readReceipt(store)
        let container = try KotobaStore.makeContainer(at: store)
        let context = container.mainContext
        let wordID = receipt.wordID
        let logID = receipt.logID
        let words = try context.fetch(FetchDescriptor<VocabularyWord>(predicate: #Predicate { $0.id == wordID }))
        guard let progress = words.first?.progress else { return .conflict }
        let logs = try context.fetch(FetchDescriptor<ReviewLog>(predicate: #Predicate { $0.id == logID }))
        guard let log = logs.first else {
            // The fixture always starts as a new word without earlier reviews.
            return !receipt.advanced && progress.state == .new && progress.reviewCount == 0 ? .askAgain : .conflict
        }
        guard log.word?.id == wordID, log.rating == receipt.rating, log.reviewedAt == receipt.reviewedAt,
              progress.state == log.nextState, progress.dueAt == log.scheduledDueAt,
              progress.reviewCount == 1 else { return .conflict }
        guard !receipt.advanced else { return .alreadyAdvanced }
        receipt.advanced = true
        try write(receipt, to: store)
        return .advanceOnce
    }

    private func checkPersistedRating(in store: URL, count: Int) throws {
        let container = try KotobaStore.makeContainer(at: store)
        let context = container.mainContext
        let word = try XCTUnwrap(context.fetch(FetchDescriptor<VocabularyWord>()).first)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<ReviewLog>()), count)
        XCTAssertEqual(word.reviewLogs.count, count)
        XCTAssertEqual(word.progress?.reviewCount, count)
        XCTAssertEqual(word.progress?.state, count == 0 ? .new : .review)
        XCTAssertEqual(word.progress?.intervalDays, count == 0 ? 0 : 2)
    }

    private func readReceipt(_ store: URL) throws -> Receipt {
        try JSONDecoder().decode(Receipt.self, from: Data(contentsOf: store.appendingPathExtension("json")))
    }

    private func write(_ receipt: Receipt, to store: URL) throws {
        try JSONEncoder().encode(receipt).write(to: store.appendingPathExtension("json"), options: .atomic)
    }

    private func withWriter(for store: URL, perform: () throws -> Void) throws -> Bool {
        // Lock a separate file. Atomic replacement changes the receipt's inode.
        let path = store.appendingPathExtension("session-lock").path
        let fd = Darwin.open(path, O_RDWR | O_CREAT | O_EXLOCK | O_NONBLOCK, mode_t(0o600))
        guard fd >= 0 else {
            let code = errno
            if code == EWOULDBLOCK { return false }
            throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
        }
        defer { _ = Darwin.close(fd) }
        try perform()
        return true
    }
}
