import Foundation
import SwiftData
import XCTest
@testable import Kotoba

@MainActor
final class StudyCheckpointTests: XCTestCase {
    private struct Interrupted: Error {}
    private let now = Date(timeIntervalSinceReferenceDate: 803_347_199.345678)

    @MainActor
    private struct Library {
        let url: URL
        let bookID: UUID
        let container: ModelContainer
        let sessions: StudySessionCoordinator
        var context: ModelContext { container.mainContext }
        var file: URL { sessions.store.url }

        init(
            url: URL, bookID: UUID, beforeWrite: @escaping (StudyCheckpoint) throws -> Void = { _ in }
        ) throws {
            self.url = url
            self.bookID = bookID
            container = try KotobaStore.makeContainer(at: url)
            container.mainContext.autosaveEnabled = false
            sessions = StudySessionCoordinator(store: StudyCheckpointStore(storeURL: url, beforeWrite: beforeWrite))
            sessions.observe(container.mainContext)
        }

        func start(
            now: Date, rating: ((ModelContext) throws -> Void)? = nil,
            spelling: ((ModelContext) throws -> Void)? = nil
        ) -> StudySessionViewModel {
            let model = StudySessionViewModel(
                coordinator: sessions, saveRatingChanges: rating, saveSpellingResults: spelling
            )
            model.loadSession(
                context: context, wordBookID: bookID, now: now,
                studyGroupNewWordCount: 100, reviewGroupWordCount: 200, randomizesQueue: false
            )
            return model
        }

        func resume(skipping ids: Set<UUID> = []) throws -> StudySessionViewModel {
            let model = StudySessionViewModel(coordinator: sessions)
            let id = try XCTUnwrap(sessions.checkpoint?.id, sessions.warning ?? "Missing checkpoint")
            try model.resume(id: id, context: context, skipping: ids)
            return model
        }

        func reopened() throws -> Library {
            try Library(url: url, bookID: bookID)
        }

        func logs() throws -> [ReviewLog] { try context.fetch(FetchDescriptor<ReviewLog>()) }
    }

