import Foundation
import SwiftData

nonisolated enum PracticeDirection: Int, CaseIterable, Sendable {
    // The raw value breaks ties when multiple directions failed in one review.
    case meaning, spelling, reading

    var title: String {
        switch self {
        case .meaning: return "词义"
        case .spelling: return "单词拼写"
        case .reading: return "假名"
        }
    }
}

nonisolated enum PracticePeriod: Int, CaseIterable, Sendable {
    case lastWeek = 7
    case today = 1

    var title: String { self == .today ? "今天" : "近 7 天" }

    func start(now: Date, calendar: Calendar) -> Date {
        let today = calendar.startOfDay(for: now)
        let first = calendar.date(byAdding: .day, value: 1 - rawValue, to: today) ?? today
        return calendar.startOfDay(for: first)
    }
}

/// Read-only snapshots are the only data given to a practice round.
nonisolated struct PracticeEntry: Identifiable, Equatable, Sendable {
    struct Evidence: Equatable, Sendable {
        var count = 0
        var latest = Date.distantPast

        mutating func include(_ date: Date) {
            count += 1
            latest = max(date, latest)
        }
    }

    let id: UUID
    let expression: String
    let reading: String
    let meaning: String
    let bookName: String
    let spellingQuestion: SpellingQuestion?
    let readingQuestion: SpellingQuestion?
    private(set) var total = Evidence()
    private(set) var mistakes: [PracticeDirection: Evidence] = [:]

    init(word: VocabularyWord, bookName: String) {
        id = word.id
        expression = word.japanese
        reading = word.kana
        meaning = word.chineseMeaning
        self.bookName = bookName
        let generator = SpellingQuestionGenerator()
        spellingQuestion = generator.question(for: word, direction: .meaningToExpression)
        readingQuestion = generator.question(for: word, direction: .expressionToReading)
    }

    mutating func include(_ directions: [PracticeDirection], at date: Date) {
        var included = false
        for direction in directions {
            if direction == .spelling && spellingQuestion == nil { continue }
            if direction == .reading && readingQuestion == nil { continue }
            mistakes[direction, default: Evidence()].include(date)
            included = true
        }
        if included { total.include(date) }
    }

    var preferredDirection: PracticeDirection? {
        mistakes.keys.max { lhs, rhs in
            let left = mistakes[lhs]?.latest ?? .distantPast
            let right = mistakes[rhs]?.latest ?? .distantPast
            return left == right ? lhs.rawValue < rhs.rawValue : left < right
        }
    }
}

nonisolated struct PracticeQuestion: Identifiable, Sendable {
    let entry: PracticeEntry
    let direction: PracticeDirection
    var id: UUID { entry.id }

    var spelling: SpellingQuestion? {
        switch direction {
        case .meaning: return nil
        case .spelling: return entry.spellingQuestion
        case .reading: return entry.readingQuestion
        }
    }
}

nonisolated struct MistakePracticeService: Sendable {
    static let groupLimit = 10

    enum Source: Equatable, Sendable {
        case book(UUID, PracticePeriod)
        case word(UUID)
    }

    func history(
        _ source: Source, in container: ModelContainer,
        now: Date = Date(), calendar: Calendar = .current
    ) async throws -> [PracticeEntry] {
        let store = MistakeHistoryStore(modelContainer: container)
        return try await store.entries(source: source, now: now, calendar: calendar)
    }

    /// Group results can include a spelling round the user chose not to write back.
    /// The override is scoped to this group's original log IDs.
    func entries(
        logs: [ReviewLog], groupMistakes: [UUID: (spelling: Int, reading: Int)] = [:]
    ) -> [PracticeEntry] {
        var seen = Set<UUID>()
        var byWord = [UUID: PracticeEntry]()
        for log in logs where seen.insert(log.id).inserted {
            let types = log.errorTypes
            let extra = groupMistakes[log.id]
            var directions: [PracticeDirection] = []
            if log.rating == .again || types.contains(.meaning) { directions.append(.meaning) }
            if log.spellingWrongCount > 0 || (extra?.spelling ?? 0) > 0
                || types.contains(.spelling) || types.contains(.expressionDirection) {
                directions.append(.spelling)
            }
            if log.readingWrongCount > 0 || (extra?.reading ?? 0) > 0
                || types.contains(.reading) || types.contains(.readingDirection) {
                directions.append(.reading)
            }
            guard !directions.isEmpty, let word = log.word else { continue }
            if byWord[word.id] == nil {
                guard !word.isArchived, let book = word.wordBook, let progress = word.progress,
                      progress.state != .new, progress.state != .suspended,
                      !word.japanese.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                      !word.chineseMeaning.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                else { continue }
                byWord[word.id] = PracticeEntry(word: word, bookName: book.name)
            }
            byWord[word.id]?.include(directions, at: log.reviewedAt)
        }
        return ranked(Array(byWord.values), direction: nil)
    }

    func ranked(_ entries: [PracticeEntry], direction: PracticeDirection?) -> [PracticeEntry] {
        func evidence(_ entry: PracticeEntry) -> PracticeEntry.Evidence {
            guard let direction else { return entry.total }
            return entry.mistakes[direction] ?? .init()
        }
        return entries.filter { evidence($0).count > 0 }.sorted { left, right in
            let a = evidence(left)
            let b = evidence(right)
            if a.count != b.count { return a.count > b.count }
            if a.latest != b.latest { return a.latest > b.latest }
            return left.id.uuidString < right.id.uuidString
        }
    }

    func questions(
        from entries: [PracticeEntry], direction: PracticeDirection? = nil, page: Int = 0
    ) -> [PracticeQuestion] {
        let ordered = ranked(entries, direction: direction)
        guard page >= 0, page <= ordered.count / Self.groupLimit else { return [] }
        return ordered.dropFirst(page * Self.groupLimit).prefix(Self.groupLimit).compactMap { entry in
            guard let selected = direction ?? entry.preferredDirection else { return nil }
            return PracticeQuestion(entry: entry, direction: selected)
        }
    }
}

@ModelActor
private actor MistakeHistoryStore {
    func entries(
        source: MistakePracticeService.Source, now: Date, calendar: Calendar
    ) throws -> [PracticeEntry] {
        try Task.checkCancellation()
        let predicate: Predicate<ReviewLog>
        switch source {
        case .book(let id, let period):
            let start = period.start(now: now, calendar: calendar)
            predicate = #Predicate { log in
                log.reviewedAt >= start && log.reviewedAt <= now && log.word?.wordBook?.id == id
            }
        case .word(let id):
            predicate = #Predicate { log in log.reviewedAt <= now && log.word?.id == id }
        }
        var query = FetchDescriptor<ReviewLog>(predicate: predicate)
        query.relationshipKeyPathsForPrefetching = [\.word]
        let logs = try modelContext.fetch(query)
        try Task.checkCancellation()
        return MistakePracticeService().entries(logs: logs)
    }
}
