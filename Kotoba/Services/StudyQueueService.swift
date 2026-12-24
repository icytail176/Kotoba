//
//  StudyQueueService.swift
//  Kotoba
//
//  Created by Codex on 2026/6/16.
//

import Foundation
import SwiftData

struct StudyQueueService {
    private let calendar: Calendar
    private let shuffle: ([StudySession.Item]) -> [StudySession.Item]

    init(
        calendar: Calendar = .current,
        shuffle: @escaping ([StudySession.Item]) -> [StudySession.Item] = { $0.shuffled() }
    ) {
        self.calendar = calendar
        self.shuffle = shuffle
    }

    func buildSession(
        in context: ModelContext,
        wordBook: WordBook? = nil,
        mode: StudySession.Mode = .mixed,
        now: Date,
        studyGroupNewWordCount: Int = AppSettings.defaultStudyGroupNewWordCount,
        reviewGroupWordCount: Int = AppSettings.defaultReviewGroupWordCount,
        randomizesQueue: Bool = true
    ) throws -> StudySession {
        try PerformanceTrace.measure("Study queue build") {
            let clampedStudyGroupNewWordCount = AppSettings.clampedStudyGroupNewWordCount(studyGroupNewWordCount)
            let clampedReviewGroupWordCount = AppSettings.clampedReviewGroupWordCount(reviewGroupWordCount)
            var descriptor: FetchDescriptor<VocabularyWord>
            if let bookID = wordBook?.id {
                descriptor = FetchDescriptor(predicate: #Predicate { word in
                    !word.isArchived && word.wordBook?.id == bookID
                })
            } else {
                descriptor = FetchDescriptor(predicate: #Predicate { !$0.isArchived })
            }
            descriptor.relationshipKeyPathsForPrefetching = [\.progress]
            let words = try context.fetch(descriptor)
            let duePolicy = StudyDuePolicy(now: now, calendar: calendar)
            var dueCandidates: [StudySession.Item] = []
            var newCandidates: [StudySession.Item] = []

            for word in words {
                guard let progress = word.progress else { continue }
                let state = progress.state
                if state == .new {
                    guard mode != .dueReviewsOnly else { continue }
                    newCandidates.append(.init(id: word.id, word: word, kind: .newWord, dueAt: progress.dueAt))
                } else if mode != .newWordsOnly {
                    let dueAt = progress.dueAt
                    guard duePolicy.isDue(state: state, dueAt: dueAt) else { continue }
                    dueCandidates.append(.init(id: word.id, word: word, kind: .dueReview, dueAt: dueAt))
                }
            }

            let items: [StudySession.Item]
            if randomizesQueue {
                items = selectRandomizedGroup(
                    from: shuffle(dueCandidates + newCandidates),
                    newWordGroupLimit: min(newCandidates.count, clampedStudyGroupNewWordCount),
                    reviewLimit: min(dueCandidates.count, clampedReviewGroupWordCount)
                )
            } else {
                dueCandidates.sort {
                    if $0.dueAt != $1.dueAt { return $0.dueAt < $1.dueAt }
                    return creationOrder($0, $1)
                }
                newCandidates.sort(by: creationOrder)
                items = Array(dueCandidates.prefix(clampedReviewGroupWordCount))
                    + Array(newCandidates.prefix(clampedStudyGroupNewWordCount))
            }

            return StudySession(
                status: items.isEmpty ? .completed : .ready,
                items: items
            )
        }
    }

    private func creationOrder(_ lhs: StudySession.Item, _ rhs: StudySession.Item) -> Bool {
        if lhs.word.createdAt == rhs.word.createdAt {
            return lhs.word.japanese < rhs.word.japanese
        }
        return lhs.word.createdAt < rhs.word.createdAt
    }

    private func selectRandomizedGroup(
        from candidates: [StudySession.Item],
        newWordGroupLimit: Int,
        reviewLimit: Int
    ) -> [StudySession.Item] {
        var selected: [StudySession.Item] = []
        var selectedNewWordCount = 0
        var selectedReviewCount = 0
        selected.reserveCapacity(newWordGroupLimit + reviewLimit)

        for item in candidates {
            switch item.kind {
            case .newWord where selectedNewWordCount < newWordGroupLimit:
                selected.append(item)
                selectedNewWordCount += 1
            case .dueReview where selectedReviewCount < reviewLimit:
                selected.append(item)
                selectedReviewCount += 1
            default:
                continue
            }

            if selectedNewWordCount == newWordGroupLimit,
               selectedReviewCount == reviewLimit {
                break
            }
        }

        return selected
    }
}