    private func library(
        count: Int = 1, state: LearningState = .new,
        beforeWrite: @escaping (StudyCheckpoint) throws -> Void = { _ in }
    ) throws -> Library {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("Kotoba-M2-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: root) }
        let book = WordBook(name: "N3")
        let db = try Library(url: root.appendingPathComponent("library.store"), bookID: book.id, beforeWrite: beforeWrite)
        db.context.insert(book)
        for index in 0..<count {
            let word = VocabularyWord(
                japanese: "春\(index)", kana: "はる", chineseMeaning: "春天\(index)", jlptLevel: "N3",
                createdAt: now.addingTimeInterval(Double(index)), wordBook: book
            )
            word.progress = LearningProgress(
                state: state, dueAt: now, intervalDays: state == .review ? 4 : 0, updatedAt: now, word: word
            )
            db.context.insert(word)
        }
        try db.context.save()
        return db
    }

    private func answer(_ model: SpellingSessionViewModel) throws {
        model.answer = try XCTUnwrap(model.currentQuestion?.expectedAnswer)
        XCTAssertTrue(model.submitAnswer())
        model.advance()
    }

    func testBeforeDatabaseSaveRestoresUnratedBackOfCardAndAllowsExplicitRating() throws {
        let db = try library()
        let model = db.start(now: now, rating: { _ in throw Interrupted() })
        model.showAnswer()
        model.submitRating(.good, context: db.context, now: now)
        XCTAssertTrue(model.hasRecoverableRatingSaveFailure)
        XCTAssertNotNil(db.sessions.checkpoint?.pending?.log)
        model.pause()
        let restart = try db.reopened()
        let resumed = try restart.resume()
        XCTAssertTrue(resumed.isAnswerVisible)
        XCTAssertNil(restart.sessions.checkpoint?.pending)
        XCTAssertEqual(try restart.logs().count, 0)
        resumed.submitRating(.hard, context: restart.context, now: now.addingTimeInterval(86_400))
        XCTAssertEqual(try restart.logs().first?.rating, .hard)
        XCTAssertEqual(try restart.logs().count, 1)
    }

    func testAfterDatabaseSaveAdvancesOnceAndRetainsOriginalLogAndCardOrderAcrossDays() throws {
        let db = try library(count: 2) { point in
            if point.index == 1 { throw Interrupted() }
        }
        let model = db.start(now: now)
        let order = try XCTUnwrap(model.session?.items.map(\.id))
        model.showAnswer()
        model.submitRating(.again, context: db.context, now: now)
        let id = try XCTUnwrap(db.sessions.checkpoint?.pending?.log?.id)
        XCTAssertNotNil(db.sessions.writeError)
        model.showAnswer()
        model.submitRating(.good, context: db.context)
        XCTAssertEqual(try db.logs().map(\.id), [id])
        // Simulate abrupt exit without a chance to flush the in-memory retry.
        db.sessions.store.release()
        let restart = try db.reopened()
        let resumed = try restart.resume()
        XCTAssertEqual(resumed.currentIndex, 1)
        XCTAssertEqual(resumed.session?.items.map(\.id), order + [order[0]])
        XCTAssertEqual(try restart.logs().first?.id, id)
        resumed.pause()
        let next = try restart.reopened()
        let second = try next.resume()
        XCTAssertEqual(second.currentIndex, 1)
        XCTAssertEqual(second.completedGroupWordCount, 1)
        second.showAnswer()
        let tomorrow = now.addingTimeInterval(86_400)
        second.submitRating(.good, context: next.context, now: tomorrow)
        second.submitRating(.good, context: next.context, now: tomorrow)
        XCTAssertEqual(try next.logs().map(\.reviewedAt).sorted(), [now, tomorrow])
        XCTAssertEqual(second.flowState, .flashcardRetry)
        second.showAnswer()
        second.submitRating(.again, context: next.context)
        second.pause()
        let third = try next.resume()
        XCTAssertEqual(third.cardRetryCount(for: order[0]), 1)
        XCTAssertEqual(third.currentIndex, 3)
        third.showAnswer()
        third.submitRating(.good, context: next.context)
        XCTAssertTrue(third.isSpellingActive)
        XCTAssertEqual(try next.logs().count, 2)
        XCTAssertEqual(try next.logs().first { $0.id == id }?.word?.progress?.reviewCount, 1)
    }

    func testRelearningAndInterruptedRetryMasteryUseProgressWithoutSecondLog() throws {
        let db = try library(state: .review) { if $0.finished { throw Interrupted() } }
        let model = db.start(now: now)
        model.showAnswer()
        model.submitRating(.again, context: db.context, now: now)
        XCTAssertEqual(model.currentWord?.progress?.state, .relearning)
        model.pause()
        let retry = try db.resume()
        retry.showAnswer()
        retry.submitRating(.easy, context: db.context, now: now.addingTimeInterval(10))
        XCTAssertNotNil(db.sessions.writeError)
        XCTAssertNil(db.sessions.checkpoint?.pending?.log)
        db.sessions.store.release()
        let restart = try db.reopened()
        let resumed = try restart.resume()
        XCTAssertEqual(resumed.summary?.lapseCount, 1)
        XCTAssertEqual(resumed.summary?.masteredCount, 1)
        XCTAssertEqual(resumed.summary?.wordResults.first?.cardRetryCount, 1)
        XCTAssertEqual(try restart.logs().count, 1)
        XCTAssertEqual(try restart.logs().first?.rating, .again)
        XCTAssertEqual(try restart.logs().first?.word?.progress?.state, .suspended)
        XCTAssertFalse(restart.sessions.hasGroup)
    }

    func testBothSpellingRoundsRestoreLockHintMistakesAndQueueButNeverDraft() throws {
        let db = try library(count: 2)
        let model = db.start(now: now)
        for _ in 0..<2 {
            model.showAnswer()
            model.submitRating(.good, context: db.context, now: now)
        }
        let spelling = try XCTUnwrap(model.spellingModel)
        let original = spelling.questions
        let readings = model.readingSpellingQuestions
        XCTAssertTrue(spelling.revealHint())
        spelling.answer = "未提交"
        let sequence = db.sessions.checkpoint?.sequence
        XCTAssertFalse(spelling.submitAnswer(isMarkedTextActive: true))
        XCTAssertEqual(db.sessions.checkpoint?.sequence, sequence)
        model.pause()
        let restart = try db.reopened()
        let resumed = try restart.resume()
        let first = try XCTUnwrap(resumed.spellingModel)
        XCTAssertEqual(first.questions, original)
        XCTAssertEqual(first.answer, "")
        XCTAssertTrue(first.isHintVisible)
        first.answer = "錯"
        XCTAssertTrue(first.submitAnswer())
        first.answer = original[0].expectedAnswer
        XCTAssertTrue(first.submitAnswer())
        resumed.pause()
        let retry = try restart.resume()
        let locked = try XCTUnwrap(retry.spellingModel)
        XCTAssertTrue(locked.isAnswerLocked)
        XCTAssertTrue(locked.currentCorrectAnswerWasRequeued)
        XCTAssertEqual(locked.questions, original + [original[0]])
        XCTAssertFalse(locked.submitAnswer())
        locked.advance()
        try answer(locked)
        try answer(locked)
        XCTAssertEqual(locked.questions, readings)
        XCTAssertEqual(locked.phase, .reading)
        locked.answer = readings[0].expectedAnswer
        XCTAssertTrue(locked.submitAnswer())
        retry.pause()
        let next = try restart.reopened()
        let final = try next.resume()
        let reading = try XCTUnwrap(final.spellingModel)
        XCTAssertEqual(final.flowState, .spellingReading)
        XCTAssertTrue(reading.isAnswerLocked)
        XCTAssertEqual(reading.answer, readings[0].expectedAnswer)
        XCTAssertEqual(reading.snapshot.remaining, 1)
        reading.advance()
        reading.answer = "ふゆ"
        XCTAssertTrue(reading.submitAnswer())
        try answer(reading)
        try answer(reading)
        XCTAssertEqual(final.summary?.expressionSpelling.usedHintCount, 1)
        XCTAssertEqual(final.summary?.expressionSpelling.retryCorrectCount, 1)
        XCTAssertEqual(final.summary?.readingSpelling.retryCorrectCount, 1)
        let logs = try next.logs()
        XCTAssertEqual(logs.count, 2)
        XCTAssertEqual(logs.reduce(0) { $0 + $1.spellingWrongCount }, 1)
        XCTAssertEqual(logs.reduce(0) { $0 + $1.readingWrongCount }, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: db.file.path))
    }

