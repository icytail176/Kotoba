//
//  WordBookService.swift
//  Kotoba
//
//  Created by Codex on 2026/6/17.
//

import Foundation
import SwiftData

struct WordBookSummary: Identifiable, Equatable {
    let id: UUID
    let name: String
    let bookDescription: String
    let totalWordCount: Int
    let newWordCount: Int
    let learningWordCount: Int
    let reviewWordCount: Int
    let dueReviewCount: Int
    let masteredWordCount: Int
    let createdAt: Date
    let isSelected: Bool
}

struct WordBookSummaryCounts: Equatable, Sendable {
    var totalWordCount = 0
    var newWordCount = 0
    var learningWordCount = 0
    var reviewWordCount = 0
    var dueReviewCount = 0
    var masteredWordCount = 0

    var startedWordCount: Int {
        max(0, totalWordCount - newWordCount)
    }

    var reviewingWordCount: Int {
        learningWordCount + reviewWordCount
    }

    nonisolated init(
        totalWordCount: Int = 0,
        newWordCount: Int = 0,
        learningWordCount: Int = 0,
        reviewWordCount: Int = 0,
        dueReviewCount: Int = 0,
        masteredWordCount: Int = 0
    ) {
        self.totalWordCount = totalWordCount
        self.newWordCount = newWordCount
        self.learningWordCount = learningWordCount
        self.reviewWordCount = reviewWordCount
        self.dueReviewCount = dueReviewCount
        self.masteredWordCount = masteredWordCount
    }

    nonisolated mutating func include(_ word: VocabularyWord, duePolicy: StudyDuePolicy) {
        guard let progress = word.progress else {
            totalWordCount += 1
            newWordCount += 1
            return
        }
        include(state: progress.state, dueAt: progress.dueAt, duePolicy: duePolicy)
    }

    nonisolated mutating func include(state: LearningState, dueAt: Date, duePolicy: StudyDuePolicy) {
        totalWordCount += 1
        switch state {
        case .new:
            newWordCount += 1
        case .learning, .relearning:
            learningWordCount += 1
        case .review:
            reviewWordCount += 1
        case .suspended:
            masteredWordCount += 1
        }

        if duePolicy.isDue(state: state, dueAt: dueAt) {
            dueReviewCount += 1
        }
    }
}

struct WordBookRelearnSummary: Equatable {
    let name: String
    let totalWordCount: Int
    let learnedWordCount: Int
    let dueReviewCount: Int
}

struct WordBookDraft: Equatable {
    var id: UUID?
    var name = ""
    var bookDescription = ""

    init() {}

    init(wordBook: WordBook) {
        id = wordBook.id
        name = wordBook.name
        bookDescription = wordBook.bookDescription
    }
}

enum WordbookFilterValue: String, CaseIterable, Identifiable {
    case all

    var id: String { rawValue }
}

enum WordbookStatusFilter: String, CaseIterable, Identifiable, Sendable {
    case all
    case new
    case review
    case mastered
    case favorite
    case difficult

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .all: "全部"
        case .new: "未学习"
        case .review: "复习中"
        case .mastered: "已熟练"
        case .favorite: "收藏"
        case .difficult: "易错词"
        }
    }
}

enum WordbookSortOption: String, CaseIterable, Identifiable, Sendable {
    case defaultOrder
    case recentlyStudied
    case nextDue
    case lapseCount

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .defaultOrder: "默认"
        case .recentlyStudied: "最近学习"
        case .nextDue: "下次复习"
        case .lapseCount: "遗忘次数"
        }
    }
}

struct WordbookFilters: Equatable {
    static let currentWordBookValue = "__current_word_book__"

    var wordBookID = currentWordBookValue
    var searchText = ""
    var jlptLevel = WordbookFilterValue.all.rawValue
    var partOfSpeech = WordbookFilterValue.all.rawValue
    var tag = WordbookFilterValue.all.rawValue
    var favoritesOnly = false
    var status = WordbookStatusFilter.all
    var sort = WordbookSortOption.defaultOrder
}

struct WordEditorDraft: Equatable {
    var id: UUID?
    var expression = ""
    var reading = ""
    var meaningChinese = ""
    var partOfSpeech = ""
    var exampleJapanese = ""
    var exampleChinese = ""
    var jlptLevel = ""
    var tagsText = ""
    var isFavorite = false

    init() {}

    init(word: VocabularyWord) {
        id = word.id
        expression = word.japanese
        reading = word.kana
        meaningChinese = word.chineseMeaning
        partOfSpeech = word.partOfSpeech
        exampleJapanese = word.exampleJapanese
        exampleChinese = word.exampleChinese
        jlptLevel = word.jlptLevel
        tagsText = word.tags.joined(separator: ";")
        isFavorite = word.isFavorite
    }
}

struct WordbookOptionSets: Equatable {
    let wordBooks: [WordBookOption]
    let jlptLevels: [String]
    let partsOfSpeech: [String]
    let tags: [String]
}

struct WordbookFilterResult {
    let visibleWords: [VocabularyWord]
    let matchingCount: Int
    let selectedWordMatches: Bool
}

struct WordbookRowViewData: Identifiable, Equatable, Sendable {
    let id: UUID
    let expression: String
    let reading: String
    let meaningChinese: String
    let jlptLevel: String
    let partOfSpeech: String
    let learningState: LearningState?
    let isFavorite: Bool

