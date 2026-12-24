//
//  StudyQueueServiceTests.swift
//  KotobaTests
//
//  Created by Codex on 2026/6/16.
//

import SwiftData
import XCTest
@testable import Kotoba

@MainActor
final class StudyQueueServiceTests: XCTestCase {
    private var calendar: Calendar!
    private var service: StudyQueueService!

    override func setUp() {
        super.setUp()
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .gmt
        self.calendar = calendar
        service = StudyQueueService(calendar: calendar)
    }

    override func tearDown() {
        service = nil
        calendar = nil
        super.tearDown()
    }

    func testDueReviewsAreSortedBeforeNewWords() throws {
        let container = try makeInMemoryTestContainer()
        let context = container.mainContext
        let now = makeDate(year: 2026, month: 6, day: 16, hour: 9)
        let olderDue = makeWord("確認", state: .review, dueAt: addingHours(-3, to: now), createdAt: addingDays(-5, to: now))
        let newerDue = makeWord("便利", state: .review, dueAt: addingHours(-1, to: now), createdAt: addingDays(-4, to: now))
        let newWord = makeWord("学生", state: .new, dueAt: now, createdAt: addingDays(-3, to: now))

        [newWord, newerDue, olderDue].forEach(context.insert)
        try context.save()

        let session = try service.buildSession(in: context, now: now, randomizesQueue: false)

        XCTAssertEqual(session.status, .ready)
        XCTAssertEqual(session.items.map { $0.word.japanese }, ["確認", "便利", "学生"])
        XCTAssertEqual(session.items.map(\.kind), [.dueReview, .dueReview, .newWord])
    }

    func testDefaultStudyGroupContainsTenWordsWithoutADailyLimit() throws {
        let container = try makeInMemoryTestContainer()
        let context = container.mainContext
        let now = makeDate(year: 2026, month: 6, day: 16, hour: 9)

        for index in 0..<25 {
            context.insert(makeWord("新词\(index)", state: .new, dueAt: now, createdAt: addingMinutes(index, to: now)))
        }
        try context.save()

        let session = try service.buildSession(in: context, now: now)

        XCTAssertEqual(session.items.count, 10)
        XCTAssertTrue(session.items.allSatisfy { $0.kind == .newWord })
    }

    func testCustomStudyGroupLimitIsApplied() throws {
        let container = try makeInMemoryTestContainer()
        let context = container.mainContext
        let now = makeDate(year: 2026, month: 6, day: 16, hour: 9)

        for index in 0..<8 {
            context.insert(makeWord("単語\(index)", state: .new, dueAt: now, createdAt: addingMinutes(index, to: now)))
        }
        try context.save()

        let session = try service.buildSession(
            in: context,
            now: now,
            studyGroupNewWordCount: 3,
            randomizesQueue: false
        )

        XCTAssertEqual(session.items.count, 3)
        XCTAssertEqual(session.items.map { $0.word.japanese }, ["単語0", "単語1", "単語2"])
    }

    func testStudyGroupNewWordCountLimitsNewWords() throws {
        let container = try makeInMemoryTestContainer()
        let context = container.mainContext
        let now = makeDate(year: 2026, month: 6, day: 16, hour: 9)

        for index in 0..<8 {
            context.insert(makeWord("组词\(index)", state: .new, dueAt: now, createdAt: addingMinutes(index, to: now)))
        }
        try context.save()

        let session = try service.buildSession(
            in: context,
            mode: .newWordsOnly,
            now: now,
            studyGroupNewWordCount: 3,
            randomizesQueue: false
        )

        XCTAssertEqual(session.items.count, 3)
        XCTAssertEqual(session.items.map { $0.word.japanese }, ["组词0", "组词1", "组词2"])
    }

    func testReviewGroupWordCountLimitsDueReviews() throws {
        let container = try makeInMemoryTestContainer()
        let context = container.mainContext
        let now = makeDate(year: 2026, month: 6, day: 16, hour: 9)

        for index in 0..<5 {
            context.insert(makeWord("复习\(index)", state: .review, dueAt: addingDays(-index, to: now), createdAt: addingMinutes(index, to: now)))
        }
        try context.save()

        let session = try service.buildSession(
            in: context,
            mode: .dueReviewsOnly,
            now: now,
            reviewGroupWordCount: 2,
            randomizesQueue: false
        )

        XCTAssertEqual(session.items.count, 2)
        XCTAssertTrue(session.items.allSatisfy { $0.kind == .dueReview })
        XCTAssertEqual(session.items.map { $0.word.japanese }, ["复习4", "复习3"])
    }