    func testSpellingWriteFailureAndInterruptedCompletionAreIdempotent() throws {
        for savesBeforeInterruption in [false, true] {
            let db = try library { if $0.finished && savesBeforeInterruption { throw Interrupted() } }
            let model = db.start(now: now, spelling: { context in
                if !savesBeforeInterruption { throw Interrupted() }
                try context.save()
            })
            model.showAnswer()
            model.submitRating(.good, context: db.context, now: now)
            let spelling = try XCTUnwrap(model.spellingModel)
            spelling.answer = "間違い"
            XCTAssertTrue(spelling.submitAnswer())
            try answer(spelling)
            try answer(spelling)
            try answer(spelling)
            XCTAssertEqual(model.hasRecoverableSpellingSaveFailure, !savesBeforeInterruption)
            XCTAssertEqual(try db.logs().first?.spellingWrongCount, savesBeforeInterruption ? 1 : 0)
            db.sessions.store.release()
            let restart = try db.reopened()
            let restored = try restart.resume()
            XCTAssertTrue(restored.hasRecoverableSpellingSaveFailure)
            restored.retrySavingSpelling(context: restart.context)
            restored.retrySavingSpelling(context: restart.context)
            XCTAssertEqual(restored.summary?.reviewedCount, 1)
            XCTAssertEqual(try restart.logs().count, 1)
            XCTAssertEqual(try restart.logs().first?.spellingWrongCount, 1)
            XCTAssertEqual(try restart.logs().first?.typedAnswer, "間違い")
            XCTAssertFalse(restart.sessions.hasGroup)
        }
    }

    func testOnlyOwningWindowCanMutateAndOldCallbacksCannotWriteAfterHandoff() throws {
        let db = try library(count: 2)
        let first = db.start(now: now)
        first.showAnswer()
        let id = try XCTUnwrap(db.sessions.checkpoint?.id)
        XCTAssertThrowsError(try db.resume())
        XCTAssertThrowsError(try db.sessions.discard(in: db.context))
        let other = StudyCheckpointStore(storeURL: db.url)
        XCTAssertThrowsError(try other.acquire())
        let stale = try XCTUnwrap(db.sessions.checkpoint)
        first.pause()
        try other.acquire()
        _ = try other.read()
        XCTAssertThrowsError(try other.write(stale))
        other.release()
        let second = try db.resume()
        first.submitRating(.easy, context: db.context)
        first.pause()
        XCTAssertTrue(try db.logs().isEmpty)
        XCTAssertEqual(db.sessions.owner, second.ownerID)
        second.submitRating(.good, context: db.context, now: now)
        XCTAssertEqual(try db.logs().count, 1)
        second.pause()
        try db.sessions.discard(in: db.context)
        XCTAssertFalse(db.sessions.hasGroup)
        XCTAssertEqual(try db.logs().count, 1)
        let third = db.start(now: now)
        XCTAssertEqual(third.session?.items.count, 1)
        XCTAssertNotEqual(db.sessions.checkpoint?.id, id)
    }

