import Foundation
import SwiftData

/// Values only. The array position identifies each appearance, including repeated cards.
struct StudyCheckpoint: Codable {
    struct Progress: Codable, Equatable {
        let id: UUID
        let state: LearningState
        let interval: Int
        let due: Date
        let reviews: Int
        let lapses: Int
        let lastReview: Date?
        let updated: Date

        init(_ progress: LearningProgress) {
            id = progress.id
            state = progress.state
            interval = progress.intervalDays
            due = progress.dueAt
            reviews = progress.reviewCount
            lapses = progress.lapseCount
            lastReview = progress.lastReviewedAt
            updated = progress.updatedAt
        }
    }

    struct Log: Codable, Equatable {
        let id: UUID
        let wordID: UUID?
        let date: Date
        let rating: ReviewRating
        let previous: LearningState
        let next: LearningState
        let oldInterval: Int
        let newInterval: Int
        let due: Date

        init(_ log: ReviewLog) {
            id = log.id
            wordID = log.word?.id
            date = log.reviewedAt
            rating = log.rating
            previous = log.previousState
            next = log.nextState
            oldInterval = log.previousIntervalDays
            newInterval = log.nextIntervalDays
            due = log.scheduledDueAt
        }

        // A restart may see either side of the final, atomic spelling save.
        func matches(_ log: ReviewLog, final: SpellingSessionViewModel.WordResult?) -> Bool {
            guard self == Log(log), log.repeatedWrongCount == 0 else { return false }
            let initial: Set<ReviewErrorType> = rating == .again ? [.meaning] : []
            func matchesResult(_ result: SpellingSessionViewModel.WordResult?) -> Bool {
                log.typedAnswer == result?.lastTypedAnswer
                    && log.expectedAnswer == result?.lastExpectedAnswer
                    && log.questionDirectionRawValue == result?.lastQuestionDirectionRawValue
                    && log.spellingWrongCount == (result?.spellingWrongCount ?? 0)
                    && log.readingWrongCount == (result?.readingWrongCount ?? 0)
                    && Set(log.errorTypes) == initial.union(result?.errorTypes ?? [])
            }
            return matchesResult(nil) || matchesResult(final)
        }
    }

    struct Word: Codable {
        let kind: StudySession.Item.Kind
        let originalDue: Date
        let japanese: String
        let kana: String
        let meaning: String
        let bookID: UUID?
        var progress: Progress
        var log: Log?
        var didLapse = false
        var retries = 0

        init(item: StudySession.Item, progress: LearningProgress) {
            kind = item.kind
            originalDue = item.dueAt
            japanese = item.word.japanese
            kana = item.word.kana
            meaning = item.word.chineseMeaning
            bookID = item.word.wordBook?.id
            self.progress = Progress(progress)
        }

        func matches(_ word: VocabularyWord) -> Bool {
            !word.isArchived && word.wordBook?.id == bookID
                && word.japanese == japanese && word.kana == kana && word.chineseMeaning == meaning
        }
    }

    struct Pending: Codable {
        let wordID: UUID
        let after: Progress
        let log: Log?  // Reinforcement mastery changes progress only.
        let didLapse: Bool
    }

    let database: String
    let id: UUID
    let bookID: UUID?
    let bookName: String
    let mode: StudySession.Mode
    let started: Date
    var updated: Date
    var sequence = 0
    var words: [UUID: Word] = [:]
    var cards: [UUID]
    var index = 0
    var answerVisible = false
    var pending: Pending?
    var spelling: SpellingSessionViewModel.Snapshot?
    var finished = false

    init(database: String, book: WordBook?, mode: StudySession.Mode, session: StudySession, now: Date) throws {
        self.database = database
        id = UUID()
        bookID = book?.id
        bookName = book?.name ?? "全部词书"
        self.mode = mode
        started = now
        updated = now
        cards = session.items.map(\.id)
        for item in session.items {
            guard let progress = item.word.progress else { throw StudyCheckpointError.invalid }
            words[item.id] = Word(item: item, progress: progress)
        }
    }

    var status: String {
        if let spelling {
            if spelling.phase == .completed { return "拼写记录待确认" }
            if spelling.remaining == 0 { return "\(spelling.phase.title) · 待进入下一步" }
            return "\(spelling.phase.title) · 还剩 \(spelling.remaining) 题"
        }
        if pending != nil { return "评价待核对" }
        let retry = cards.indices.contains(index) && words[cards[index]]?.log != nil
        return "\(retry ? "卡片重试" : "卡片学习") · 还剩 \(cards.count - index) 张"
    }

