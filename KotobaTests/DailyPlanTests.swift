import SwiftData
import SwiftUI
import XCTest
@testable import Kotoba

@MainActor
final class DailyPlanTests: XCTestCase {
    private let now = Date(timeIntervalSinceReferenceDate: 800_000_000)
    private let calendar = Calendar(identifier: .gregorian)

    private func plan(
        _ activity: DailyActivity = .init(), book: Bool = true,
        group: DailyPlanCalculator.GroupState = .none, available: Int = 50,
        due: Int = 0, later: Date? = nil, goal: Int? = 20
    ) -> DailyPlan {
        DailyPlanCalculator().calculate(
            hasBook: book, group: group, activity: activity, available: available, due: due,
            nextStep: later, goal: goal, newLimit: 10, reviewLimit: 20
        )
    }

    func testRecommendationOrderKeepsUnfinishedSpellingAboveTodaysTasks() {
        let done = DailyActivity(learned: 20, reviews: 11)
        XCTAssertEqual(plan(book: false, group: .needsCheck).recommendation, .selectBook)
        XCTAssertEqual(plan(done, group: .needsCheck, due: 27).recommendation, .checkGroup)
        XCTAssertEqual(plan(done, group: .paused, due: 27).recommendation, .resume)
        XCTAssertEqual(plan(done, group: .paused).recommendation, .resume)
        XCTAssertEqual(plan(due: 1).recommendation, .review)
        XCTAssertEqual(plan(later: now).recommendation, .learn)
        XCTAssertEqual(plan(done, later: now).recommendation, .later(now))
        XCTAssertEqual(plan(done).recommendation, .completed)
        XCTAssertEqual(plan(available: 0).recommendation, .empty)
    }

    func testActiveGoalCountsOnlyAvailableWordsAndRequiresExplicitExtra() {
        let partial = plan(.init(learned: 15), available: 3)
        XCTAssertEqual(partial.goal, 18)
        XCTAssertEqual(partial.newGroup, 3)
        XCTAssertEqual(partial.newCount(choice: 9), 3)
        let done = plan(.init(learned: 20), available: 7)
        XCTAssertTrue(done.choosesCount)
        XCTAssertEqual(done.newCount(choice: nil), 0)
        XCTAssertEqual(done.newCount(choice: 12), 7)
        let extra = plan(.init(learned: 24))
        XCTAssertEqual(extra.plannedLearned, 20)
        XCTAssertEqual(extra.extra, 4)
        XCTAssertEqual(extra.newCount(choice: 2), 2)
    }

    func testOptOutKeepsChoiceSeparateFromGroupDefaultsAndWholeBook() {
        let free = plan(available: 800, goal: nil)
        XCTAssertEqual(free.recommendation, .chooseCount)
        XCTAssertNil(free.goal)
        XCTAssertEqual(free.newGroup, 10)
        XCTAssertEqual(free.newCount(choice: nil), 0)
        XCTAssertEqual(free.newCount(choice: 999), 100)
        XCTAssertEqual(plan(due: 3, goal: nil).recommendation, .review)
        XCTAssertEqual(plan(later: now, goal: nil).recommendation, .later(now))
        let studied = plan(.init(learned: 47), goal: nil)
        XCTAssertEqual(studied.extra, 0)
        XCTAssertEqual(studied.recommendation, .completed)
        XCTAssertEqual(studied.newCount(choice: 7), 7)
        XCTAssertEqual(plan(available: 0, goal: nil).recommendation, .empty)
    }

    func testReviewUnitsAndLimitsAreIndependentOfNewWordGoal() {
        let result = plan(.init(learned: 15, reviews: 3), due: 21)
        XCTAssertEqual(result.reviewTotal, 24)
        XCTAssertEqual(result.reviewGroup, 20)
        XCTAssertEqual(result.newGroup, 5)
        XCTAssertEqual(plan(due: 4).reviewGroup, 4)
        XCTAssertEqual(AppSettings.defaultDailyNewWordGoal, 20)
        XCTAssertEqual(AppSettings.clampedDailyGoal(-20), 1)
        XCTAssertEqual(AppSettings.clampedDailyGoal(Int.max), 999)
    }

    func testFifteenOfTwentyBuildsOnlyFiveAndBookSwitchIsIndependent() async throws {
        let container = try makeInMemoryTestContainer()
        let context = container.mainContext
        let first = WordBook(name: "一")
        let other = WordBook(name: "二")
        context.insert(first)
        context.insert(other)
        for index in 0..<35 {
            let item = word("词\(index)", in: first, context: context)
            if index < 15 { log(item, at: now, in: context) }
        }
        _ = word("別", in: other, context: context)
        try context.save()

        let dashboard = HomeDashboardViewModel()
        XCTAssertNil(dashboard.plan(group: .none, goal: 20, newLimit: 10, reviewLimit: 20))
        await dashboard.load(context: context, selectedWordBookID: first.id.uuidString, now: now) { _ in XCTFail() }
        let current = try XCTUnwrap(dashboard.plan(group: .none, goal: 20, newLimit: 10, reviewLimit: 20))
        XCTAssertEqual(current.newGroup, 5)
        let queue = try StudyQueueService().buildSession(
            in: context, wordBook: first, mode: .newWordsOnly, now: now,
            studyGroupNewWordCount: current.newCount(choice: nil)
        )
        XCTAssertEqual(queue.items.count, 5)
        await dashboard.load(context: context, selectedWordBookID: other.id.uuidString, now: now) { _ in XCTFail() }
        XCTAssertEqual(dashboard.activity, .init(streak: 1))
        XCTAssertEqual(dashboard.snapshot.wordBookID, other.id)
        XCTAssertEqual(dashboard.plan(group: .none, goal: 20, newLimit: 10, reviewLimit: 20)?.newGroup, 1)
    }