    func testInitialFlipAndIntentWriteFailuresNeverAuthorizeAnUnrecordedRating() throws {
        var unavailable = true
        let db = try library { _ in if unavailable { throw Interrupted() } }
        let model = db.start(now: now)
        XCTAssertNotNil(db.sessions.writeError)
        model.showAnswer()
        XCTAssertFalse(model.isAnswerVisible)
        unavailable = false
        model.retryCheckpoint(context: db.context)
        XCTAssertNil(db.sessions.writeError)
        unavailable = true
        model.showAnswer()
        model.submitRating(.good, context: db.context)
        XCTAssertTrue(try db.logs().isEmpty)
        model.pause()
        XCTAssertThrowsError(try db.resume())
        unavailable = false
        db.sessions.retryWrite(in: db.context)
        let next = try db.resume()
        XCTAssertTrue(next.isAnswerVisible)
        unavailable = true
        next.submitRating(.good, context: db.context, now: now)
        XCTAssertTrue(next.hasRecoverableRatingSaveFailure)
        XCTAssertTrue(try db.logs().isEmpty)
        XCTAssertEqual(next.currentWord?.progress?.reviewCount, 0)
        unavailable = false
        next.retrySavingRating(context: db.context)
        XCTAssertTrue(next.isSpellingActive)
        XCTAssertEqual(try db.logs().count, 1)
    }

    func testRatingFailureCanRetryWithSameLogIDOrReturnToCard() throws {
        let db = try library(count: 2)
        var failing = true
        let model = db.start(now: now, rating: { context in
            if failing { throw Interrupted() }
            try context.save()
        })
        model.showAnswer()
        model.submitRating(.good, context: db.context, now: now)
        let id = try XCTUnwrap(db.sessions.checkpoint?.pending?.log?.id)
        failing = false
        model.retrySavingRating(context: db.context)
        XCTAssertEqual(try db.logs().map(\.id), [id])
        failing = true
        model.showAnswer()
        model.submitRating(.easy, context: db.context, now: now)
        model.cancelRatingSaveFailure()
        XCTAssertNil(db.sessions.checkpoint?.pending)
        model.pause()
        let next = try db.resume()
        XCTAssertEqual(next.currentIndex, 1)
        XCTAssertTrue(next.isAnswerVisible)
        XCTAssertEqual(try db.logs().map(\.id), [id])
    }

    func testFavoriteAllowedWhileArchivedMovedDeletedAndChangedWordsNeedExplicitSkip() throws {
        let db = try library(count: 6)
        let model = db.start(now: now)
        let items = try XCTUnwrap(model.session?.items)
        model.toggleFavorite(context: db.context)
        XCTAssertFalse(db.sessions.isBlocked)
        model.showAnswer()
        model.submitRating(.good, context: db.context, now: now)
        let other = WordBook(name: "N2")
        db.context.insert(other)
        items[1].word.kana = "あき"
        items[2].word.isArchived = true
        items[3].word.wordBook = other
        db.context.delete(items[4].word)
        try db.context.save()
        let bad = Set(items[1...4].map(\.id))
        XCTAssertEqual(db.sessions.conflicts, bad)
        model.showAnswer()
        XCTAssertFalse(model.isAnswerVisible)
        model.pause()
        XCTAssertThrowsError(try db.resume())
        XCTAssertThrowsError(try db.resume(skipping: [items[1].id]))
        let resumed = try db.resume(skipping: bad)
        XCTAssertEqual(resumed.session?.items.map(\.id), [items[0].id, items[5].id])
        XCTAssertEqual(resumed.currentWord?.id, items[5].id)
        XCTAssertEqual(resumed.completedGroupWordCount, 1)
        XCTAssertEqual(try db.logs().count, 1)
        XCTAssertFalse(db.sessions.isBlocked)
    }