    func validate(database expected: String) throws {
        guard database == expected, sequence > 0, sequence < Int.max,
              !words.isEmpty, Set(cards) == Set(words.keys),
              (0...cards.count).contains(index),
              finished || (index == cards.count) == (spelling != nil),
              Set(cards.prefix(index)) == Set(words.compactMap { $0.value.log == nil ? nil : $0.key })
        else { throw StudyCheckpointError.invalid }
        if let pending {
            guard cards.indices.contains(index), cards[index] == pending.wordID,
                  (pending.log == nil) == (words[pending.wordID]?.log != nil)
            else { throw StudyCheckpointError.invalid }
        }
        if let spelling {
            let questions = spelling.phase == .expression ? spelling.expression : spelling.reading
            let ids = Set(questions.map(\.wordID))
            guard spelling.results.keys.allSatisfy({ words[$0]?.log != nil }),
                  spelling.phase == .completed || (spelling.queue.indices.contains(spelling.index)
                    && spelling.queue.allSatisfy(ids.contains))
            else { throw StudyCheckpointError.invalid }
        }
    }

    mutating func commitPending() {
        guard let pending else { return }
        words[pending.wordID]?.progress = pending.after
        if let log = pending.log {
            words[pending.wordID]?.log = log
            words[pending.wordID]?.didLapse = pending.didLapse
        } else {
            words[pending.wordID]?.retries += 1
        }
        self.pending = nil
    }

    mutating func skip(_ ids: Set<UUID>) {
        guard !ids.isEmpty else { return }
        if cards.indices.contains(index), ids.contains(cards[index]) {
            pending = nil
            answerVisible = false
        }
        index = cards.prefix(index).filter { !ids.contains($0) }.count
        cards.removeAll { ids.contains($0) }
        words = words.filter { !ids.contains($0.key) }
        spelling?.skip(ids)
    }
}

/// Batch-fetch only this group's objects. Never infer an interrupted rating from a timestamp.
struct StudyRecovery {
    let words: [UUID: VocabularyWord]
    let logs: [UUID: ReviewLog]
    let missingBook: Bool
    private(set) var conflicts = Set<UUID>()
    private(set) var didCommitPending = false

    init(_ point: StudyCheckpoint, in context: ModelContext) throws {
        if let id = point.bookID {
            missingBook = try WordBookService().fetchWordBook(id: id, in: context) == nil
        } else {
            missingBook = false
        }
        let ids = Array(point.words.keys)
        var query = FetchDescriptor<VocabularyWord>(predicate: #Predicate { ids.contains($0.id) })
        query.relationshipKeyPathsForPrefetching = [\.progress, \.wordBook]
        words = Dictionary(try context.fetch(query).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var logIDs = point.words.values.compactMap { $0.log?.id }
        if let id = point.pending?.log?.id { logIDs.append(id) }
        let requested = logIDs
        let logQuery = FetchDescriptor<ReviewLog>(predicate: #Predicate { requested.contains($0.id) })
        let records = requested.isEmpty ? [] : try context.fetch(logQuery)
        logs = Dictionary(records.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })

        for (id, saved) in point.words {
            guard let word = words[id], saved.matches(word), let progress = word.progress else {
                conflicts.insert(id)
                continue
            }
            if let expected = saved.log {
                let final = point.spelling?.phase == .completed ? point.spelling?.results[id] : nil
                guard let log = logs[expected.id], expected.matches(log, final: final) else {
                    conflicts.insert(id)
                    continue
                }
            }
            let current = StudyCheckpoint.Progress(progress)
            if let pending = point.pending, pending.wordID == id {
                if let log = pending.log {
                    if let actual = logs[log.id] {
                        didCommitPending = log.matches(actual, final: nil) && current == pending.after
                        if !didCommitPending { conflicts.insert(id) }
                    } else if current != saved.progress {
                        conflicts.insert(id)
                    }
                } else if current == pending.after {
                    didCommitPending = true
                } else if current != saved.progress {
                    conflicts.insert(id)
                }
            } else if current != saved.progress {
                conflicts.insert(id)
            }
        }
    }
}