    func testReviewDueLaterTodayIsIncludedButRelearningWaitsForExactTime() throws {
        let container = try makeInMemoryTestContainer()
        let context = container.mainContext
        let now = makeDate(year: 2026, month: 6, day: 16, hour: 9)
        let reviewLaterToday = makeWord("今日复习", state: .review, dueAt: makeDate(year: 2026, month: 6, day: 16, hour: 23), createdAt: now)
        let relearningLaterToday = makeWord("十分钟后", state: .relearning, dueAt: addingMinutes(10, to: now), createdAt: now)

        context.insert(reviewLaterToday)
        context.insert(relearningLaterToday)
        try context.save()

        let session = try service.buildSession(in: context, mode: .dueReviewsOnly, now: now)

        XCTAssertEqual(session.items.map { $0.word.japanese }, ["今日复习"])
    }

    func testDueWindowEndsAtLocalMidnightOnShortAndLongDays() throws {
        var local = Calendar(identifier: .gregorian)
        local.timeZone = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        for (month, day) in [(3, 8), (11, 1)] {
            let now = try XCTUnwrap(local.date(from: DateComponents(year: 2026, month: month, day: day, hour: 12)))
            let midnight = try XCTUnwrap(local.date(from: DateComponents(year: 2026, month: month, day: day + 1)))
            let policy = StudyDuePolicy(now: now, calendar: local)
            XCTAssertTrue(policy.isDue(state: .review, dueAt: midnight.addingTimeInterval(-1)))
            XCTAssertFalse(policy.isDue(state: .review, dueAt: midnight))
            XCTAssertTrue(policy.isDue(state: .relearning, dueAt: now))
            XCTAssertFalse(policy.isDue(state: .learning, dueAt: now.addingTimeInterval(1)))
        }
    }

    func testPreviouslyIntroducedWordsDoNotReduceNextGroupCapacity() throws {
        let container = try makeInMemoryTestContainer()
        let context = container.mainContext
        let now = makeDate(year: 2026, month: 6, day: 16, hour: 9)

        for index in 0..<19 {
            let word = makeWord("已学\(index)", state: .review, dueAt: addingDays(2, to: now), createdAt: addingDays(-2, to: now))
            word.reviewLogs = [
                ReviewLog(
                    reviewedAt: addingMinutes(index, to: now),
                    rating: .good,
                    previousState: .new,
                    nextState: .review,
                    previousIntervalDays: 0,
                    nextIntervalDays: 2,
                    scheduledDueAt: addingDays(2, to: now),
                    word: word
                )
            ]
            context.insert(word)
        }

        for index in 0..<5 {
            context.insert(makeWord("候补\(index)", state: .new, dueAt: now, createdAt: addingMinutes(index, to: now)))
        }
        try context.save()

        let session = try service.buildSession(
            in: context,
            now: now,
            studyGroupNewWordCount: 5,
            randomizesQueue: false
        )

        XCTAssertEqual(session.items.count, 5)
        XCTAssertEqual(session.items.first?.word.japanese, "候补0")
        XCTAssertTrue(session.items.allSatisfy { $0.kind == .newWord })
    }

    func testMoreThanFormerDailyLimitDoesNotBlockAnotherGroup() throws {
        let container = try makeInMemoryTestContainer()
        let context = container.mainContext
        let now = makeDate(year: 2026, month: 6, day: 16, hour: 9)

        for index in 0..<20 {
            let word = makeWord("今日完成\(index)", state: .review, dueAt: addingDays(2, to: now), createdAt: addingDays(-1, to: now))
            word.reviewLogs = [
                ReviewLog(
                    reviewedAt: addingMinutes(index, to: now),
                    rating: .good,
                    previousState: .new,
                    nextState: .review,
                    previousIntervalDays: 0,
                    nextIntervalDays: 2,
                    scheduledDueAt: addingDays(2, to: now),
                    word: word
                )
            ]
            context.insert(word)
        }

        for index in 0..<10 {
            context.insert(makeWord("未学\(index)", state: .new, dueAt: now, createdAt: addingMinutes(index, to: now)))
        }
        try context.save()

        let session = try service.buildSession(
            in: context,
            now: now,
            studyGroupNewWordCount: 10,
            randomizesQueue: false
        )

        XCTAssertEqual(session.items.count, 10)
        XCTAssertEqual(session.status, .ready)
        XCTAssertTrue(session.items.allSatisfy { $0.kind == .newWord })
    }