    func testSkippingSpellingConflictDropsRepeatsWithoutLosingOtherAnswers() throws {
        let db = try library(count: 3)
        let model = db.start(now: now)
        for _ in 0..<3 {
            model.showAnswer()
            model.submitRating(.good, context: db.context, now: now)
        }
        let spelling = try XCTUnwrap(model.spellingModel)
        try answer(spelling)
        let badID = try XCTUnwrap(spelling.currentQuestion?.wordID)
        XCTAssertTrue(spelling.revealHint())
        spelling.answer = try XCTUnwrap(spelling.currentQuestion?.expectedAnswer)
        XCTAssertTrue(spelling.submitAnswer())
        model.pause()
        let bad = try XCTUnwrap(model.spellingWords.first { $0.id == badID })
        bad.japanese = "秋"
        try db.context.save()
        let next = try db.resume(skipping: [badID])
        let clean = try XCTUnwrap(next.spellingModel)
        XCTAssertEqual(clean.questions.count, 2)
        XCTAssertEqual(clean.currentIndex, 1)
        XCTAssertFalse(clean.isHintVisible)
        XCTAssertFalse(clean.isAnswerLocked)
        XCTAssertEqual(clean.snapshot.remaining, 1)
        try answer(clean)
        XCTAssertEqual(clean.phase, .reading)
        XCTAssertEqual(clean.questions.count, 2)
        try answer(clean)
        try answer(clean)
        XCTAssertEqual(next.summary?.reviewedCount, 2)
        XCTAssertEqual(try db.logs().count, 3)
    }

    func testResetAndMissingBookNeverFallbackToOtherWords() throws {
        let db = try library(count: 2)
        let model = db.start(now: now)
        let word = try XCTUnwrap(model.currentWord)
        let book = try XCTUnwrap(word.wordBook)
        model.showAnswer()
        model.submitRating(.good, context: db.context, now: now)
        model.pause()
        try WordbookService().resetProgress(for: word, in: db.context)
        XCTAssertEqual(db.sessions.conflicts, [word.id])
        try WordBookService().resetLearningProgress(for: book, in: db.context, now: now.addingTimeInterval(60))
        XCTAssertEqual(db.sessions.conflicts.count, 2)
        try WordBookService().deleteWordBook(book, in: db.context)
        XCTAssertTrue(db.sessions.missingBook)
        XCTAssertThrowsError(try db.resume())
        let fresh = db.start(now: now)
        XCTAssertEqual(fresh.flowState, .error)
        XCTAssertTrue(db.sessions.hasGroup)
    }

    func testChangedLogAfterInterruptedSaveIsAConflictEvenAtSameTime() throws {
        let db = try library(count: 2) { if $0.index == 1 { throw Interrupted() } }
        let model = db.start(now: now)
        let word = try XCTUnwrap(model.currentWord)
        model.showAnswer()
        model.submitRating(.good, context: db.context, now: now)
        db.sessions.store.release()
        let log = try XCTUnwrap(db.logs().first)
        log.rating = .hard
        try db.context.save()
        let restarted = try db.reopened()
        XCTAssertEqual(restarted.sessions.conflicts, [word.id])
        XCTAssertThrowsError(try restarted.resume())
        let other = try restarted.resume(skipping: [word.id])
        XCTAssertEqual(other.completedGroupWordCount, 0)
        XCTAssertEqual(try restarted.logs().count, 1)
    }

    func testUnreadableAndFutureFilesStayQuarantinedUntilExplicitDiscard() throws {
        for future in [false, true] {
            let db = try library()
            let model = db.start(now: now)
            model.pause()
            var bytes = Data("truncated".utf8)
            if future {
                let file = try Data(contentsOf: db.file)
                var plist = try XCTUnwrap(PropertyListSerialization.propertyList(from: file, format: nil) as? [String: Any])
                plist["version"] = 999
                bytes = try PropertyListSerialization.data(fromPropertyList: plist, format: .binary, options: 0)
            }
            try bytes.write(to: db.file)
            db.sessions.refresh(in: db.context)
            XCTAssertTrue(db.sessions.quarantined)
            XCTAssertEqual(try Data(contentsOf: db.sessions.store.quarantineURL), bytes)
            XCTAssertEqual(db.start(now: now).flowState, .error)
            let reopened = try db.reopened()
            XCTAssertTrue(reopened.sessions.quarantined)
            try reopened.sessions.discard(in: reopened.context)
            XCTAssertFalse(FileManager.default.fileExists(atPath: reopened.sessions.store.quarantineURL.path))
            XCTAssertEqual(reopened.start(now: now).flowState, .flashcard)
        }
    }