    func testLocalDayDistinctNewIDsRepeatedReviewsAndPracticeEligibility() async throws {
        let container = try makeInMemoryTestContainer()
        let context = container.mainContext
        let book = WordBook(name: "A")
        let other = WordBook(name: "B")
        context.insert(book)
        context.insert(other)
        let first = word("初", in: book, context: context)
        let second = word("次", in: book, context: context)
        let outside = word("別", in: other, context: context)
        let start = calendar.startOfDay(for: now)
        log(first, at: start, in: context)
        log(first, at: now, in: context)
        log(first, at: now, previous: .review, rating: .again, in: context)
        log(first, at: now, previous: .relearning, rating: .again, in: context)
        log(second, at: start.addingTimeInterval(-1), in: context)
        log(second, at: now.addingTimeInterval(1), in: context)
        log(outside, at: now, rating: .again, in: context)
        log(outside, at: start.addingTimeInterval(-4 * 86_400), in: context)
        try context.save()
        let result = try await DailyActivityService().load(in: container, bookID: book.id, now: now, calendar: calendar)
        XCTAssertEqual(result, .init(learned: 1, reviews: 2, forgotten: 2, mistakes: 1, streak: 2))
    }

    func testLongStreakCountsDistinctLocalDaysAndStopsAtFirstGap() async throws {
        var local = Calendar(identifier: .gregorian)
        local.timeZone = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        let container = try makeInMemoryTestContainer()
        let context = container.mainContext
        let book = WordBook(name: "长记录")
        context.insert(book)
        let item = word("朝", in: book, context: context)
        let today = local.startOfDay(for: now)
        for day in 0...185 where day != 184 {
            let date = try XCTUnwrap(local.date(byAdding: .day, value: -day, to: today))
            log(item, at: date, previous: .review, in: context)
            if day == 180 {
                for _ in 0..<260 { log(item, at: date, previous: .review, in: context) }
            }
        }
        try context.save()
        let result = try await DailyActivityService().load(in: container, bookID: book.id, now: now, calendar: local)
        XCTAssertEqual(result.streak, 184)
    }

    func testStreakAcrossBatchesMatchesStatisticsAndStopsOnMissingToday() async throws {
        let container = try makeInMemoryTestContainer()
        let context = container.mainContext
        let book = WordBook(name: "A")
        context.insert(book)
        let item = word("春", in: book, context: context)
        let start = calendar.startOfDay(for: now)
        log(item, at: start.addingTimeInterval(-1), in: context)
        try context.save()
        let service = DailyActivityService()
        let yesterday = try await service.load(in: container, bookID: book.id, now: now, calendar: calendar)
        XCTAssertEqual(yesterday.streak, 0)
        for _ in 0..<260 { log(item, at: now, previous: .review, in: context) }
        try context.save()
        let current = try await service.load(in: container, bookID: book.id, now: now, calendar: calendar)
        let input = try await StudyStatisticsService().makeInput(in: container)
        let stats = StudyStatisticsCalculator().calculate(input: input, calendar: calendar, now: now)
        XCTAssertEqual(current.streak, stats.currentStreakDays)
        XCTAssertEqual(current.streak, 2)
        XCTAssertEqual(current.reviews, 260)
    }

    func testRelearningAppearsAtTenMinutesThenRefreshesAtNextStep() async throws {
        let container = try makeInMemoryTestContainer()
        let context = container.mainContext
        let book = WordBook(name: "十分钟")
        context.insert(book)
        let start = calendar.startOfDay(for: now).addingTimeInterval(3600)
        let first = word("春", in: book, context: context)
        let second = word("夏", in: book, context: context)
        log(first, at: start, previous: .review, rating: .again, in: context)
        first.progress?.state = .relearning
        first.progress?.dueAt = start.addingTimeInterval(600)
        second.progress?.state = .learning
        second.progress?.dueAt = start.addingTimeInterval(900)
        try context.save()
        let model = HomeDashboardViewModel()
        await model.load(context: context, selectedWordBookID: book.id.uuidString, now: start.addingTimeInterval(599)) { _ in }
        let before = try XCTUnwrap(model.plan(group: .none, goal: 20, newLimit: 10, reviewLimit: 20))
        XCTAssertEqual(before.recommendation, .later(start.addingTimeInterval(600)))
        XCTAssertEqual(before.reviewTotal, 1)
        XCTAssertEqual(model.snapshot.reviewForecast.first?.reviewCount, 2)
        XCTAssertEqual(model.refreshAt, start.addingTimeInterval(600))
        await model.load(context: context, selectedWordBookID: book.id.uuidString, now: start.addingTimeInterval(600)) { _ in }
        let after = try XCTUnwrap(model.plan(group: .none, goal: 20, newLimit: 10, reviewLimit: 20))
        XCTAssertEqual(after.recommendation, .review)
        XCTAssertEqual(after.reviewTotal, 2)
        XCTAssertEqual(model.refreshAt, start.addingTimeInterval(900))
    }

