import Foundation
import SwiftData
import XCTest
@testable import Kotoba

@MainActor
final class MistakePracticeTests: XCTestCase {
    private let service = MistakePracticeService()
    private let now = Date(timeIntervalSinceReferenceDate: 810_010_000)

    private func word(
        _ book: WordBook, expression: String = "雰囲気", reading: String = "ふんいき",
        state: LearningState = .review
    ) -> VocabularyWord {
        let word = VocabularyWord(
            japanese: expression, kana: reading, chineseMeaning: "气氛", jlptLevel: "N3",
            exampleJapanese: "静かな雰囲気。", exampleChinese: "安静的气氛。", wordBook: book
        )
        word.progress = LearningProgress(state: state, dueAt: now, updatedAt: now, word: word)
        return word
    }

    private func log(
        _ word: VocabularyWord?, at date: Date? = nil, rating: ReviewRating = .good,
        errors: [ReviewErrorType] = [], spelling: Int = 0, reading: Int = 0
    ) -> ReviewLog {
        ReviewLog(
            reviewedAt: date ?? now, rating: rating, previousState: .review, nextState: .review,
            previousIntervalDays: 1, nextIntervalDays: 2, scheduledDueAt: now.addingTimeInterval(172_800),
            errorTypes: errors, readingWrongCount: reading, spellingWrongCount: spelling, word: word
        )
    }