    init(word: VocabularyWord) {
        id = word.id
        expression = word.japanese
        reading = word.kana
        meaningChinese = word.chineseMeaning
        jlptLevel = word.jlptLevel
        partOfSpeech = word.partOfSpeech
        learningState = word.progress?.state
        isFavorite = word.isFavorite
    }

    var learningStateDisplayName: String {
        learningState?.displayName ?? "-"
    }
}

struct WordbookPage: Equatable, Sendable {
    let rows: [WordbookRowViewData]
    let matchingCount: Int
    let isMatchingCountExact: Bool
    let hasNextPage: Bool
}

struct WordBookOption: Identifiable, Equatable {
    let id: UUID
    let name: String
}

enum WordbookValidationError: LocalizedError, Equatable {
    case missingRequiredFields([String])
    case duplicateWord

    var errorDescription: String? {
        switch self {
        case .missingRequiredFields(let fields):
            return "\(fields.joined(separator: "、")) 必填。"
        case .duplicateWord:
            return "该词书中已存在相同单词和读音。"
        }
    }
}

@MainActor
struct WordbookService {
    private let partOfSpeechTokenizer = PartOfSpeechTokenizer()
    private let saveChanges: (ModelContext) throws -> Void

    init(saveChanges: @escaping (ModelContext) throws -> Void = { try $0.save() }) {
        self.saveChanges = saveChanges
    }