    func testRelearningWordRejoinsQueueWhenDue() throws {
        let container = try makeInMemoryTestContainer()
        let context = container.mainContext
        let now = makeDate(year: 2026, month: 6, day: 16, hour: 9)
        let dueRelearning = makeWord("忘れる", state: .relearning, dueAt: now, createdAt: addingDays(-10, to: now))
        let futureRelearning = makeWord("影響", state: .relearning, dueAt: addingMinutes(10, to: now), createdAt: addingDays(-9, to: now))

        context.insert(dueRelearning)
        context.insert(futureRelearning)
        try context.save()

        let session = try service.buildSession(in: context, now: now)

        XCTAssertEqual(session.items.count, 1)
        XCTAssertEqual(session.items.first?.word.japanese, "忘れる")
        XCTAssertEqual(session.items.first?.kind, .dueReview)
    }

    func testQueueDoesNotContainDuplicateWords() throws {
        let container = try makeInMemoryTestContainer()
        let context = container.mainContext
        let now = makeDate(year: 2026, month: 6, day: 16, hour: 9)

        context.insert(makeWord("確認", state: .review, dueAt: now, createdAt: addingDays(-2, to: now)))
        context.insert(makeWord("学生", state: .new, dueAt: now, createdAt: addingDays(-1, to: now)))
        try context.save()

        let session = try service.buildSession(in: context, now: now)
        let ids = session.items.map(\.id)

        XCTAssertEqual(ids.count, Set(ids).count)
    }

    func testRandomizedQueueShufflesTheCompleteCandidatePoolOnce() throws {
        let container = try makeInMemoryTestContainer()
        let context = container.mainContext
        let now = makeDate(year: 2026, month: 6, day: 16, hour: 9)
        let reviewWord = makeWord("復習", state: .review, dueAt: now, createdAt: addingDays(-2, to: now))
        let newWord = makeWord("新規", state: .new, dueAt: now, createdAt: addingDays(-1, to: now))

        context.insert(reviewWord)
        context.insert(newWord)
        try context.save()

        var shuffleCallCount = 0
        let deterministicService = StudyQueueService(calendar: calendar) { items in
            shuffleCallCount += 1
            return items.reversed()
        }
        let session = try deterministicService.buildSession(
            in: context,
            now: now,
            randomizesQueue: true
        )

        XCTAssertEqual(Set(session.items.map(\.id)), Set([reviewWord.id, newWord.id]))
        XCTAssertEqual(session.items.map(\.kind), [.newWord, .dueReview])
        XCTAssertEqual(session.items.map(\.id), [newWord.id, reviewWord.id])
        XCTAssertEqual(shuffleCallCount, 1)
    }

    func testConsecutiveGroupsSampleFromTheWholeRemainingCandidatePool() throws {
        let container = try makeInMemoryTestContainer()
        let context = container.mainContext
        let now = makeDate(year: 2026, month: 6, day: 16, hour: 9)

        for index in 0..<12 {
            context.insert(makeWord(
                "新词\(index)",
                state: .new,
                dueAt: now,
                createdAt: addingMinutes(index, to: now)
            ))
        }
        try context.save()

        let randomizedOrder = [11, 4, 8, 10, 2, 6, 9, 1, 7, 3, 5, 0]
        let priorityByExpression = Dictionary(
            uniqueKeysWithValues: randomizedOrder.enumerated().map { offset, index in
                ("新词\(index)", offset)
            }
        )
        var shuffledPoolSizes: [Int] = []
        let deterministicService = StudyQueueService(calendar: calendar) { items in
            shuffledPoolSizes.append(items.count)
            return items.sorted {
                priorityByExpression[$0.word.japanese, default: .max]
                    < priorityByExpression[$1.word.japanese, default: .max]
            }
        }

        let firstGroup = try deterministicService.buildSession(
            in: context,
            mode: .newWordsOnly,
            now: now,
            studyGroupNewWordCount: 3
        )
        XCTAssertEqual(firstGroup.items.map { $0.word.japanese }, ["新词11", "新词4", "新词8"])

        for item in firstGroup.items {
            item.word.progress?.state = .review
            item.word.progress?.dueAt = addingDays(2, to: now)
        }
        try context.save()

        let secondGroup = try deterministicService.buildSession(
            in: context,
            mode: .newWordsOnly,
            now: now,
            studyGroupNewWordCount: 3
        )
        XCTAssertEqual(secondGroup.items.map { $0.word.japanese }, ["新词10", "新词2", "新词6"])
        XCTAssertTrue(Set(firstGroup.items.map(\.id)).isDisjoint(with: Set(secondGroup.items.map(\.id))))
        XCTAssertEqual(shuffledPoolSizes, [12, 9])
    }