    func testThreeDirectionsAndDuplicateLogsContributeOneWordAndOneRecord() throws {
        let book = WordBook(name: "N3")
        let item = word(book)
        let review = log(item, rating: .again, errors: [.meaning, .reading, .spelling], spelling: 4, reading: 2)
        let entries = service.entries(logs: [review, review])
        let entry = try XCTUnwrap(entries.first)
        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entry.total.count, 1)
        for direction in PracticeDirection.allCases {
            XCTAssertEqual(entry.mistakes[direction]?.count, 1)
            XCTAssertEqual(service.questions(from: entries, direction: direction).map(\.id), [item.id])
        }
        XCTAssertEqual(entry.preferredDirection, .reading)
        XCTAssertEqual(service.questions(from: entries).first?.spelling?.expectedAnswer, "ふんいき")
        XCTAssertEqual(entry.spellingQuestion?.contextText, "静かな＿＿＿＿。")
    }

    func testMostRecentDirectionOverridesFrequencyAndSameDatePrioritizesSpellingOverMeaning() {
        let book = WordBook(name: "N3")
        let item = word(book)
        var records = [
            log(item, at: now.addingTimeInterval(-2), reading: 2),
            log(item, at: now.addingTimeInterval(-1), reading: 3),
            log(item, errors: [.meaning, .spelling])
        ]
        XCTAssertEqual(service.entries(logs: records).first?.preferredDirection, .spelling)
        records.append(log(item, at: now.addingTimeInterval(1), rating: .again))
        let entry = service.entries(logs: records.reversed()).first
        XCTAssertEqual(entry?.preferredDirection, .meaning)
        XCTAssertEqual(entry?.mistakes[.reading]?.count, 2)
        XCTAssertEqual(entry?.total.count, 4)
    }

    func testRankingUsesPerCategoryRecordCountThenRecencyThenWordID() {
        let book = WordBook(name: "N3")
        let items = (0..<4).map { word(book, expression: "春\($0)") }
        let a = items[0], b = items[1], c = items[2], d = items[3]
        let old = now.addingTimeInterval(-100)
        let records = [
            log(a, at: old, spelling: 1), log(a, at: old, spelling: 1),
            log(b, spelling: 10), log(c, spelling: 3), log(d, at: old, spelling: 1),
            log(d, reading: 1), log(d, reading: 1)
        ]
        let tied: [UUID] = [b.id, c.id].sorted { $0.uuidString < $1.uuidString }
        let expected: [UUID] = [a.id, tied[0], tied[1], d.id]
        for logs in [records, Array(records.reversed())] {
            let entries = service.entries(logs: logs)
            XCTAssertEqual(service.questions(from: entries, direction: .spelling).map(\.id), expected)
            XCTAssertEqual(service.questions(from: entries, direction: .reading).map(\.id), [d.id])
            XCTAssertEqual(entries.first?.id, d.id)
        }
    }

    func testLegacyDiagnosticsNeverInferAMistakeFromQuestionMetadataAlone() {
        let book = WordBook(name: "N3")
        let item = word(book)
        let legacy = log(item, rating: .hard)
        legacy.questionDirectionRawValue = SpellingQuestionDirection.expressionToReading.rawValue
        legacy.typedAnswer = "ふいんき"
        legacy.expectedAnswer = "ふんいき"
        legacy.repeatedWrongCount = 2
        XCTAssertTrue(service.entries(logs: [legacy, log(item)]).isEmpty)
        XCTAssertEqual(service.entries(logs: [log(item, errors: [.meaning])]).first?.preferredDirection, .meaning)
        XCTAssertEqual(service.entries(logs: [log(item, errors: [.spelling])]).first?.preferredDirection, .spelling)
        XCTAssertEqual(service.entries(logs: [log(item, errors: [.reading])]).first?.preferredDirection, .reading)
        XCTAssertEqual(service.entries(logs: [log(item, rating: .again)]).first?.mistakes.count, 1)
    }

    func testExcludesArchivedOrphanNewMasteredAndIneligibleReadings() {
        let book = WordBook(name: "N3")
        let archived = word(book)
        archived.isArchived = true
        let noProgress = word(book)
        noProgress.progress = nil
        let orphan = word(book)
        orphan.wordBook = nil
        let kana = word(book, expression: "ゆっくり", reading: "ゆっくり")
        let logs = [
            log(archived, spelling: 1), log(noProgress, rating: .again), log(orphan, rating: .again),
            log(nil, rating: .again), log(word(book, state: .new), rating: .again),
            log(word(book, state: .suspended), rating: .again), log(kana, reading: 1)
        ]
        XCTAssertTrue(service.entries(logs: logs).isEmpty)
        let eligible = service.entries(logs: logs + [log(kana, spelling: 1)])
        XCTAssertEqual(eligible.first?.preferredDirection, .spelling)
        XCTAssertTrue(service.questions(from: eligible, direction: .reading).isEmpty)
    }

    func testBatchesReachEveryWordWithoutRepeatingHighFrequencyWords() {
        let book = WordBook(name: "N3")
        let words = (0..<23).map { word(book, expression: "夏\($0)") }
        let entries = service.entries(logs: words.map { log($0, rating: .again, reading: 1) })
        let pages = (0...3).map { service.questions(from: entries, page: $0) }
        XCTAssertEqual(pages.map(\.count), [10, 10, 3, 0])
        XCTAssertEqual(Set(pages.flatMap { $0.map(\.id) }), Set(words.map(\.id)))
        XCTAssertTrue(service.questions(from: entries, direction: .spelling).isEmpty)
    }

    func testBookHistoryUsesNaturalDaysAcrossDSTAndSingleWordUsesItsFullHistory() async throws {
        let container = try makeInMemoryTestContainer()
        let context = container.mainContext
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        let date = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 3, day: 10, hour: 12)))
        let firstDay = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 3, day: 4)))
        let midnight = calendar.startOfDay(for: date)
        XCTAssertEqual(PracticePeriod.lastWeek.start(now: date, calendar: calendar), firstDay)
        let book = WordBook(name: "N3")
        let other = WordBook(name: "N4")
        let recent = word(book)
        let old = word(book, expression: "過去")
        let unrelated = word(other)
        for item in [recent, old, unrelated] { context.insert(item) }
        for record in [
            log(old, at: firstDay.addingTimeInterval(-1), rating: .again),
            log(recent, at: firstDay, spelling: 1),
            log(recent, at: midnight.addingTimeInterval(-1), spelling: 2),
            log(recent, at: midnight, reading: 1),
            log(recent, at: date, rating: .again),
            log(recent, at: date.addingTimeInterval(1), spelling: 1),
            log(unrelated, at: midnight, rating: .again)
        ] { context.insert(record) }
        try context.save()
        let week = try await service.history(.book(book.id, .lastWeek), in: container, now: date, calendar: calendar)
        let today = try await service.history(.book(book.id, .today), in: container, now: date, calendar: calendar)
        let single = try await service.history(.word(old.id), in: container, now: date, calendar: calendar)
        let missing = try await service.history(.book(UUID(), .today), in: container, now: date, calendar: calendar)
        XCTAssertEqual(week.map(\.id), [recent.id])
        XCTAssertEqual(week.first?.total.count, 4)
        XCTAssertEqual(week.first?.mistakes[.spelling]?.count, 2)
        XCTAssertEqual(today.map(\.id), [recent.id])
        XCTAssertEqual(today.first?.total.count, 2)
        XCTAssertNil(today.first?.mistakes[.spelling])
        XCTAssertEqual(single.map(\.id), [old.id])
        XCTAssertTrue(missing.isEmpty)
    }

    func testMeaningNeedsRevealAndOnlyUnresolvedWordsReturn() throws {
        let book = WordBook(name: "N3")
        let a = word(book)
        let b = word(book, expression: "春")
        let entries = service.entries(logs: [log(a, rating: .again), log(b, rating: .again)])
        let session = MistakePracticeSession(questions: service.questions(from: entries))
        let first = try XCTUnwrap(session.current)
        session.recall(remembered: true)
        XCTAssertEqual(session.index, 0)
        session.revealMeaning()
        session.recall(remembered: false)
        XCTAssertFalse(session.isRevealed)
        session.revealMeaning()
        session.recall(remembered: true)
        XCTAssertEqual(session.firstPasses, 1)
        XCTAssertEqual(session.current?.id, first.id)
        XCTAssertTrue(session.isRetry)
        session.revealMeaning()
        session.recall(remembered: false)
        XCTAssertNil(session.current)
        XCTAssertEqual(session.unresolved.map(\.id), [first.id])
        session.retryUnresolved()
        XCTAssertEqual(session.current?.id, first.id)
        session.revealMeaning()
        session.recall(remembered: true)
        XCTAssertNil(session.current)
        XCTAssertTrue(session.unresolved.isEmpty)
        XCTAssertEqual(session.retryPasses, 1)
        XCTAssertEqual(session.passedCount, 2)
    }

    func testHintAndIncorrectSubmissionRequireIndependentPassAndIgnoreMarkedText() {
        let book = WordBook(name: "N3")
        let item = word(book)
        let entries = service.entries(logs: [log(item, spelling: 1)])
        let session = MistakePracticeSession(questions: service.questions(from: entries))
        session.answer = "雰囲気"
        XCTAssertFalse(session.revealHint(isMarkedTextActive: true))
        session.submit(isMarkedTextActive: true)
        XCTAssertNil(session.feedback)
        XCTAssertTrue(session.revealHint())
        XCTAssertFalse(session.revealHint())
        session.submit()
        session.submit()
        XCTAssertEqual(session.feedback, .usedHint)
        XCTAssertEqual(session.passedCount, 0)
        session.advance()
        XCTAssertTrue(session.isRetry)
        XCTAssertFalse(session.usedHint)
        XCTAssertEqual(session.answer, "")
        session.answer = "不正解"
        session.submit()
        XCTAssertEqual(session.feedback, .incorrect)
        session.advance()
        XCTAssertNil(session.current)
        session.retryUnresolved()
        session.answer = " 雰　囲気 "
        session.submit()
        session.advance()
        XCTAssertEqual(session.retryPasses, 1)
        XCTAssertEqual(session.firstPasses, 0)
        XCTAssertNil(session.current)
    }

    func testReadingAcceptsNormalizedKanaOnlyAndRequiresRetryAfterMiss() {
        let book = WordBook(name: "N3")
        let entries = service.entries(logs: [log(word(book), reading: 2)])
        let session = MistakePracticeSession(questions: service.questions(from: entries))
        XCTAssertFalse(session.revealHint())
        session.answer = "雰囲気"
        session.submit()
        XCTAssertEqual(session.feedback, .incorrect)
        session.advance()
        session.answer = "フンイキ"
        session.submit()
        session.submit()
        XCTAssertEqual(session.feedback, .correct)
        session.advance()
        XCTAssertEqual(session.retryPasses, 1)
        XCTAssertEqual(session.firstPasses, 0)
        XCTAssertNil(session.current)
    }

    private func solve(_ model: SpellingSessionViewModel) throws {
        model.answer = try XCTUnwrap(model.currentQuestion?.expectedAnswer)
        XCTAssertTrue(model.submitAnswer())
        model.advance()
    }

    func testSummaryIncludesOnlyThisGroupsMistakesEvenWhenSpellingWriteIsSkipped() async throws {
        struct WriteFailed: Error {}
        for fail in [false, true] {
            let container = try makeInMemoryTestContainer()
            let context = container.mainContext
            let book = WordBook(name: "N3")
            let current = word(book, state: .new)
            let prior = word(book, expression: "以前")
            context.insert(current)
            context.insert(prior)
            context.insert(log(prior, rating: .again))
            try context.save()
            let model = StudySessionViewModel(saveSpellingResults: { context in
                if fail { throw WriteFailed() }
                try context.save()
            })
            model.loadSession(context: context, wordBookID: book.id, mode: .newWordsOnly, now: now)
            model.showAnswer()
            model.submitRating(.good, context: context, now: now)
            let spelling = try XCTUnwrap(model.spellingModel)
            try solve(spelling)
            spelling.answer = "ふいんき"
            XCTAssertTrue(spelling.submitAnswer())
            try solve(spelling)
            try solve(spelling)
            if fail {
                XCTAssertTrue(model.hasRecoverableSpellingSaveFailure)
                model.continueAfterSpellingSaveFailure()
            }
            let group = try XCTUnwrap(model.summary?.practiceEntries)
            XCTAssertEqual(group.map(\.id), [current.id])
            XCTAssertEqual(group.first?.preferredDirection, .reading)
            let history = try await service.history(.book(book.id, .today), in: container, now: now)
            XCTAssertEqual(history.count, fail ? 1 : 2)
            XCTAssertEqual(history.contains { $0.id == current.id }, !fail)
            XCTAssertTrue(history.contains { $0.id == prior.id })
        }
    }

    func testCleanHintOnlyAndMasteredResultsDoNotOfferGroupPractice() throws {
        let container = try makeInMemoryTestContainer()
        let context = container.mainContext
        let book = WordBook(name: "N3")
        context.insert(word(book, state: .new))
        context.insert(word(book, expression: "以前", state: .new))
        try context.save()
        let model = StudySessionViewModel()
        model.loadSession(context: context, wordBookID: book.id, now: now)
        for rating in [ReviewRating.again, .good, .easy] {
            model.showAnswer()
            model.submitRating(rating, context: context, now: now)
        }
        let spelling = try XCTUnwrap(model.spellingModel)
        XCTAssertTrue(spelling.revealHint())
        try solve(spelling)
        try solve(spelling)
        try solve(spelling)
        let summary = try XCTUnwrap(model.summary)
        XCTAssertEqual(summary.masteredCount, 1)
        XCTAssertEqual(summary.expressionSpelling.usedHintCount, 1)
        XCTAssertTrue(summary.practiceEntries.isEmpty)
    }

    func testPracticeAndEarlyExitLeaveEveryFormalFieldForecastStreakAndCheckpointUnchanged() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("Kotoba-M3-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("practice.store")
        let container = try KotobaStore.makeContainer(at: url)
        let context = container.mainContext
        context.autosaveEnabled = false
        let sessions = StudySessionCoordinator(store: StudyCheckpointStore(storeURL: url))
        sessions.observe(context)
        let book = WordBook(name: "N3")
        let item = word(book, state: .new)
        let previous = word(book, expression: "練習", reading: "れんしゅう")
        context.insert(item)
        context.insert(previous)
        let record = log(previous, at: now.addingTimeInterval(-86_400), errors: [.spelling, .reading], spelling: 2, reading: 1)
        record.typedAnswer = "れんしゅ"
        record.expectedAnswer = previous.kana
        record.questionDirectionRawValue = SpellingQuestionDirection.expressionToReading.rawValue
        record.repeatedWrongCount = 3
        context.insert(record)
        try context.save()

        let model = StudySessionViewModel(coordinator: sessions)
        model.loadSession(context: context, wordBookID: book.id, mode: .newWordsOnly, now: now)
        model.showAnswer()
        model.submitRating(.again, context: context, now: now)
        model.showAnswer()
        XCTAssertEqual(model.flowState, .flashcardRetry)
        model.pause()
        let id = try XCTUnwrap(sessions.checkpoint?.id)
        let checkpoint = try Data(contentsOf: sessions.store.url)
        let original = try KotobaBackupService().makeBackup(in: context, exportedAt: now)
        let originalForecast = try HomeDashboardService().makeSnapshot(
            in: context, selectedIDString: book.id.uuidString, now: now
        ).snapshot.reviewForecast
        let stats = StudyStatisticsService()
        let input = try await stats.makeInput(in: container)
        let before = StudyStatisticsCalculator().calculate(input: input, calendar: .current, now: now)

        let history = try await service.history(.book(book.id, .lastWeek), in: container, now: now)
        XCTAssertEqual(history.count, 2)
        do {
            let abandoned = MistakePracticeSession(questions: service.questions(from: history, direction: .spelling))
            XCTAssertTrue(abandoned.revealHint())
            abandoned.answer = "草稿"
        }
        let spelling = MistakePracticeSession(questions: service.questions(from: history, direction: .spelling))
        XCTAssertTrue(spelling.revealHint())
        for _ in 0..<2 {
            spelling.answer = "練習"
            spelling.submit()
            spelling.advance()
        }
        XCTAssertEqual(spelling.retryPasses, 1)
        let mixed = MistakePracticeSession(questions: service.questions(from: history))
        for _ in 0..<2 {
            let question = try XCTUnwrap(mixed.current)
            if question.direction == .meaning {
                mixed.revealMeaning()
                mixed.recall(remembered: true)
            } else {
                mixed.answer = question.entry.reading
                mixed.submit()
                mixed.advance()
            }
        }
        XCTAssertEqual(mixed.firstPasses, 2)

        XCTAssertNil(sessions.owner)
        XCTAssertFalse(context.hasChanges)
        XCTAssertEqual(try Data(contentsOf: sessions.store.url), checkpoint)
        let fresh = try KotobaStore.makeContainer(at: url)
        let copy = try KotobaBackupService().makeBackup(in: fresh.mainContext, exportedAt: now)
        XCTAssertEqual(original.learningProgress.sorted { $0.id.uuidString < $1.id.uuidString },
                       copy.learningProgress.sorted { $0.id.uuidString < $1.id.uuidString })
        XCTAssertEqual(original.reviewLogs.sorted { $0.id.uuidString < $1.id.uuidString },
                       copy.reviewLogs.sorted { $0.id.uuidString < $1.id.uuidString })
        let afterInput = try await stats.makeInput(in: fresh)
        XCTAssertEqual(before, StudyStatisticsCalculator().calculate(input: afterInput, calendar: .current, now: now))
        let afterForecast = try HomeDashboardService().makeSnapshot(
            in: fresh.mainContext, selectedIDString: book.id.uuidString, now: now
        ).snapshot.reviewForecast
        XCTAssertEqual(originalForecast, afterForecast)

        let resumed = StudySessionViewModel(coordinator: sessions)
        try resumed.resume(id: id, context: context)
        XCTAssertEqual(resumed.flowState, .flashcardRetry)
        XCTAssertEqual(resumed.currentWord?.id, item.id)
        XCTAssertTrue(resumed.isAnswerVisible)
        resumed.submitRating(.good, context: context, now: now)
        XCTAssertTrue(resumed.isSpellingActive)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<ReviewLog>()), 2)
        resumed.pause()
    }
}