    func fetchWords(in context: ModelContext, wordBookID: UUID? = nil) throws -> [VocabularyWord] {
        var descriptor: FetchDescriptor<VocabularyWord>
        if let wordBookID {
            descriptor = FetchDescriptor<VocabularyWord>(
                predicate: #Predicate { word in
                    word.wordBook?.id == wordBookID && !word.isArchived
                },
                sortBy: [
                    SortDescriptor(\.japanese, order: .forward),
                    SortDescriptor(\.kana, order: .forward)
                ]
            )
        } else {
            descriptor = FetchDescriptor<VocabularyWord>(
                predicate: #Predicate { word in
                    !word.isArchived
                },
                sortBy: [
                    SortDescriptor(\.japanese, order: .forward),
                    SortDescriptor(\.kana, order: .forward)
                ]
            )
        }
        descriptor.includePendingChanges = true
        return try context.fetch(descriptor)
    }

    func fetchPreviewWords(
        in context: ModelContext,
        wordBookID: UUID,
        limit: Int
    ) throws -> [VocabularyWord] {
        var descriptor = FetchDescriptor<VocabularyWord>(
            predicate: #Predicate { word in
                word.wordBook?.id == wordBookID && !word.isArchived
            },
            sortBy: [
                SortDescriptor(\.japanese, order: .forward),
                SortDescriptor(\.kana, order: .forward)
            ]
        )
        descriptor.fetchLimit = max(0, limit)
        descriptor.includePendingChanges = true
        return try context.fetch(descriptor)
    }

    func fetchWord(
        id: UUID,
        in context: ModelContext
    ) throws -> VocabularyWord? {
        var descriptor = FetchDescriptor<VocabularyWord>(
            predicate: #Predicate { word in
                word.id == id && !word.isArchived
            }
        )
        descriptor.fetchLimit = 1
        descriptor.includePendingChanges = true
        let words = try context.fetch(descriptor)
        PerformanceTrace.fetch("Wordbook detail fetch", count: words.count)
        return words.first
    }

    func fetchReviewLogs(
        for wordID: UUID,
        in context: ModelContext,
        limit: Int? = 10
    ) throws -> (logs: [ReviewLog], totalCount: Int) {
        let predicate = #Predicate<ReviewLog> { log in
            log.word?.id == wordID
        }
        var descriptor = FetchDescriptor<ReviewLog>(
            predicate: predicate,
            sortBy: [SortDescriptor(\.reviewedAt, order: .reverse)]
        )
        if let limit {
            descriptor.fetchLimit = max(0, limit)
        }
        descriptor.includePendingChanges = true

        let logs = try context.fetch(descriptor)
        let totalCount = try context.fetchCount(FetchDescriptor<ReviewLog>(predicate: predicate))
        PerformanceTrace.fetch("Word detail ReviewLog fetch", count: logs.count)
        return (logs, totalCount)
    }

    func fetchWordPage(
        in context: ModelContext,
        scopedWordBookID: UUID?,
        filters: WordbookFilters,
        offset: Int,
        limit: Int
    ) throws -> WordbookPage {
        let offset = max(0, offset)
        let limit = max(1, limit)
        let needsPostFetchFilter = needsPostFetchFilter(filters)

        if needsPostFetchFilter {
            return try fetchPostFilteredWordPage(
                in: context,
                scopedWordBookID: scopedWordBookID,
                filters: filters,
                offset: offset,
                limit: limit
            )
        }

        var pageDescriptor = makeWordPageDescriptor(
            scopedWordBookID: scopedWordBookID,
            filters: filters
        )
        pageDescriptor.fetchOffset = offset
        pageDescriptor.fetchLimit = limit

        let words = try context.fetch(pageDescriptor)
        PerformanceTrace.fetch("Wordbook page fetch", count: words.count)

        let matchingCount = try context.fetchCount(
            makeWordPageDescriptor(scopedWordBookID: scopedWordBookID, filters: filters)
        )
        PerformanceTrace.fetch("Wordbook page count", count: matchingCount)

        return WordbookPage(
            rows: words.map(WordbookRowViewData.init),
            matchingCount: matchingCount,
            isMatchingCountExact: true,
            hasNextPage: offset + words.count < matchingCount
        )
    }

    func makeOptionSets(
        in context: ModelContext,
        scopedWordBookID: UUID?,
        wordBooks: [WordBook] = []
    ) throws -> WordbookOptionSets {
        var descriptor: FetchDescriptor<VocabularyWord>
        if let scopedWordBookID {
            descriptor = FetchDescriptor<VocabularyWord>(predicate: #Predicate { word in
                word.wordBook?.id == scopedWordBookID && !word.isArchived
            })
        } else {
            descriptor = FetchDescriptor<VocabularyWord>(predicate: #Predicate { word in
                !word.isArchived
            })
        }
        descriptor.propertiesToFetch = [\.jlptLevel, \.partOfSpeech, \.tags]
        descriptor.includePendingChanges = true
        let words = try context.fetch(descriptor)
        PerformanceTrace.fetch("Wordbook option set fetch", count: words.count)

        return PerformanceTrace.measure("Wordbook option set summary") {
            makeOptionSets(from: words, wordBooks: wordBooks)
        }
    }

    func filter(
        _ words: [VocabularyWord],
        using filters: WordbookFilters,
        currentWordBookID: UUID?
    ) -> [VocabularyWord] {
        let searchText = normalizedSearchText(filters.searchText)

        return words.filter {
            matches($0, using: filters, currentWordBookID: currentWordBookID, searchText: searchText)
        }
    }

    func filterResult(
        _ words: [VocabularyWord],
        using filters: WordbookFilters,
        currentWordBookID: UUID?,
        visibleLimit: Int,
        selectedWordID: UUID?
    ) -> WordbookFilterResult {
        let searchText = normalizedSearchText(filters.searchText)
        let visibleLimit = max(0, visibleLimit)
        var visibleWords: [VocabularyWord] = []
        var matchingCount = 0
        var selectedWordMatches = selectedWordID == nil

        visibleWords.reserveCapacity(min(words.count, visibleLimit))

        for word in words where matches(word, using: filters, currentWordBookID: currentWordBookID, searchText: searchText) {
            matchingCount += 1

            if word.id == selectedWordID {
                selectedWordMatches = true
            }

            if visibleWords.count < visibleLimit {
                visibleWords.append(word)
            }
        }

        return WordbookFilterResult(
            visibleWords: visibleWords,
            matchingCount: matchingCount,
            selectedWordMatches: selectedWordMatches
        )
    }

    func makeOptionSets(from words: [VocabularyWord], wordBooks: [WordBook] = []) -> WordbookOptionSets {
        let jlptLevels = sortedUnique(words.map(\.jlptLevel))
        let partsOfSpeech = sortedUnique(words.flatMap { partOfSpeechTokenizer.tokens(from: $0.partOfSpeech) })
        let tags = sortedUnique(words.flatMap(\.tags))

        return WordbookOptionSets(
            wordBooks: wordBooks.map { WordBookOption(id: $0.id, name: $0.name) },
            jlptLevels: jlptLevels,
            partsOfSpeech: partsOfSpeech,
            tags: tags
        )
    }

    @discardableResult
    func createWord(
        from draft: WordEditorDraft,
        wordBook: WordBook,
        in context: ModelContext,
        now: Date = Date()
    ) throws -> VocabularyWord {
        let sanitizedDraft = try validateAndSanitize(draft)
        try ensureNoDuplicate(
            expression: sanitizedDraft.expression,
            reading: sanitizedDraft.reading,
            wordBookID: wordBook.id,
            excluding: nil,
            in: context
        )
        let word = VocabularyWord(
            japanese: sanitizedDraft.expression,
            kana: sanitizedDraft.reading,
            chineseMeaning: sanitizedDraft.meaningChinese,
            partOfSpeech: partOfSpeechTokenizer.normalized(sanitizedDraft.partOfSpeech),
            jlptLevel: sanitizedDraft.jlptLevel,
            exampleJapanese: sanitizedDraft.exampleJapanese,
            exampleChinese: sanitizedDraft.exampleChinese,
            tags: parseTags(sanitizedDraft.tagsText),
            createdAt: now,
            updatedAt: now,
            isFavorite: sanitizedDraft.isFavorite,
            wordBook: wordBook
        )
        word.progress = LearningProgress(
            state: .new,
            dueAt: now,
            createdAt: now,
            updatedAt: now,
            word: word
        )
        do {
            context.insert(word)
            try context.save()
        } catch {
            context.rollback()
            throw error
        }

        return word
    }

    func updateWord(_ word: VocabularyWord, from draft: WordEditorDraft, in context: ModelContext, now: Date = Date()) throws {
        do {
            let sanitizedDraft = try validateAndSanitize(draft)
            try ensureNoDuplicate(
                expression: sanitizedDraft.expression,
                reading: sanitizedDraft.reading,
                wordBookID: word.wordBook?.id,
                excluding: word.id,
                in: context
            )
            let oldIdentity = VocabularyWordImportKey(expression: word.japanese, reading: word.kana)
            let newIdentity = VocabularyWordImportKey(
                expression: sanitizedDraft.expression,
                reading: sanitizedDraft.reading
            )
            word.japanese = sanitizedDraft.expression
            word.kana = sanitizedDraft.reading
            word.chineseMeaning = sanitizedDraft.meaningChinese
            word.partOfSpeech = partOfSpeechTokenizer.normalized(sanitizedDraft.partOfSpeech)
            word.exampleJapanese = sanitizedDraft.exampleJapanese
            word.exampleChinese = sanitizedDraft.exampleChinese
            word.jlptLevel = sanitizedDraft.jlptLevel
            word.tags = parseTags(sanitizedDraft.tagsText)
            word.isFavorite = sanitizedDraft.isFavorite
            if oldIdentity != newIdentity {
                word.loanwordSourceTerm = nil
                word.loanwordSourceLanguageCode = nil
                word.loanwordIsWasei = false
                word.loanwordIsPartial = false
            }
            word.updatedAt = now
            try context.save()
        } catch {
            context.rollback()
            throw error
        }
    }

    func deleteWord(_ word: VocabularyWord, in context: ModelContext) throws {
        do {
            context.delete(word)
            try context.save()
        } catch {
            context.rollback()
            throw error
        }
    }

    func resetProgress(for word: VocabularyWord, in context: ModelContext, now: Date = Date()) throws {
        do {
            if let progress = word.progress {
                progress.state = .new
                progress.dueAt = now
                progress.intervalDays = 0
                progress.reviewCount = 0
                progress.lapseCount = 0
                progress.lastReviewedAt = nil
                progress.updatedAt = now
            } else {
                word.progress = LearningProgress(
                    state: .new,
                    dueAt: now,
                    createdAt: now,
                    updatedAt: now,
                    word: word
                )
            }

            for log in Array(word.reviewLogs) {
                context.delete(log)
            }
            try saveChanges(context)
            StudyStatisticsService.invalidateCache()
        } catch {
            context.rollback()
            throw error
        }
    }

    func validateAndSanitize(_ draft: WordEditorDraft) throws -> WordEditorDraft {
        var sanitizedDraft = draft
        sanitizedDraft.expression = draft.expression.trimmingCharacters(in: .whitespacesAndNewlines)
        sanitizedDraft.reading = draft.reading.trimmingCharacters(in: .whitespacesAndNewlines)
        sanitizedDraft.meaningChinese = draft.meaningChinese.trimmingCharacters(in: .whitespacesAndNewlines)
        sanitizedDraft.partOfSpeech = partOfSpeechTokenizer.normalized(draft.partOfSpeech)
        sanitizedDraft.exampleJapanese = draft.exampleJapanese.trimmingCharacters(in: .whitespacesAndNewlines)
        sanitizedDraft.exampleChinese = draft.exampleChinese.trimmingCharacters(in: .whitespacesAndNewlines)
        sanitizedDraft.jlptLevel = draft.jlptLevel.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        sanitizedDraft.tagsText = draft.tagsText.trimmingCharacters(in: .whitespacesAndNewlines)

        var missingFields: [String] = []
        if sanitizedDraft.expression.isEmpty {
            missingFields.append("日语单词")
        }
        if sanitizedDraft.reading.isEmpty {
            missingFields.append("假名")
        }
        if sanitizedDraft.meaningChinese.isEmpty {
            missingFields.append("中文释义")
        }

        if !missingFields.isEmpty {
            throw WordbookValidationError.missingRequiredFields(missingFields)
        }

        return sanitizedDraft
    }

    private func ensureNoDuplicate(
        expression: String,
        reading: String,
        wordBookID: UUID?,
        excluding currentWordID: UUID?,
        in context: ModelContext
    ) throws {
        guard let wordBookID else { return }
        let descriptor = FetchDescriptor<VocabularyWord>(predicate: #Predicate { word in
            word.wordBook?.id == wordBookID && !word.isArchived
        })
        let requestedKey = VocabularyWordImportKey(expression: expression, reading: reading)
        let hasDuplicate = try context.fetch(descriptor).contains { word in
            word.id != currentWordID
                && VocabularyWordImportKey(expression: word.japanese, reading: word.kana) == requestedKey
        }
        if hasDuplicate { throw WordbookValidationError.duplicateWord }
    }

    private func parseTags(_ rawValue: String) -> [String] {
        var seenTags = Set<String>()
        var tags: [String] = []

        for tag in rawValue.split(separator: ";", omittingEmptySubsequences: true) {
            let trimmedTag = tag.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedTag.isEmpty, !seenTags.contains(trimmedTag) else {
                continue
            }

            seenTags.insert(trimmedTag)
            tags.append(trimmedTag)
        }

        return tags
    }

    private func sortedUnique(_ values: [String]) -> [String] {
        Array(
            Set(
                values
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
            )
        )
        .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    private func matches(
        _ word: VocabularyWord,
        using filters: WordbookFilters,
        currentWordBookID: UUID?,
        searchText: String
    ) -> Bool {
        guard !word.isArchived else {
            return false
        }

        switch filters.wordBookID {
        case WordbookFilterValue.all.rawValue:
            break
        case WordbookFilters.currentWordBookValue:
            guard let currentWordBookID, word.wordBook?.id == currentWordBookID else {
                return false
            }
        default:
            guard let filterWordBookID = UUID(uuidString: filters.wordBookID),
                  word.wordBook?.id == filterWordBookID else {
                return false
            }
        }

        if filters.jlptLevel != WordbookFilterValue.all.rawValue, word.jlptLevel != filters.jlptLevel {
            return false
        }
        if filters.favoritesOnly, !word.isFavorite {
            return false
        }
        return matchesPostFetchFilters(word, using: filters, searchText: searchText)
    }

    private func fetchPostFilteredWordPage(
        in context: ModelContext,
        scopedWordBookID: UUID?,
        filters: WordbookFilters,
        offset: Int,
        limit: Int
    ) throws -> WordbookPage {
        // Search and derived states cannot all be expressed safely as SwiftData
        // predicates. Fetch the scoped candidate set once, then filter it in
        // memory so a 4,000-word book never performs a fetch per row.
        var descriptor = makeWordPageDescriptor(scopedWordBookID: scopedWordBookID, filters: filters)
        if filters.sort != .defaultOrder {
            // Derived sort keys require all matches, but only one sort is necessary.
            descriptor.sortBy = []
        }
        if filters.sort != .defaultOrder || ![.all, .favorite].contains(filters.status) {
            descriptor.relationshipKeyPathsForPrefetching = [\.progress]
        }
        let candidates = try context.fetch(descriptor)
        PerformanceTrace.fetch("Wordbook post-filter candidate fetch", count: candidates.count)

        let searchText = normalizedSearchText(filters.searchText)
        let filterStart = ContinuousClock.now
        var matchingCount = 0
        var matches: [VocabularyWord] = []
        for word in candidates where matchesPostFetchFilters(word, using: filters, searchText: searchText) {
            // In database order we can count all matches while retaining just this page.
            if filters.sort != .defaultOrder || (matchingCount >= offset && matches.count < limit) {
                matches.append(word)
            }
            matchingCount += 1
        }
        if filters.sort != .defaultOrder {
            matches = Array(sorted(matches, by: filters.sort).dropFirst(offset).prefix(limit))
        }
        PerformanceTrace.record(
            "Wordbook post-fetch filter",
            elapsed: filterStart.duration(to: .now)
        )
        return WordbookPage(
            rows: matches.map(WordbookRowViewData.init),
            matchingCount: matchingCount,
            isMatchingCountExact: true,
            hasNextPage: offset < matchingCount - matches.count
        )
    }

    private func makeWordPageDescriptor(
        scopedWordBookID: UUID?,
        filters: WordbookFilters
    ) -> FetchDescriptor<VocabularyWord> {
        let jlptLevel = filters.jlptLevel
        let hasJLPTLevel = jlptLevel != WordbookFilterValue.all.rawValue
        let favoritesOnly = filters.favoritesOnly || filters.status == .favorite
        let sortBy = [
            SortDescriptor(\VocabularyWord.japanese, order: .forward),
            SortDescriptor(\VocabularyWord.kana, order: .forward)
        ]

        var descriptor: FetchDescriptor<VocabularyWord>
        if let scopedWordBookID {
            switch (hasJLPTLevel, favoritesOnly) {
            case (true, true):
                descriptor = FetchDescriptor<VocabularyWord>(
                    predicate: #Predicate { word in
                        word.wordBook?.id == scopedWordBookID
                            && !word.isArchived
                            && word.jlptLevel == jlptLevel
                            && word.isFavorite
                    },
                    sortBy: sortBy
                )
            case (true, false):
                descriptor = FetchDescriptor<VocabularyWord>(
                    predicate: #Predicate { word in
                        word.wordBook?.id == scopedWordBookID
                            && !word.isArchived
                            && word.jlptLevel == jlptLevel
                    },
                    sortBy: sortBy
                )
            case (false, true):
                descriptor = FetchDescriptor<VocabularyWord>(
                    predicate: #Predicate { word in
                        word.wordBook?.id == scopedWordBookID
                            && !word.isArchived
                            && word.isFavorite
                    },
                    sortBy: sortBy
                )
            case (false, false):
                descriptor = FetchDescriptor<VocabularyWord>(
                    predicate: #Predicate { word in
                        word.wordBook?.id == scopedWordBookID && !word.isArchived
                    },
                    sortBy: sortBy
                )
            }
        } else {
            switch (hasJLPTLevel, favoritesOnly) {
            case (true, true):
                descriptor = FetchDescriptor<VocabularyWord>(
                    predicate: #Predicate { word in
                        !word.isArchived
                            && word.jlptLevel == jlptLevel
                            && word.isFavorite
                    },
                    sortBy: sortBy
                )
            case (true, false):
                descriptor = FetchDescriptor<VocabularyWord>(
                    predicate: #Predicate { word in
                        !word.isArchived && word.jlptLevel == jlptLevel
                    },
                    sortBy: sortBy
                )
            case (false, true):
                descriptor = FetchDescriptor<VocabularyWord>(
                    predicate: #Predicate { word in
                        !word.isArchived && word.isFavorite
                    },
                    sortBy: sortBy
                )
            case (false, false):
                descriptor = FetchDescriptor<VocabularyWord>(
                    predicate: #Predicate { word in
                        !word.isArchived
                    },
                    sortBy: sortBy
                )
            }
        }
        descriptor.includePendingChanges = true
        return descriptor
    }

    private func needsPostFetchFilter(_ filters: WordbookFilters) -> Bool {
        !filters.searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || filters.tag != WordbookFilterValue.all.rawValue
            || filters.partOfSpeech != WordbookFilterValue.all.rawValue
            || ![.all, .favorite].contains(filters.status)
            || filters.sort != .defaultOrder
    }

    private func matchesPostFetchFilters(
        _ word: VocabularyWord,
        using filters: WordbookFilters,
        searchText: String
    ) -> Bool {
        if filters.partOfSpeech != WordbookFilterValue.all.rawValue,
           !partOfSpeechTokenizer.containsToken(filters.partOfSpeech, in: word.partOfSpeech) {
            return false
        }

        if filters.tag != WordbookFilterValue.all.rawValue,
           !word.tags.contains(filters.tag) {
            return false
        }

        return matchesStatus(word, status: filters.status)
            && (searchText.isEmpty || matchesSearch(word, normalizedQuery: searchText))
    }

    private func normalizedSearchText(_ value: String) -> String {
        value
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .precomposedStringWithCompatibilityMapping
            .folding(
                options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
                locale: Locale(identifier: "en_US_POSIX")
            )
    }

    private func matchesSearch(_ word: VocabularyWord, normalizedQuery: String) -> Bool {
        func matches(_ text: String) -> Bool {
            normalizedSearchText(text).contains(normalizedQuery)
        }
        return matches(word.japanese)
            || matches(word.kana)
            || matches(word.chineseMeaning)
            || word.loanwordSourceTerm.map(matches) == true
            || matches(JapaneseRomajiFormatter.string(from: word.kana))
    }

    private func matchesStatus(_ word: VocabularyWord, status: WordbookStatusFilter) -> Bool {
        switch status {
        case .all:
            return true
        case .new:
            return word.progress == nil || word.progress?.state == .new
        case .review:
            return LearningStatePresentation.isReviewing(word.progress?.state)
        case .mastered:
            return word.progress?.state == .suspended
        case .favorite:
            return word.isFavorite
        case .difficult:
            return (word.progress?.lapseCount ?? 0) >= 2
        }
    }

    func sorted(_ words: [VocabularyWord], by option: WordbookSortOption) -> [VocabularyWord] {
        guard option != .defaultOrder else { return words }

        return words.sorted { lhs, rhs in
            switch option {
            case .defaultOrder:
                return false
            case .recentlyStudied:
                switch (lhs.progress?.lastReviewedAt, rhs.progress?.lastReviewedAt) {
                case let (.some(lhsDate), .some(rhsDate)) where lhsDate != rhsDate:
                    return lhsDate > rhsDate
                case (.some, .none):
                    return true
                case (.none, .some):
                    return false
                default:
                    return defaultWordOrder(lhs, rhs)
                }
            case .nextDue:
                let lhsDue = meaningfulDueDate(for: lhs)
                let rhsDue = meaningfulDueDate(for: rhs)
                switch (lhsDue, rhsDue) {
                case let (.some(lhsDate), .some(rhsDate)) where lhsDate != rhsDate:
                    return lhsDate < rhsDate
                case (.some, .none):
                    return true
                case (.none, .some):
                    return false
                default:
                    return defaultWordOrder(lhs, rhs)
                }
            case .lapseCount:
                let lhsCount = lhs.progress?.lapseCount ?? 0
                let rhsCount = rhs.progress?.lapseCount ?? 0
                if lhsCount != rhsCount {
                    return lhsCount > rhsCount
                }
                return defaultWordOrder(lhs, rhs)
            }
        }
    }

    private func meaningfulDueDate(for word: VocabularyWord) -> Date? {
        guard let progress = word.progress,
              [.learning, .relearning, .review].contains(progress.state) else {
            return nil
        }
        return progress.dueAt
    }

    private func defaultWordOrder(_ lhs: VocabularyWord, _ rhs: VocabularyWord) -> Bool {
        if lhs.japanese != rhs.japanese {
            return lhs.japanese < rhs.japanese
        }
        if lhs.kana != rhs.kana {
            return lhs.kana < rhs.kana
        }
        return lhs.id.uuidString < rhs.id.uuidString
    }

    func setFavorite(
        _ isFavorite: Bool,
        for word: VocabularyWord,
        in context: ModelContext,
        now: Date = Date()
    ) throws {
        let previousValue = word.isFavorite
        let previousUpdatedAt = word.updatedAt
        do {
            word.isFavorite = isFavorite
            word.updatedAt = now
            try context.save()
        } catch {
            context.rollback()
            word.isFavorite = previousValue
            word.updatedAt = previousUpdatedAt
            throw error
        }
    }
}