    func testEmptyQueueReturnsCompletedStatus() throws {
        let container = try makeInMemoryTestContainer()
        let context = container.mainContext
        let now = makeDate(year: 2026, month: 6, day: 16, hour: 9)

        context.insert(makeWord("未来", state: .review, dueAt: addingDays(1, to: now), createdAt: addingDays(-2, to: now)))
        context.insert(makeWord("暂停", state: .suspended, dueAt: now, createdAt: addingDays(-1, to: now)))
        try context.save()

        let session = try service.buildSession(in: context, now: now)

        XCTAssertTrue(session.items.isEmpty)
        XCTAssertTrue(session.isCompleted)
        XCTAssertEqual(session.status, .completed)
    }

    func testNewWordsOnlyModeIsScopedToSelectedWordBook() throws {
        let container = try makeInMemoryTestContainer()
        let context = container.mainContext
        let now = makeDate(year: 2026, month: 6, day: 16, hour: 9)
        let targetBook = WordBook(name: "目标词书")
        let otherBook = WordBook(name: "其他词书")
        let targetNew = makeWord("学生", state: .new, dueAt: now, createdAt: now, wordBook: targetBook)
        let targetReview = makeWord("確認", state: .review, dueAt: now, createdAt: now, wordBook: targetBook)
        let otherNew = makeWord("水", state: .new, dueAt: now, createdAt: now, wordBook: otherBook)

        context.insert(targetBook)
        context.insert(otherBook)
        context.insert(targetNew)
        context.insert(targetReview)
        context.insert(otherNew)
        try context.save()

        let session = try service.buildSession(
            in: context,
            wordBook: targetBook,
            mode: .newWordsOnly,
            now: now
        )

        XCTAssertEqual(session.items.map { $0.word.japanese }, ["学生"])
        XCTAssertEqual(session.items.map(\.kind), [.newWord])
    }

    func testDueReviewsOnlyModeIsScopedToSelectedWordBook() throws {
        let container = try makeInMemoryTestContainer()
        let context = container.mainContext
        let now = makeDate(year: 2026, month: 6, day: 16, hour: 9)
        let targetBook = WordBook(name: "目标词书")
        let otherBook = WordBook(name: "其他词书")
        let targetDue = makeWord("復習", state: .review, dueAt: now, createdAt: now, wordBook: targetBook)
        let targetFuture = makeWord("未来", state: .review, dueAt: addingDays(1, to: now), createdAt: now, wordBook: targetBook)
        let targetNew = makeWord("新規", state: .new, dueAt: now, createdAt: now, wordBook: targetBook)
        let otherDue = makeWord("別本", state: .review, dueAt: now, createdAt: now, wordBook: otherBook)

        context.insert(targetBook)
        context.insert(otherBook)
        context.insert(targetDue)
        context.insert(targetFuture)
        context.insert(targetNew)
        context.insert(otherDue)
        try context.save()

        let session = try service.buildSession(
            in: context,
            wordBook: targetBook,
            mode: .dueReviewsOnly,
            now: now
        )

        XCTAssertEqual(session.items.map { $0.word.japanese }, ["復習"])
        XCTAssertEqual(session.items.map(\.kind), [.dueReview])
    }

    private func makeWord(
        _ japanese: String,
        state: LearningState,
        dueAt: Date,
        createdAt: Date,
        wordBook: WordBook? = nil
    ) -> VocabularyWord {
        let word = VocabularyWord(
            japanese: japanese,
            kana: japanese,
            chineseMeaning: japanese,
            jlptLevel: "N5",
            createdAt: createdAt,
            updatedAt: createdAt,
            wordBook: wordBook
        )
        word.progress = LearningProgress(
            state: state,
            dueAt: dueAt,
            createdAt: createdAt,
            updatedAt: createdAt,
            word: word
        )

        return word
    }

    private func makeDate(
        year: Int,
        month: Int,
        day: Int,
        hour: Int = 0,
        minute: Int = 0
    ) -> Date {
        let components = DateComponents(
            calendar: calendar,
            timeZone: calendar.timeZone,
            year: year,
            month: month,
            day: day,
            hour: hour,
            minute: minute
        )

        guard let date = components.date else {
            XCTFail("Invalid test date: \(components)")
            return Date(timeIntervalSinceReferenceDate: 0)
        }

        return date
    }

    private func addingDays(_ days: Int, to date: Date) -> Date {
        guard let result = calendar.date(byAdding: .day, value: days, to: date) else {
            XCTFail("Failed to add days")
            return date
        }

        return result
    }

    private func addingHours(_ hours: Int, to date: Date) -> Date {
        guard let result = calendar.date(byAdding: .hour, value: hours, to: date) else {
            XCTFail("Failed to add hours")
            return date
        }

        return result
    }

    private func addingMinutes(_ minutes: Int, to date: Date) -> Date {
        guard let result = calendar.date(byAdding: .minute, value: minutes, to: date) else {
            XCTFail("Failed to add minutes")
            return date
        }

        return result
    }
}
