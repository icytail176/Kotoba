//
//  StudyStatisticsCalculator.swift
//  Kotoba
//

import Foundation

struct StudyLogSnapshot: Equatable, Hashable, Sendable {
    let id: UUID
    let wordID: UUID?
    let reviewedAt: Date
    let rating: ReviewRating
    let previousState: LearningState
    let nextState: LearningState
    let hasSpellingDiagnostics: Bool
    let readingWrongCount: Int
    let spellingWrongCount: Int
}

struct StudyWordSnapshot: Equatable, Hashable, Sendable {
    let id: UUID
    let expression: String
    let reading: String
    let meaningChinese: String
}

struct StudyStatisticsInput: Equatable, Sendable {
    let logs: [StudyLogSnapshot]
    let words: [StudyWordSnapshot]
}

struct DailyStudyActivity: Identifiable, Equatable, Sendable {
    var id: Date { day }

    let day: Date
    let totalCount: Int
    let newWordCount: Int
    let reviewCount: Int
}

struct LapsedWordSummary: Identifiable, Equatable, Sendable {
    let id: UUID
    let expression: String
    let reading: String
    let meaningChinese: String
    let lapseCount: Int
}

enum StatisticsTimeRange: Int, CaseIterable, Identifiable, Sendable {
    case sevenDays = 7
    case thirtyDays = 30

    var id: Int { rawValue }
    var title: String { "最近 \(rawValue) 天" }
}

struct RatingDistribution: Equatable, Sendable {
    let againCount: Int
    let hardCount: Int
    let goodCount: Int
    let masteredCount: Int

    nonisolated var totalCount: Int { againCount + hardCount + goodCount + masteredCount }
}

struct SpellingFirstPassAccuracy: Equatable, Sendable {
    let passedCount: Int
    let eligibleCount: Int

    var percentage: Int? {
        guard eligibleCount > 0 else { return nil }
        return Int((Double(passedCount) / Double(eligibleCount) * 100).rounded())
    }

    var displayText: String {
        guard let percentage else { return "—" }
        return "\(percentage)%"
    }
}

struct StudyStatistics: Equatable, Sendable {
    let todayNewWordCount: Int
    let todayReviewCount: Int
    let totalLearnedWordCount: Int
    let totalReviewCount: Int
    let currentStreakDays: Int
    let selectedRange: StatisticsTimeRange
    let periodFormalReviewCount: Int
    let periodNewlyLearnedWordCount: Int
    let periodManualMasteryCount: Int
    let periodAutomaticMasteryCount: Int
    let ratingDistribution: RatingDistribution
    let spellingFirstPassAccuracy: SpellingFirstPassAccuracy
    let recentDailyActivity: [DailyStudyActivity]
    let topLapsedWords: [LapsedWordSummary]

    var hasData: Bool { totalReviewCount > 0 }
}

struct StudyStatisticsCalculator: Sendable {
    nonisolated init() {}

