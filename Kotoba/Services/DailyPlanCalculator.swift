import Foundation
import SwiftData

nonisolated struct DailyActivity: Equatable, Sendable {
    var learned = 0
    var reviews = 0
    var forgotten = 0
    var mistakes = 0
    var streak = 0
}

nonisolated struct DailyPlan: Equatable, Sendable {
    enum Recommendation: Equatable, Sendable {
        case selectBook, checkGroup, resume, review, learn, later(Date), chooseCount, completed, empty
    }

    let recommendation: Recommendation
    let activity: DailyActivity
    let due: Int
    let available: Int
    let goal: Int?
    let newGroup: Int
    let reviewGroup: Int

    var reviewTotal: Int { activity.reviews + due }
    var plannedLearned: Int { min(activity.learned, goal ?? activity.learned) }
    var extra: Int { activity.learned - plannedLearned }
    var choosesCount: Bool { goal == nil || newGroup == 0 }
    var maximumChoice: Int { min(available, AppSettings.maximumStudyGroupNewWordCount) }

    func newCount(choice: Int?) -> Int {
        choosesCount ? min(max(0, choice ?? 0), maximumChoice) : newGroup
    }
}

nonisolated struct DailyPlanCalculator {
    enum GroupState { case none, needsCheck, paused }

    func calculate(
        hasBook: Bool, group: GroupState, activity: DailyActivity, available: Int, due: Int,
        nextStep: Date?, goal configuredGoal: Int?, newLimit: Int, reviewLimit: Int
    ) -> DailyPlan {
        let goal = configuredGoal.map { min(AppSettings.clampedDailyGoal($0), activity.learned + available) }
        let allowance = goal.map { max(0, $0 - activity.learned) } ?? available
        let newGroup = min(available, allowance, AppSettings.clampedStudyGroupNewWordCount(newLimit))
        let reviewGroup = min(due, AppSettings.clampedReviewGroupWordCount(reviewLimit))

        let recommendation: DailyPlan.Recommendation
        if !hasBook { recommendation = .selectBook }
        else if group == .needsCheck { recommendation = .checkGroup }
        else if group == .paused { recommendation = .resume }
        else if reviewGroup > 0 { recommendation = .review }
        else if goal != nil && newGroup > 0 { recommendation = .learn }
        else if let nextStep { recommendation = .later(nextStep) }
        else if activity.learned + activity.reviews > 0 { recommendation = .completed }
        else if goal == nil && available > 0 { recommendation = .chooseCount }
        else { recommendation = .empty }

        return DailyPlan(
            recommendation: recommendation, activity: activity, due: due, available: available,
            goal: goal, newGroup: newGroup, reviewGroup: reviewGroup
        )
    }
}

nonisolated struct DailyActivityService {
    func load(
        in container: ModelContainer, bookID: UUID, now: Date, calendar: Calendar
    ) async throws -> DailyActivity {
        let store = DailyActivityStore(modelContainer: container)
        return try await store.activity(bookID: bookID, now: now, calendar: calendar)
    }
}

@ModelActor
private actor DailyActivityStore {
    func activity(bookID: UUID, now: Date, calendar: Calendar) throws -> DailyActivity {
        try Task.checkCancellation()
        let today = calendar.startOfDay(for: now)
        var query = FetchDescriptor<ReviewLog>(predicate: #Predicate { log in
            log.reviewedAt >= today && log.reviewedAt <= now && log.word?.wordBook?.id == bookID
        })
        query.relationshipKeyPathsForPrefetching = [\.word]
        let logs = try modelContext.fetch(query)
        var newIDs = Set<UUID>()
        var result = DailyActivity()
        for log in logs {
            if log.previousState == .new {
                if let id = log.word?.id { newIDs.insert(id) }
            } else {
                result.reviews += 1
            }
            if log.rating == .again { result.forgotten += 1 }
        }
        result.learned = newIDs.count
        result.mistakes = MistakePracticeService().entries(logs: logs).count
        result.streak = try streak(today: today, now: now, calendar: calendar)
        return result
    }

    // As on the statistics page, a streak must include today. Stop at the first missing day.
    private func streak(today: Date, now: Date, calendar: Calendar) throws -> Int {
        // A busy day may contain hundreds of ratings. Only one saved ID per day is needed.
        var start = today
        var end = calendar.dateInterval(of: .day, for: now)?.end ?? .distantFuture
        var count = 0
        while count < 180 {
            try Task.checkCancellation()
            let lower = start
            let upper = end
            var query = FetchDescriptor<ReviewLog>(predicate: #Predicate { log in
                log.reviewedAt >= lower && log.reviewedAt < upper && log.reviewedAt <= now
            })
            query.includePendingChanges = false
            query.fetchLimit = 1
            guard try !modelContext.fetchIdentifiers(query).isEmpty else { return count }
            count += 1
            end = start
            start = calendar.startOfDay(for: end.addingTimeInterval(-1))
        }

        // Bound the number of day queries for multi-year streaks. Stream older dates once.
        let cutoff = end
        var history = FetchDescriptor<ReviewLog>(
            predicate: #Predicate { $0.reviewedAt < cutoff },
            sortBy: [SortDescriptor(\.reviewedAt, order: .reverse)]
        )
        history.includePendingChanges = false
        history.propertiesToFetch = [\.reviewedAt]
        for log in try modelContext.fetch(history, batchSize: 256) {
            try Task.checkCancellation()
            guard log.reviewedAt < end else { continue }
            guard log.reviewedAt >= start else { break }
            count += 1
            end = start
            start = calendar.startOfDay(for: end.addingTimeInterval(-1))
        }
        return count
    }
}