    func testDayBoundaryAcrossBothDaylightSavingTransitions() async throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        for (month, day, hours) in [(3, 8, 23), (11, 1, 25)] {
            let start = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: month, day: day)))
            let boundary = start.addingTimeInterval(Double(hours * 3600))
            let container = try makeInMemoryTestContainer()
            let context = container.mainContext
            let book = WordBook(name: "夏令时")
            context.insert(book)
            let item = word("朝", in: book, context: context)
            log(item, at: start, in: context)
            item.progress?.state = .learning
            item.progress?.dueAt = boundary
            try context.save()
            let model = HomeDashboardViewModel()
            await model.load(context: context, selectedWordBookID: book.id.uuidString,
                             now: boundary.addingTimeInterval(-1), calendar: calendar) { _ in }
            XCTAssertEqual(model.activity?.learned, 1)
            XCTAssertEqual(model.refreshAt, boundary)
            XCTAssertNil(model.snapshot.nextStepToday)
            await model.load(context: context, selectedWordBookID: book.id.uuidString,
                             now: boundary, calendar: calendar) { _ in }
            XCTAssertEqual(model.activity?.learned, 0)
            XCTAssertEqual(model.snapshot.dueReviewCount, 1)
        }
    }

    func testCancelledBookLoadCannotOverwriteNewSelection() async throws {
        let container = try makeInMemoryTestContainer()
        let context = container.mainContext
        let first = WordBook(name: "先")
        let next = WordBook(name: "后")
        context.insert(first)
        context.insert(next)
        try context.save()
        let dashboard = HomeDashboardViewModel()
        let outdated = Task { @MainActor in
            await dashboard.load(context: context, selectedWordBookID: first.id.uuidString) { _ in XCTFail() }
        }
        await Task.yield()
        outdated.cancel()
        await dashboard.load(context: context, selectedWordBookID: next.id.uuidString) { _ in XCTFail() }
        await outdated.value
        XCTAssertEqual(dashboard.snapshot.wordBookID, next.id)
        XCTAssertNotNil(dashboard.activity)
        XCTAssertNil(dashboard.errorMessage)
        dashboard.invalidate()
        XCTAssertNil(dashboard.activity)
        XCTAssertNil(dashboard.refreshAt)
    }

    func testPrimaryAndBothRowsFitMinimumWindowInFourAppearances() throws {
        // Reserve 280 pt for the widest sidebar and 36 pt for home padding.
        let width: CGFloat = 720 - 280 - 36 - 1
        let appearances: [NSAppearance.Name] = [.aqua, .darkAqua, .accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua]
        let samples = [
            plan(.init(learned: 15, reviews: 366), due: 1_234),
            plan(available: 4_000, goal: nil), plan(.init(learned: 25, reviews: 20))
        ]
        for appearance in appearances {
            for sample in samples {
                let home = VStack(spacing: 18) {
                    DailyPlanHeader(plan: sample, bookID: nil, date: now, compact: true,
                                    allowsShortcuts: true, primary: {}, discard: {})
                    DailyPlanRows(plan: sample, allowsShortcuts: true, review: {}, learn: {})
                }
                .fixedSize(horizontal: false, vertical: true)
                let host = NSHostingController(rootView: home)
                host.view.appearance = try XCTUnwrap(NSAppearance(named: appearance))
                let size = host.sizeThatFits(in: CGSize(width: width, height: 560))
                XCTAssertGreaterThan(size.height, 180)
                XCTAssertLessThanOrEqual(size.width, width)
                // Also reserve the toolbar, search row, spacing and both vertical margins.
                XCTAssertLessThanOrEqual(size.height + 60 + 40 + 18 + 36, 560)
            }
        }
    }

    private func word(_ name: String, in book: WordBook, context: ModelContext) -> VocabularyWord {
        let item = VocabularyWord(japanese: name, kana: name, chineseMeaning: name, jlptLevel: "N5", wordBook: book)
        item.progress = LearningProgress(state: .new, word: item)
        context.insert(item)
        return item
    }

    private func log(
        _ item: VocabularyWord, at date: Date, previous: LearningState = .new,
        rating: ReviewRating = .good, in context: ModelContext
    ) {
        item.progress?.state = .review
        item.progress?.dueAt = date.addingTimeInterval(3 * 86_400)
        context.insert(ReviewLog(
            reviewedAt: date, rating: rating, previousState: previous, nextState: .review,
            previousIntervalDays: 0, nextIntervalDays: 3, scheduledDueAt: date.addingTimeInterval(3 * 86_400),
            word: item
        ))
    }
}