enum WordBookValidationError: LocalizedError, Equatable {
    case missingName
    case notFound
    case builtInWordBookCannotBeModified
    case builtInWordBookCannotBeDeleted

    var errorDescription: String? {
        switch self {
        case .missingName:
            return "词书名称必填。"
        case .notFound:
            return "所选词书已不存在，请重新选择词书。"
        case .builtInWordBookCannotBeModified:
            return "内置词书不能重命名。"
        case .builtInWordBookCannotBeDeleted:
            return "内置词书不能删除。"
        }
    }
}

@MainActor
struct WordBookService {
    static let migratedDefaultBookName = "默认词书"
    private static let builtInDisplayOrder = [
        "JLPT N5",
        "JLPT N4",
        "JLPT N3",
        "JLPT N2",
        "JLPT N1"
    ]

    func migrateLegacyWordsIfNeeded(in context: ModelContext, now: Date = Date()) throws {
        let legacyWords = try context.fetch(FetchDescriptor<VocabularyWord>(
            predicate: #Predicate { $0.wordBook == nil }
        ))

        guard !legacyWords.isEmpty else {
            return
        }

        let wordBook = try migratedDefaultBook(in: context, now: now)
        for word in legacyWords {
            // SwiftData maintains the inverse WordBook.words relationship.
            word.wordBook = wordBook
        }

        wordBook.updatedAt = now
        try context.save()
    }

