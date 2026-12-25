//
//  HomeDashboardService.swift
//  Kotoba
//
//  Created by Codex on 2026/6/17.
//

import Foundation
import SwiftData

struct HomeExample: Equatable {
    let wordID: UUID
    let expression: String
    let japanese: String
    let chinese: String
}

struct ReviewForecastBucket: Identifiable, Equatable, Sendable {
    var id: Int { dayOffset }

    let dayOffset: Int
    let day: Date
    let reviewCount: Int
}

struct HomeDashboardSnapshot: Equatable {
    let wordBookID: UUID?
    let wordBookName: String
    let wordBookDescription: String
    let totalWordCount: Int
    let remainingNewWordCount: Int
    let dueReviewCount: Int
    let reviewingWordCount: Int
    let masteredWordCount: Int
    let reviewForecast: [ReviewForecastBucket]
    let hasWordBooks: Bool
    let isBuiltInWordBook: Bool
    var example: HomeExample?
    var nextStepToday: Date? = nil
}

@MainActor
struct HomeDashboardService {
    func makeSnapshot(
        in context: ModelContext,
        selectedIDString: String?,
        now: Date = Date(),
        calendar: Calendar = .current
    ) throws -> (snapshot: HomeDashboardSnapshot, resolvedWordBook: WordBook?, wordBooks: [WordBook]) {
        try PerformanceTrace.measure("Home dashboard load") {
            let wordBookService = WordBookService()
            let books = try wordBookService.fetchWordBooks(in: context)
            let selectedID = selectedIDString.flatMap(UUID.init(uuidString:))
            guard let selectedBook = books.first(where: { $0.id == selectedID }) ?? books.first else {
                return (
                    HomeDashboardSnapshot(
                        wordBookID: nil,
                        wordBookName: "",
                        wordBookDescription: "",
                        totalWordCount: 0,
                        remainingNewWordCount: 0,
                        dueReviewCount: 0,
                        reviewingWordCount: 0,
                        masteredWordCount: 0,
                        reviewForecast: Self.reviewForecast(words: [], now: now, calendar: calendar),
                        hasWordBooks: !books.isEmpty,
                        isBuiltInWordBook: false,
                        example: nil
                    ),
                    nil,
                    books
                )
            }

            let selectedBookID = selectedBook.id
            var descriptor = FetchDescriptor<VocabularyWord>(predicate: #Predicate { word in
                word.wordBook?.id == selectedBookID && !word.isArchived
            })
            descriptor.includePendingChanges = true
            descriptor.relationshipKeyPathsForPrefetching = [\.progress]
            let words = try context.fetch(descriptor)
            let (counts, forecast, nextStep) = Self.progressSummary(words: words, now: now, calendar: calendar)

            return (
                HomeDashboardSnapshot(
                    wordBookID: selectedBook.id,
                    wordBookName: selectedBook.name,
                    wordBookDescription: selectedBook.bookDescription,
                    totalWordCount: words.count,
                    remainingNewWordCount: counts.newWordCount,
                    dueReviewCount: counts.dueReviewCount,
                    reviewingWordCount: counts.reviewingWordCount,
                    masteredWordCount: counts.masteredWordCount,
                    reviewForecast: forecast,
                    hasWordBooks: true,
                    isBuiltInWordBook: selectedBook.isBuiltIn,
                    example: randomExample(from: words),
                    nextStepToday: nextStep
                ),
                selectedBook,
                books
            )
        }
    }

    nonisolated static func reviewForecast(
        words: [VocabularyWord],
        now: Date,
        calendar: Calendar
    ) -> [ReviewForecastBucket] {
        progressSummary(words: words, now: now, calendar: calendar).forecast
    }

    nonisolated private static func progressSummary(
        words: [VocabularyWord],
        now: Date,
        calendar: Calendar
    ) -> (counts: WordBookSummaryCounts, forecast: [ReviewForecastBucket], nextStep: Date?) {
        let duePolicy = StudyDuePolicy(now: now, calendar: calendar)
        let today = calendar.startOfDay(for: now)
        let days = (0...7).compactMap { offset in
            calendar.date(byAdding: .day, value: offset, to: today).map { calendar.startOfDay(for: $0) }
        }
        var dailyCounts = Array(repeating: 0, count: days.dropLast().count)
        var counts = WordBookSummaryCounts()
        var nextStep: Date?

        for word in words where !word.isArchived {
            guard let progress = word.progress else { continue }
            let state = progress.state
            let dueAt = progress.dueAt
            counts.include(state: state, dueAt: dueAt, duePolicy: duePolicy)

            // The forecast includes later learning steps today. The due count waits for their exact time.
            guard state == .learning || state == .relearning || state == .review,
                  let offset = dailyCounts.indices.first(where: { dueAt < days[$0 + 1] }) else { continue }
            dailyCounts[offset] += 1
            if offset == 0, state != .review, dueAt > now {
                nextStep = min(nextStep ?? dueAt, dueAt)
            }
        }

        let forecast = dailyCounts.indices.map { offset in
            ReviewForecastBucket(dayOffset: offset, day: days[offset], reviewCount: dailyCounts[offset])
        }
        return (counts, forecast, nextStep)
    }

    func randomExample(from words: [VocabularyWord]) -> HomeExample? {
        let completeWords = words.filter { word in
            !word.exampleJapanese.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && !word.exampleChinese.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        let preferredWords = completeWords.filter { word in
            word.exampleJapanese.contains(word.japanese)
        }
        let candidates = preferredWords.isEmpty ? completeWords : preferredWords

        guard let word = candidates.randomElement() else {
            return nil
        }

        return HomeExample(
            wordID: word.id,
            expression: word.japanese,
            japanese: word.exampleJapanese,
            chinese: word.exampleChinese
        )
    }

}