    func testBackupCancelFailureAndOverwriteRecheckTheOriginalGroup() async throws {
        let db = try library(count: 2)
        let old = try KotobaBackupService().exportBackup(in: db.context)
        let model = db.start(now: now)
        let wordID = try XCTUnwrap(model.currentWord?.id)
        model.showAnswer()
        model.submitRating(.good, context: db.context, now: now)
        let saved = try Data(contentsOf: db.file)
        let importer = KotobaBackupImportCoordinator(modelContainer: db.container, beforeSave: { throw Interrupted() })
        let failed = SettingsViewModel(backupImporter: importer)
        try failed.stageBackupImport(data: old)
        failed.cancelBackupImport()
        XCTAssertEqual(try Data(contentsOf: db.file), saved)
        try failed.stageBackupImport(data: old)
        failed.backupImportStrategy = .overwriteByID
        failed.confirmBackupImport(context: db.context, sessions: db.sessions)
        try await waitForImport(failed)
        XCTAssertNotNil(failed.errorMessage)
        XCTAssertEqual(try Data(contentsOf: db.file), saved)
        XCTAssertFalse(db.sessions.isBlocked)
        try db.sessions.beginImport()
        model.showAnswer()
        XCTAssertFalse(model.isAnswerVisible)
        db.sessions.finishImport(changed: false, context: db.context)
        let restore = SettingsViewModel()
        try restore.stageBackupImport(data: old)
        restore.backupImportStrategy = .overwriteByID
        restore.confirmBackupImport(context: db.context, sessions: db.sessions)
        try await waitForImport(restore)
        XCTAssertNil(restore.errorMessage)
        XCTAssertTrue(db.sessions.conflicts.contains(wordID))
        XCTAssertEqual(try Data(contentsOf: db.file), saved)
        model.pause()
        XCTAssertThrowsError(try db.resume())
    }

    private func waitForImport(_ settings: SettingsViewModel) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while settings.isImportingBackup && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertFalse(settings.isImportingBackup)
    }

    func testTwelveOfTwentyReadingsRestoreEightRemainingAndExactlyTwentyFormalLogs() throws {
        let db = try library(count: 20, state: .review)
        let model = db.start(now: now)
        for _ in 0..<20 {
            model.showAnswer()
            model.submitRating(.good, context: db.context, now: now)
        }
        let ids = Set(try db.logs().map(\.id))
        XCTAssertEqual(ids.count, 20)
        let spelling = try XCTUnwrap(model.spellingModel)
        for _ in 0..<20 { try answer(spelling) }
        XCTAssertEqual(spelling.phase, .reading)
        for _ in 0..<12 { try answer(spelling) }
        let remaining = Array(spelling.questions.suffix(8))
        model.pause()
        let restarted = try db.reopened()
        XCTAssertEqual(restarted.sessions.checkpoint?.status, "假名拼写 · 还剩 8 题")
        let next = try restarted.resume()
        let readings = try XCTUnwrap(next.spellingModel)
        for expected in remaining {
            XCTAssertEqual(readings.currentQuestion, expected)
            try answer(readings)
        }
        XCTAssertEqual(next.summary?.reviewWordCount, 20)
        XCTAssertEqual(next.summary?.readingSpelling.firstAttemptCorrectCount, 20)
        XCTAssertEqual(Set(try restarted.logs().map(\.id)), ids)
        XCTAssertFalse(restarted.sessions.hasGroup)
    }

    func testPostCommitErrorDoesNotRepeatRatingOrReschedule() throws {
        let db = try library(state: .relearning)
        let model = db.start(now: now, rating: { context in
            try context.save()
            throw Interrupted()
        })
        model.showAnswer()
        model.submitRating(.hard, context: db.context, now: now)
        model.retrySavingRating(context: db.context)
        XCTAssertFalse(model.hasRecoverableRatingSaveFailure)
        XCTAssertTrue(model.isSpellingActive)
        XCTAssertEqual(model.completedGroupWordCount, 1)
        let logs = try db.logs()
        XCTAssertEqual(logs.count, 1)
        XCTAssertEqual(logs.first?.word?.progress?.reviewCount, 1)
        XCTAssertEqual(logs.first?.word?.progress?.intervalDays, 1)
    }
}