    func fetchWordBook(id: UUID, in context: ModelContext) throws -> WordBook? {
        var descriptor = FetchDescriptor<WordBook>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        return try context.fetch(descriptor).first
    }

    func fetchWordBooks(in context: ModelContext) throws -> [WordBook] {
        let descriptor = FetchDescriptor<WordBook>(
            sortBy: [
                SortDescriptor(\.createdAt, order: .forward),
                SortDescriptor(\.name, order: .forward)
            ]
        )
        let books = try context.fetch(descriptor).sorted(by: compareWordBooksForDisplay)
        PerformanceTrace.fetch("WordBookService wordbook fetch", count: books.count)
        return books
    }

    func basicSummaries(
        for books: [WordBook],
        selectedIDString: String?
    ) -> [WordBookSummary] {
        let selectedID = selectedIDString.flatMap(UUID.init(uuidString:))
        return books.map { book in
            summary(for: book, selectedID: selectedID, counts: WordBookSummaryCounts())
        }
    }

    func fetchPreviewWords(
        in context: ModelContext,
        wordBookID: UUID,
        limit: Int
    ) throws -> [VocabularyWord] {
        var descriptor = FetchDescriptor<VocabularyWord>(
            predicate: #Predicate { word in
                word.wordBook?.id == wordBookID && !word.isArchived
            },
            sortBy: [
                SortDescriptor(\.japanese, order: .forward),
                SortDescriptor(\.kana, order: .forward)
            ]
        )
        descriptor.fetchLimit = max(0, limit)
        descriptor.includePendingChanges = true
        return try context.fetch(descriptor)
    }

    func resolveSelectedWordBook(
        in context: ModelContext,
        selectedIDString: String?
    ) throws -> WordBook? {
        let books = try fetchWordBooks(in: context)
        guard !books.isEmpty else {
            return nil
        }

        if let selectedIDString,
           let selectedID = UUID(uuidString: selectedIDString),
           let selectedBook = books.first(where: { $0.id == selectedID }) {
            return selectedBook
        }

        return books.first
    }

    func summaries(
        in context: ModelContext,
        selectedIDString: String?,
        now: Date = Date()
    ) throws -> [WordBookSummary] {
        let books = try fetchWordBooks(in: context)
        return try summaries(for: books, in: context, selectedIDString: selectedIDString, now: now)
    }

    func summaries(
        for books: [WordBook],
        in context: ModelContext,
        selectedIDString: String?,
        now: Date = Date()
    ) throws -> [WordBookSummary] {
        let selectedID = selectedIDString.flatMap(UUID.init(uuidString:))
        var descriptor = FetchDescriptor<VocabularyWord>(predicate: #Predicate { !$0.isArchived })
        descriptor.relationshipKeyPathsForPrefetching = [\.wordBook, \.progress]
        let words = try context.fetch(descriptor)
        let duePolicy = StudyDuePolicy(now: now)
        PerformanceTrace.fetch("WordBookService global summary word fetch", count: words.count)
        var countsByWordBookID: [UUID: WordBookSummaryCounts] = [:]

        for word in words {
            guard let wordBookID = word.wordBook?.id else {
                continue
            }

            countsByWordBookID[wordBookID, default: WordBookSummaryCounts()]
                .include(word, duePolicy: duePolicy)
        }

        return books.map { book in
            summary(for: book, selectedID: selectedID, counts: countsByWordBookID[book.id] ?? WordBookSummaryCounts())
        }
    }

    nonisolated func summaryCounts(
        in container: ModelContainer,
        wordBookID: UUID?,
        now: Date = Date()
    ) async throws -> WordBookSummaryCounts {
        let store = WordBookSummarySnapshotStore(modelContainer: container)
        return try await store.summaryCounts(wordBookID: wordBookID, now: now)
    }

    func summary(
        for book: WordBook,
        selectedID: UUID?,
        counts: WordBookSummaryCounts
    ) -> WordBookSummary {
        WordBookSummary(
            id: book.id,
            name: book.name,
            bookDescription: book.bookDescription,
            totalWordCount: counts.totalWordCount,
            newWordCount: counts.newWordCount,
            learningWordCount: counts.learningWordCount,
            reviewWordCount: counts.reviewWordCount,
            dueReviewCount: counts.dueReviewCount,
            masteredWordCount: counts.masteredWordCount,
            createdAt: book.createdAt,
            isSelected: selectedID == book.id
        )
    }

    func summary(
        for book: WordBook,
        selectedID: UUID?,
        now: Date = Date()
    ) -> WordBookSummary {
        let duePolicy = StudyDuePolicy(now: now)
        var counts = WordBookSummaryCounts()
        for word in book.words where !word.isArchived {
            counts.include(word, duePolicy: duePolicy)
        }
        return summary(for: book, selectedID: selectedID, counts: counts)
    }

    @discardableResult
    func createWordBook(
        from draft: WordBookDraft,
        in context: ModelContext,
        now: Date = Date()
    ) throws -> WordBook {
        let sanitizedDraft = try validateAndSanitize(draft)
        let wordBook = WordBook(
            name: sanitizedDraft.name,
            bookDescription: sanitizedDraft.bookDescription,
            createdAt: now,
            updatedAt: now
        )

        do {
            context.insert(wordBook)
            try context.save()
            return wordBook
        } catch {
            context.rollback()
            throw error
        }
    }

    func updateWordBook(
        _ wordBook: WordBook,
        from draft: WordBookDraft,
        in context: ModelContext,
        now: Date = Date()
    ) throws {
        do {
            guard !wordBook.isBuiltIn else {
                throw WordBookValidationError.builtInWordBookCannotBeModified
            }
            let sanitizedDraft = try validateAndSanitize(draft)
            wordBook.name = sanitizedDraft.name
            wordBook.bookDescription = sanitizedDraft.bookDescription
            wordBook.updatedAt = now
            try context.save()
        } catch {
            context.rollback()
            throw error
        }
    }

    func deleteWordBook(_ wordBook: WordBook, in context: ModelContext) throws {
        do {
            guard !wordBook.isBuiltIn else {
                throw WordBookValidationError.builtInWordBookCannotBeDeleted
            }
            // Cascade only through this book's words. Unlinked records may belong to other imports.
            context.delete(wordBook)
            try context.save()
        } catch {
            context.rollback()
            throw error
        }
    }

    func relearnSummary(for wordBook: WordBook, now: Date = Date()) -> WordBookRelearnSummary {
        let counts = summary(for: wordBook, selectedID: nil, now: now)
        return WordBookRelearnSummary(
            name: wordBook.name,
            totalWordCount: counts.totalWordCount,
            learnedWordCount: counts.totalWordCount - counts.newWordCount,
            dueReviewCount: counts.dueReviewCount
        )
    }

    func resetLearningProgress(
        for wordBook: WordBook,
        in context: ModelContext,
        now: Date = Date()
    ) throws {
        do {
            for word in wordBook.words where !word.isArchived {
                let progress: LearningProgress
                if let existingProgress = word.progress {
                    progress = existingProgress
                } else {
                    progress = LearningProgress(
                        state: .new,
                        dueAt: now,
                        createdAt: now,
                        updatedAt: now,
                        word: word
                    )
                    word.progress = progress
                }

                progress.state = .new
                progress.dueAt = now
                progress.intervalDays = 0
                progress.reviewCount = 0
                progress.lapseCount = 0
                progress.lastReviewedAt = nil
                progress.updatedAt = now
                word.updatedAt = now
            }

            wordBook.updatedAt = now
            try context.save()
        } catch {
            context.rollback()
            throw error
        }
    }

    func validateAndSanitize(_ draft: WordBookDraft) throws -> WordBookDraft {
        var sanitizedDraft = draft
        sanitizedDraft.name = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
        sanitizedDraft.bookDescription = draft.bookDescription.trimmingCharacters(in: .whitespacesAndNewlines)

        if sanitizedDraft.name.isEmpty {
            throw WordBookValidationError.missingName
        }

        return sanitizedDraft
    }

    private func migratedDefaultBook(in context: ModelContext, now: Date) throws -> WordBook {
        let books = try fetchWordBooks(in: context)
        if let existingBook = books.first(where: { $0.name == Self.migratedDefaultBookName }) {
            return existingBook
        }

        let wordBook = WordBook(
            name: Self.migratedDefaultBookName,
            bookDescription: "从旧版本自动迁移的本地词条。",
            createdAt: now,
            updatedAt: now
        )
        context.insert(wordBook)
        return wordBook
    }

    private func compareWordBooksForDisplay(_ lhs: WordBook, _ rhs: WordBook) -> Bool {
        let lhsBuiltInIndex = Self.builtInDisplayOrder.firstIndex(of: lhs.name)
        let rhsBuiltInIndex = Self.builtInDisplayOrder.firstIndex(of: rhs.name)

        switch (lhs.isBuiltIn ? lhsBuiltInIndex : nil, rhs.isBuiltIn ? rhsBuiltInIndex : nil) {
        case let (.some(lhsIndex), .some(rhsIndex)):
            return lhsIndex < rhsIndex
        case (.some, .none):
            return true
        case (.none, .some):
            return false
        case (.none, .none):
            if lhs.createdAt != rhs.createdAt {
                return lhs.createdAt < rhs.createdAt
            }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }
}

@ModelActor
actor WordBookSummarySnapshotStore {
    func summaryCounts(wordBookID: UUID?, now: Date) throws -> WordBookSummaryCounts {
        var descriptor: FetchDescriptor<VocabularyWord>
        if let wordBookID {
            descriptor = FetchDescriptor<VocabularyWord>(
                predicate: #Predicate { word in
                    word.wordBook?.id == wordBookID && !word.isArchived
                }
            )
        } else {
            descriptor = FetchDescriptor<VocabularyWord>(
                predicate: #Predicate { word in
                    !word.isArchived
                }
            )
        }
        descriptor.relationshipKeyPathsForPrefetching = [\.progress]
        let words = try modelContext.fetch(descriptor)
        let duePolicy = StudyDuePolicy(now: now)
        PerformanceTrace.fetch("WordBookService async summary VocabularyWord fetch", count: words.count)

        let start = ContinuousClock.now
        var counts = WordBookSummaryCounts()
        for word in words {
            counts.include(word, duePolicy: duePolicy)
        }
        PerformanceTrace.record(
            "WordBookService async summary group",
            elapsed: start.duration(to: .now)
        )

        return counts
    }
}