    nonisolated func calculate(
        input: StudyStatisticsInput,
        calendar: Calendar,
        now: Date,
        range: StatisticsTimeRange = .sevenDays
    ) -> StudyStatistics {
        let today = calendar.startOfDay(for: now)
        let days = (0..<range.rawValue).reversed().compactMap { offset in
            calendar.date(byAdding: .day, value: -offset, to: today).map { calendar.startOfDay(for: $0) }
        }
        let period = Set(days)
        let wordsByID = Dictionary(input.words.lazy.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var seen = Set<UUID>()
        seen.reserveCapacity(input.logs.count)
        var studyDays = Set<Date>()
        var earliestDayByWord: [UUID: Date] = [:]
        var lapseCounts: [UUID: Int] = [:]
        var logsByDay: [Date: [StudyLogSnapshot]] = [:]

        // Lifetime counts and streaks include the full history. Retain details only for the visible days.
        for log in input.logs where seen.insert(log.id).inserted {
            let day = calendar.startOfDay(for: log.reviewedAt)
            studyDays.insert(day)
            if let wordID = log.wordID {
                earliestDayByWord[wordID] = min(day, earliestDayByWord[wordID] ?? day)
                if log.rating == .again && (log.previousState == .review || log.previousState == .relearning) {
                    lapseCounts[wordID, default: 0] += 1
                }
            }
            if period.contains(day) {
                logsByDay[day, default: []].append(log)
            }
        }

        let activity = days.map { day in
            let logs = logsByDay[day] ?? []
            return DailyStudyActivity(
                day: day,
                totalCount: logs.count,
                newWordCount: Set(logs.compactMap { $0.previousState == .new ? $0.wordID : nil }).count,
                reviewCount: logs.count { $0.previousState != .new }
            )
        }
        let periodLogs = logsByDay.values.joined()
        var ratings: [ReviewRating: Int] = [:]
        var manualMastery = 0
        var automaticMastery = 0
        for log in periodLogs {
            ratings[log.rating, default: 0] += 1
            if log.nextState == .suspended {
                if log.rating == .easy { manualMastery += 1 }
                if log.rating == .good { automaticMastery += 1 }
            }
        }

        let distribution = RatingDistribution(
            againCount: ratings[.again, default: 0],
            hardCount: ratings[.hard, default: 0],
            goodCount: ratings[.good, default: 0],
            masteredCount: ratings[.easy, default: 0]
        )
        return StudyStatistics(
            todayNewWordCount: activity.last?.newWordCount ?? 0,
            todayReviewCount: activity.last?.reviewCount ?? 0,
            totalLearnedWordCount: earliestDayByWord.count,
            totalReviewCount: seen.count,
            currentStreakDays: currentStreakDays(studyDays: studyDays, calendar: calendar, today: today),
            selectedRange: range,
            periodFormalReviewCount: distribution.totalCount,
            periodNewlyLearnedWordCount: earliestDayByWord.values.count { period.contains($0) },
            periodManualMasteryCount: manualMastery,
            periodAutomaticMasteryCount: automaticMastery,
            ratingDistribution: distribution,
            spellingFirstPassAccuracy: spellingFirstPassAccuracy(from: periodLogs, wordsByID: wordsByID),
            recentDailyActivity: activity,
            topLapsedWords: topLapsedWords(lapseCounts: lapseCounts, wordsByID: wordsByID)
        )
    }

    nonisolated private func currentStreakDays(studyDays: Set<Date>, calendar: Calendar, today: Date) -> Int {
        var cursor = today
        var streak = 0
        while studyDays.contains(cursor) {
            streak += 1
            guard let previousDay = calendar.date(byAdding: .day, value: -1, to: cursor) else { break }
            cursor = calendar.startOfDay(for: previousDay)
        }
        return streak
    }

    nonisolated private func spellingFirstPassAccuracy(
        from logs: some Sequence<StudyLogSnapshot>,
        wordsByID: [UUID: StudyWordSnapshot]
    ) -> SpellingFirstPassAccuracy {
        var passedCount = 0
        var eligibleCount = 0

        for log in logs {
            guard log.nextState != .suspended,
                  log.hasSpellingDiagnostics,
                  let wordID = log.wordID,
                  let word = wordsByID[wordID] else {
                continue
            }

            eligibleCount += 1
            if log.spellingWrongCount == 0 { passedCount += 1 }

            if containsKanji(word.expression) {
                eligibleCount += 1
                if log.readingWrongCount == 0 { passedCount += 1 }
            }
        }

        return SpellingFirstPassAccuracy(
            passedCount: passedCount,
            eligibleCount: eligibleCount
        )
    }

    nonisolated private func containsKanji(_ value: String) -> Bool {
        value.unicodeScalars.contains { scalar in
            (0x3400...0x4DBF).contains(scalar.value)
                || (0x4E00...0x9FFF).contains(scalar.value)
                || (0xF900...0xFAFF).contains(scalar.value)
                || (0x20000...0x2FA1F).contains(scalar.value)
        }
    }

    nonisolated private func topLapsedWords(
        lapseCounts: [UUID: Int],
        wordsByID: [UUID: StudyWordSnapshot]
    ) -> [LapsedWordSummary] {
        let summaries: [LapsedWordSummary] = lapseCounts.compactMap { wordID, count in
            guard let word = wordsByID[wordID] else { return nil }
            return LapsedWordSummary(
                id: wordID,
                expression: word.expression,
                reading: word.reading,
                meaningChinese: word.meaningChinese,
                lapseCount: count
            )
        }
        let sorted = summaries.sorted {
            if $0.lapseCount != $1.lapseCount { return $0.lapseCount > $1.lapseCount }
            if $0.expression != $1.expression { return $0.expression < $1.expression }
            return $0.id.uuidString < $1.id.uuidString
        }
        return Array(sorted.prefix(10))
    }
}
