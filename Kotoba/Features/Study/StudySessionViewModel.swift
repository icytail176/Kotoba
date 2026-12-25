import Combine
import Foundation
import SwiftData

@MainActor
final class StudySessionViewModel: ObservableObject {
    private struct PendingRatingAttempt {
        enum Kind {
            case formal(ReviewRating)
            case reinforcementMastered
        }

        let kind: Kind
        let itemID: UUID
        let now: Date
    }

    enum SpellingOutcome: Equatable {
        case correct, correctedAfterRetry, correctedAfterHint, notRequired

        var title: String {
            switch self {
            case .correct: return "拼写一次通过"
            case .correctedAfterRetry: return "重练通过"
            case .correctedAfterHint: return "使用提示后重练通过"
            case .notRequired: return "不适用"
            }
        }
    }

    struct WordSessionResult: Identifiable, Equatable {
        let id: UUID
        let expression: String
        let reading: String
        let meaningChinese: String
        let cardRating: ReviewRating
        var cardRetryCount: Int
        var isMastered: Bool
        var expressionRequiresSpelling: Bool
        var expressionWrongCount: Int
        var expressionUsedHint: Bool
        var expressionRequeueCount: Int
        var expressionPassedFirstTry: Bool
        var readingRequiresSpelling: Bool
        var readingWrongCount: Int
        var readingRequeueCount: Int
        var readingPassedFirstTry: Bool
        var nextState: LearningState
        var nextReviewAt: Date
        var intervalDays: Int

        var cardRatingTitle: String {
            if isMastered { return "熟练" }
            switch cardRating {
            case .again: return "忘记"
            case .hard: return "模糊"
            case .good: return "认识"
            case .easy: return "熟练"
            }
        }

        var expressionSpellingOutcome: SpellingOutcome {
            guard expressionRequiresSpelling else { return .notRequired }
            if expressionPassedFirstTry { return .correct }
            return expressionUsedHint ? .correctedAfterHint : .correctedAfterRetry
        }

        var readingSpellingOutcome: SpellingOutcome {
            guard readingRequiresSpelling else { return .notRequired }
            return readingPassedFirstTry ? .correct : .correctedAfterRetry
        }

        init(
            word: VocabularyWord,
            cardRating: ReviewRating,
            requiresExpressionSpelling: Bool = false,
            requiresReadingSpelling: Bool = false,
            nextReviewAt: Date
        ) {
            id = word.id
            expression = word.japanese
            reading = word.kana
            meaningChinese = word.chineseMeaning
            self.cardRating = cardRating
            cardRetryCount = 0
            isMastered = word.progress?.state == .suspended
            expressionRequiresSpelling = requiresExpressionSpelling
            expressionWrongCount = 0
            expressionUsedHint = false
            expressionRequeueCount = 0
            expressionPassedFirstTry = false
            readingRequiresSpelling = requiresReadingSpelling
            readingWrongCount = 0
            readingRequeueCount = 0
            readingPassedFirstTry = false
            nextState = word.progress?.state ?? .new
            self.nextReviewAt = nextReviewAt
            intervalDays = word.progress?.intervalDays ?? 0
        }
    }

    struct Summary: Equatable {
        let reviewedCount: Int
        let newWordCount: Int
        let lapseCount: Int
        let expressionSpelling: SpellingSessionViewModel.RoundSummary
        let readingSpelling: SpellingSessionViewModel.RoundSummary
        let wordResults: [WordSessionResult]
        let practiceEntries: [PracticeEntry]

        var reviewWordCount: Int { max(0, reviewedCount - newWordCount) }
        var forgottenCount: Int { wordResults.filter { $0.cardRating == .again && !$0.isMastered }.count }
        var fuzzyCount: Int { wordResults.filter { $0.cardRating == .hard && !$0.isMastered }.count }
        var knownCount: Int { wordResults.filter { $0.cardRating == .good && !$0.isMastered }.count }
        var masteredCount: Int { wordResults.filter(\.isMastered).count }

        init(
            reviewedCount: Int,
            newWordCount: Int,
            lapseCount: Int,
            expressionSpelling: SpellingSessionViewModel.RoundSummary = .empty,
            readingSpelling: SpellingSessionViewModel.RoundSummary = .empty,
            wordResults: [WordSessionResult] = [],
            practiceEntries: [PracticeEntry] = []
        ) {
            self.reviewedCount = reviewedCount
            self.newWordCount = newWordCount
            self.lapseCount = lapseCount
            self.expressionSpelling = expressionSpelling
            self.readingSpelling = readingSpelling
            self.wordResults = wordResults
            self.practiceEntries = practiceEntries
        }
    }

    @Published private(set) var flowState: StudyFlowState = .idle
    private(set) var mode: StudySession.Mode = .mixed
    @Published private(set) var session: StudySession?
    @Published private(set) var currentIndex = 0
    @Published private(set) var isAnswerVisible = false
    @Published private(set) var isSubmittingRating = false
    @Published private(set) var isSpellingActive = false
    @Published private(set) var spellingWords: [VocabularyWord] = []
    @Published private(set) var expressionSpellingQuestions: [SpellingQuestion] = []
    @Published private(set) var readingSpellingQuestions: [SpellingQuestion] = []
    @Published private(set) var summary: Summary?
    @Published var errorMessage: String?

    let ownerID = UUID()
    let coordinator: StudySessionCoordinator?
    private(set) var spellingModel: SpellingSessionViewModel?
    private var canAct: Bool { coordinator?.canAct(ownerID) ?? true }

    private let queueService: StudyQueueService
    private let scheduler: ReviewScheduler
    private let conjugationEngine: ConjugationEngine
    private let saveRatingChanges: (ModelContext) throws -> Void
    private let saveSpellingResults: (ModelContext) throws -> Void
    private var submittedWordIDs = Set<UUID>()
    private var reviewLogsByWordID: [UUID: ReviewLog] = [:]
    private var outcomesByWordID: [UUID: WordSessionResult] = [:]
    private var retryCountsByWordID: [UUID: Int] = [:]
    private var reviewedCount = 0
    private var newWordCount = 0
    private var lapseCount = 0
    private var pendingRatingAttempt: PendingRatingAttempt?
    private var pendingSpellingSummary: SpellingSessionViewModel.Summary?

    init(
        coordinator: StudySessionCoordinator? = nil,
        queueService: StudyQueueService? = nil,
        scheduler: ReviewScheduler? = nil,
        conjugationEngine: ConjugationEngine? = nil,
        saveRatingChanges: ((ModelContext) throws -> Void)? = nil,
        saveSpellingResults: ((ModelContext) throws -> Void)? = nil
    ) {
        self.coordinator = coordinator
        self.queueService = queueService ?? StudyQueueService()
        self.scheduler = scheduler ?? DefaultReviewScheduler()
        self.conjugationEngine = conjugationEngine ?? ConjugationEngine()
        self.saveRatingChanges = saveRatingChanges ?? { try $0.save() }
        self.saveSpellingResults = saveSpellingResults ?? { try $0.save() }
    }

    var currentItem: StudySession.Item? {
        guard let session, session.items.indices.contains(currentIndex) else { return nil }
        return session.items[currentIndex]
    }
    var currentWord: VocabularyWord? { currentItem?.word }
    var currentConjugation: GeneratedConjugation? { currentWord.flatMap(conjugationEngine.generate) }
    var progressText: String {
        guard let session, !session.items.isEmpty else { return "准备中" }
        return "\(min(currentIndex + 1, session.items.count)) / \(session.items.count)"
    }
    var completedGroupWordCount: Int { reviewedCount }
    var hasRecoverableRatingSaveFailure: Bool { pendingRatingAttempt != nil && errorMessage != nil }
    var hasRecoverableSpellingSaveFailure: Bool { pendingSpellingSummary != nil && errorMessage != nil }

    func cardRetryCount(for wordID: UUID) -> Int { retryCountsByWordID[wordID] ?? 0 }
    func sessionResult(for wordID: UUID) -> WordSessionResult? { outcomesByWordID[wordID] }

    func loadSession(
        context: ModelContext,
        wordBookID: UUID? = nil,
        mode: StudySession.Mode = .mixed,
        now: Date = Date(),
        studyGroupNewWordCount: Int? = nil,
        reviewGroupWordCount: Int? = nil,
        randomizesQueue: Bool = AppSettings.defaultRandomizeStudyQueue
    ) {
        guard [.idle, .cancelled, .error, .summary, .emptyQueue].contains(flowState) else { return }
        do {
            resetSessionMemory()
            self.mode = mode
            flowState = .loadingWords
            try coordinator?.claim(ownerID, resuming: nil, in: context)
            let wordBook = try resolveWordBook(id: wordBookID, context: context)
            let built = try queueService.buildSession(
                in: context,
                wordBook: wordBook,
                mode: mode,
                now: now,
                studyGroupNewWordCount: studyGroupNewWordCount ?? AppSettings.defaultStudyGroupNewWordCount,
                reviewGroupWordCount: reviewGroupWordCount ?? AppSettings.defaultReviewGroupWordCount,
                randomizesQueue: randomizesQueue
            )
            session = built
            if built.items.isEmpty {
                flowState = .emptyQueue
                pause()
            } else {
                if let coordinator {
                    let initial = try StudyCheckpoint(
                        database: coordinator.store.database, book: wordBook, mode: mode, session: built, now: now
                    )
                    try coordinator.save(initial, by: ownerID)
                }
                flowState = .flashcard
            }
        } catch {
            if coordinator?.owner == ownerID, coordinator?.writeError != nil {
                flowState = .flashcard
                return
            }
            pause()
            flowState = .error
            errorMessage = "无法加载今日学习队列：\(error.localizedDescription)"
        }
    }

    func showAnswer() {
        guard canAct, currentItem != nil, !isAnswerVisible else { return }
        isAnswerVisible = true
        recordPoint()
    }

    func toggleFavorite(context: ModelContext) {
        guard canAct, let word = currentWord else { return }
        word.isFavorite.toggle()
        word.updatedAt = Date()
        do { try context.save() } catch {
            context.rollback()
            errorMessage = "收藏状态保存失败：\(error.localizedDescription)"
        }
    }

    func submitRating(_ rating: ReviewRating, context: ModelContext, now: Date = Date()) {
        guard canAct, isAnswerVisible,
              !isSubmittingRating,
              pendingRatingAttempt == nil,
              let item = currentItem,
              let progress = item.word.progress else { return }
        isSubmittingRating = true
        defer { isSubmittingRating = false }

        let isReinforcement = submittedWordIDs.contains(item.id)
        if isReinforcement {
            handleReinforcement(rating, item: item, progress: progress, context: context, now: now)
            return
        }

        handleFormalRating(rating, item: item, progress: progress, context: context, now: now)
    }

    func retrySavingRating(context: ModelContext) {
        guard canAct, !isSubmittingRating,
              let pendingRatingAttempt,
              let item = currentItem,
              item.id == pendingRatingAttempt.itemID,
              let progress = item.word.progress else { return }
        isSubmittingRating = true
        defer { isSubmittingRating = false }
        errorMessage = nil

        switch pendingRatingAttempt.kind {
        case .formal(let rating):
            handleFormalRating(rating, item: item, progress: progress, context: context, now: pendingRatingAttempt.now)
        case .reinforcementMastered:
            handleReinforcement(.easy, item: item, progress: progress, context: context, now: pendingRatingAttempt.now)
        }
    }

    func cancelRatingSaveFailure() {
        guard canAct, pendingRatingAttempt != nil else { return }
        recordPoint(clearPending: true)
        pendingRatingAttempt = nil
        errorMessage = nil
    }

    private func handleFormalRating(
        _ rating: ReviewRating,
        item: StudySession.Item,
        progress: LearningProgress,
        context: ModelContext,
        now: Date
    ) {
        let previousState = progress.state
        let previousIntervalDays = progress.intervalDays

        do {
            let previousFormalRating = try latestFormalReviewLog(for: item.word, in: context)?.rating
            let scheduledResult = scheduler.schedule(
                currentState: previousState,
                currentIntervalDays: previousIntervalDays,
                reviewCount: progress.reviewCount,
                lapseCount: progress.lapseCount,
                rating: rating,
                now: now
            )
            let shouldAutoMaster = AutoMasteryPolicy.shouldAutoMaster(
                progressBeforeRating: AutoMasteryProgressSnapshot(
                    state: previousState,
                    intervalDays: previousIntervalDays,
                    isArchived: item.word.isArchived
                ),
                previousFormalRating: previousFormalRating,
                currentRating: rating
            )
            let result = shouldAutoMaster
                ? ReviewScheduleResult(
                    learningState: .suspended,
                    intervalDays: 0,
                    nextReviewAt: now,
                    didLapse: false,
                    reviewCount: scheduledResult.reviewCount,
                    lapseCount: scheduledResult.lapseCount
                )
                : scheduledResult

            apply(result, to: progress, now: now)
            let log = ReviewLog(
                id: coordinator?.checkpoint?.pending?.log?.id ?? UUID(),
                reviewedAt: now,
                rating: rating,
                previousState: previousState,
                nextState: result.learningState,
                previousIntervalDays: previousIntervalDays,
                nextIntervalDays: result.intervalDays,
                scheduledDueAt: result.nextReviewAt,
                errorTypes: rating == .again ? [.meaning] : [],
                word: item.word
            )
            item.word.reviewLogs.append(log)
            item.word.updatedAt = now
            context.insert(log)

            // Progress and its one formal ReviewLog are saved atomically. The
            // session-memory commit below happens only after persistence wins.
            try saveRating(
                item: item, progress: progress, log: log, didLapse: result.didLapse, context: context
            )
            StudyStatisticsService.invalidateCache()
            pendingRatingAttempt = nil
            errorMessage = nil
            submittedWordIDs.insert(item.id)
            reviewLogsByWordID[item.id] = log
            reviewedCount += 1
            if item.kind == .newWord { newWordCount += 1 }
            if result.didLapse { lapseCount += 1 }
            let requiresSpelling = result.learningState != .suspended
            outcomesByWordID[item.id] = makeOutcome(
                item: item,
                rating: rating,
                requiresExpressionSpelling: requiresSpelling,
                requiresReadingSpelling: requiresSpelling && containsKanji(item.word.japanese),
                progress: progress
            )
            if requiresSpelling { spellingWords.append(item.word) }
            if rating == .again { enqueue(item) }
            advance(context: context, now: now)
            recordPoint(committed: item.id)
        } catch {
            context.rollback()
            pendingRatingAttempt = PendingRatingAttempt(kind: .formal(rating), itemID: item.id, now: now)
            errorMessage = "评价保存失败：\(error.localizedDescription)"
        }
    }

    func handleShortcut(_ shortcut: StudyShortcut, context: ModelContext, now: Date = Date()) {
        switch shortcut {
        case .showAnswer: showAnswer()
        case .rate(let rating): submitRating(rating, context: context, now: now)
        case .toggleFavorite: toggleFavorite(context: context)
        }
    }

    func completeSpelling(_ spellingSummary: SpellingSessionViewModel.Summary, context: ModelContext, now: Date = Date()) {
        guard canAct, summary == nil else { return }
        isSpellingActive = false
        pendingSpellingSummary = spellingSummary
        if coordinator != nil {
            recordPoint()
            guard canAct else { return }
        }
        persistSpellingSummary(spellingSummary, context: context)
    }

    func retrySavingSpelling(context: ModelContext) {
        guard canAct, let pendingSpellingSummary else { return }
        persistSpellingSummary(pendingSpellingSummary, context: context)
    }

    func continueAfterSpellingSaveFailure() {
        guard canAct, let pendingSpellingSummary else { return }
        self.pendingSpellingSummary = nil
        errorMessage = nil
        finish(spellingSummary: pendingSpellingSummary)
        recordPoint()
    }

    private func persistSpellingSummary(
        _ spellingSummary: SpellingSessionViewModel.Summary,
        context: ModelContext
    ) {
        for (wordID, result) in spellingSummary.resultsByWordID {
            guard var outcome = outcomesByWordID[wordID] else { continue }
            outcome.expressionRequiresSpelling = result.expression.requiresSpelling
            outcome.expressionWrongCount = result.expression.wrongCount
            outcome.expressionUsedHint = result.expression.usedHint
            outcome.expressionRequeueCount = result.expression.requeueCount
            outcome.expressionPassedFirstTry = result.expression.passedFirstTry
            outcome.readingRequiresSpelling = result.reading.requiresSpelling
            outcome.readingWrongCount = result.reading.wrongCount
            outcome.readingRequeueCount = result.reading.requeueCount
            outcome.readingPassedFirstTry = result.reading.passedFirstTry
            outcomesByWordID[wordID] = outcome
            if let log = reviewLogsByWordID[wordID] {
                log.typedAnswer = result.lastTypedAnswer
                log.expectedAnswer = result.lastExpectedAnswer
                log.questionDirectionRawValue = result.lastQuestionDirectionRawValue
                log.readingWrongCount = result.readingWrongCount
                log.spellingWrongCount = result.spellingWrongCount
                let initial: [ReviewErrorType] = log.rating == .again ? [.meaning] : []
                log.errorTypes = Array(Set(initial + result.errorTypes))
            }
        }
        do {
            try commit { try saveSpellingResults(context) }
            StudyStatisticsService.invalidateCache()
            pendingSpellingSummary = nil
            errorMessage = nil
            finish(spellingSummary: spellingSummary)
            recordPoint()
        } catch {
            context.rollback()
            flowState = .error
            errorMessage = "学习进度已保存，但拼写记录保存失败：\(error.localizedDescription)"
        }
    }

    func spellingPhaseChanged(_ phase: SpellingSessionViewModel.Phase) {
        switch phase {
        case .expression: flowState = .spellingExpression
        case .reading: flowState = .spellingReading
        case .completed: break
        }
    }
    func cancelSession() {
        pause()
        resetSessionMemory()
        flowState = .cancelled
    }

    private func handleReinforcement(
        _ rating: ReviewRating,
        item: StudySession.Item,
        progress: LearningProgress,
        context: ModelContext,
        now: Date
    ) {
        if rating == .easy {
            progress.state = .suspended
            progress.intervalDays = 0
            progress.dueAt = now
            progress.updatedAt = now
            item.word.updatedAt = now
            do {
                // Reinforcement Mastered is an explicit user override. It may
                // suspend progress, but never creates or rewrites a ReviewLog.
                // Session-memory changes commit only after this save succeeds.
                try saveRating(item: item, progress: progress, log: nil, didLapse: false, context: context)
                StudyStatisticsService.invalidateCache()
                pendingRatingAttempt = nil
                errorMessage = nil
                commitReinforcementMemory(rating, item: item, context: context, now: now)
            } catch {
                context.rollback()
                pendingRatingAttempt = PendingRatingAttempt(
                    kind: .reinforcementMastered,
                    itemID: item.id,
                    now: now
                )
                errorMessage = "强化熟练保存失败：\(error.localizedDescription)"
            }
            return
        }

        // Again / Hard / Good reinforcement is session-only: no scheduler,
        // ReviewLog, reviewCount, lapse, interval, due date, or save operation.
        pendingRatingAttempt = nil
        errorMessage = nil
        commitReinforcementMemory(rating, item: item, context: context, now: now)
    }

    private func commitReinforcementMemory(
        _ rating: ReviewRating,
        item: StudySession.Item,
        context: ModelContext,
        now: Date
    ) {
        let retryCount = (retryCountsByWordID[item.id] ?? 0) + 1
        retryCountsByWordID[item.id] = retryCount
        outcomesByWordID[item.id]?.cardRetryCount = retryCount

        if rating == .easy {
            spellingWords.removeAll { $0.id == item.id }
            outcomesByWordID[item.id]?.isMastered = true
            outcomesByWordID[item.id]?.expressionRequiresSpelling = false
            outcomesByWordID[item.id]?.readingRequiresSpelling = false
            outcomesByWordID[item.id]?.nextState = .suspended
            outcomesByWordID[item.id]?.nextReviewAt = now
            outcomesByWordID[item.id]?.intervalDays = 0
        } else if rating == .again {
            enqueue(item)
        }

        advance(context: context, now: now)
        recordPoint(committed: item.id)
    }

    private func latestFormalReviewLog(
        for word: VocabularyWord,
        in context: ModelContext
    ) throws -> ReviewLog? {
        let wordID = word.id
        var descriptor = FetchDescriptor<ReviewLog>(
            predicate: #Predicate { log in
                log.word?.id == wordID
            },
            sortBy: [SortDescriptor(\.reviewedAt, order: .reverse)]
        )
        descriptor.fetchLimit = 1
        return try context.fetch(descriptor).first
    }

    private func enqueue(_ item: StudySession.Item) {
        guard let session else { return }
        self.session = StudySession(status: .ready, items: session.items + [item])
    }

    private func advance(context: ModelContext, now: Date) {
        guard let session else { return }
        currentIndex += 1
        isAnswerVisible = false
        if currentIndex < session.items.count {
            flowState = submittedWordIDs.contains(session.items[currentIndex].id) ? .flashcardRetry : .flashcard
        } else {
            beginSpellingOrFinish(context: context, now: now)
        }
    }

    private func beginSpellingOrFinish(context: ModelContext, now: Date) {
        let uniqueEligibleWords = Dictionary(grouping: spellingWords, by: \.id).values.compactMap { $0.first }
        spellingWords = uniqueEligibleWords
        if spellingWords.isEmpty {
            finish(spellingSummary: .init(expression: .empty, reading: .empty, resultsByWordID: [:]))
        } else {
            let generator = SpellingQuestionGenerator()
            expressionSpellingQuestions = generator.generateExpressionQuestions(words: spellingWords)
            readingSpellingQuestions = generator.generateReadingQuestions(words: spellingWords)
            if expressionSpellingQuestions.isEmpty && readingSpellingQuestions.isEmpty {
                finish(spellingSummary: .init(expression: .empty, reading: .empty, resultsByWordID: [:]))
            } else {
                connectSpelling(
                    SpellingSessionViewModel(
                        expressionQuestions: expressionSpellingQuestions, readingQuestions: readingSpellingQuestions
                    ), context: context
                )
            }
        }
    }

    private func finish(spellingSummary: SpellingSessionViewModel.Summary) {
        let results = outcomesByWordID.values.sorted {
            $0.expression.localizedStandardCompare($1.expression) == .orderedAscending
        }
        let logs = Array(reviewLogsByWordID.values)
        var mistakes: [UUID: (spelling: Int, reading: Int)] = [:]
        for (wordID, result) in spellingSummary.resultsByWordID {
            if let log = reviewLogsByWordID[wordID] {
                mistakes[log.id] = (result.spellingWrongCount, result.readingWrongCount)
            }
        }
        summary = Summary(
            reviewedCount: results.count,
            newWordCount: newWordCount,
            lapseCount: lapseCount,
            expressionSpelling: spellingSummary.expression,
            readingSpelling: spellingSummary.reading,
            wordResults: results,
            practiceEntries: MistakePracticeService().entries(logs: logs, groupMistakes: mistakes)
        )
        flowState = .summary
    }

    private func apply(_ result: ReviewScheduleResult, to progress: LearningProgress, now: Date) {
        progress.state = result.learningState
        progress.intervalDays = result.intervalDays
        progress.dueAt = result.nextReviewAt
        progress.reviewCount = result.reviewCount
        progress.lapseCount = result.lapseCount
        progress.lastReviewedAt = now
        progress.updatedAt = now
    }

    private func makeOutcome(
        item: StudySession.Item,
        rating: ReviewRating,
        requiresExpressionSpelling: Bool,
        requiresReadingSpelling: Bool,
        progress: LearningProgress
    ) -> WordSessionResult {
        var outcome = WordSessionResult(
            word: item.word,
            cardRating: rating,
            requiresExpressionSpelling: requiresExpressionSpelling,
            requiresReadingSpelling: requiresReadingSpelling,
            nextReviewAt: progress.dueAt
        )
        outcome.isMastered = progress.state == .suspended
        outcome.expressionRequiresSpelling = requiresExpressionSpelling
        outcome.readingRequiresSpelling = requiresReadingSpelling
        outcome.nextState = progress.state
        outcome.intervalDays = progress.intervalDays
        return outcome
    }

    private func resetSessionMemory() {
        session = nil
        currentIndex = 0
        isAnswerVisible = false
        isSubmittingRating = false
        isSpellingActive = false
        spellingModel = nil
        spellingWords = []
        expressionSpellingQuestions = []
        readingSpellingQuestions = []
        summary = nil
        errorMessage = nil
        pendingRatingAttempt = nil
        pendingSpellingSummary = nil
        submittedWordIDs.removeAll()
        reviewLogsByWordID.removeAll()
        outcomesByWordID.removeAll()
        retryCountsByWordID.removeAll()
        reviewedCount = 0
        newWordCount = 0
        lapseCount = 0
    }

    private func resolveWordBook(id: UUID?, context: ModelContext) throws -> WordBook? {
        guard let id else { return nil }
        guard let book = try WordBookService().fetchWordBook(id: id, in: context) else {
            throw WordBookValidationError.notFound
        }
        return book
    }
}

// MARK: - Resumable formal study

extension StudySessionViewModel {
    func pause() {
        coordinator?.pause(ownerID)
    }

    func retryCheckpoint(context: ModelContext) {
        coordinator?.retryWrite(in: context)
        if canAct, pendingSpellingSummary != nil, errorMessage == nil {
            retrySavingSpelling(context: context)
        }
    }

    private func commit(_ save: () throws -> Void) throws {
        if let coordinator { try coordinator.commitChanges(save) }
        else { try save() }
    }

    private func saveRating(
        item: StudySession.Item, progress: LearningProgress, log: ReviewLog?, didLapse: Bool,
        context: ModelContext
    ) throws {
        if let coordinator, var point = coordinator.checkpoint {
            // No suspension between staging changes, persisting the intent and
            // saving SwiftData. A failed intent rolls the staged changes back.
            point.pending = StudyCheckpoint.Pending(
                wordID: item.id, after: .init(progress), log: log.map(StudyCheckpoint.Log.init), didLapse: didLapse
            )
            try coordinator.save(point, by: ownerID, preparing: true)
        }
        do {
            try commit { try saveRatingChanges(context) }
        } catch {
            // A persistence adapter can report failure after committing. Only
            // acknowledge that case if a fresh context verifies this exact intent.
            guard let coordinator, let point = coordinator.checkpoint,
                  point.pending?.wordID == item.id else { throw error }
            let saved = try StudyRecovery(point, in: ModelContext(context.container))
            guard saved.didCommitPending, !saved.conflicts.contains(item.id) else { throw error }
        }
    }

    private func recordPoint(
        from restored: StudyCheckpoint? = nil, committed id: UUID? = nil, clearPending: Bool = false
    ) {
        guard let coordinator, coordinator.owner == ownerID,
              var point = restored ?? coordinator.checkpoint, let session else { return }
        if clearPending { point.pending = nil }
        if let id {
            point.commitPending()
            point.words[id]?.retries = cardRetryCount(for: id)
        }
        point.cards = session.items.map(\.id)
        point.index = currentIndex
        point.answerVisible = isAnswerVisible
        point.spelling = spellingModel?.snapshot
        point.finished = summary != nil
        do {
            try coordinator.save(point, by: ownerID)
        } catch {
            // The coordinator retains the exact failed write, blocks input and
            // exposes a retry, including when the user leaves this window.
            if coordinator.writeError == nil { errorMessage = error.localizedDescription }
        }
    }

    private func connectSpelling(_ model: SpellingSessionViewModel, context: ModelContext) {
        spellingModel = model
        isSpellingActive = true
        spellingPhaseChanged(model.phase)
        model.canAct = { [weak self] in self?.canAct == true && self?.isSpellingActive == true }
        model.onCheckpoint = { [weak self, weak model] in
            guard let self, let model, self.canAct else { return }
            if let summary = model.summary {
                self.completeSpelling(summary, context: context)
            } else {
                self.spellingPhaseChanged(model.phase)
                self.recordPoint()
            }
        }
    }

    func resume(id: UUID, context: ModelContext, skipping confirmed: Set<UUID> = []) throws {
        guard let coordinator else { throw StudyCheckpointError.unavailable }
        try coordinator.claim(ownerID, resuming: id, in: context)
        do {
            guard var point = coordinator.checkpoint, !coordinator.missingBook,
                  coordinator.conflicts == confirmed, confirmed.count < point.words.count
            else { throw StudyCheckpointError.conflict }
            let recovery = try StudyRecovery(point, in: context)
            guard !recovery.missingBook, recovery.conflicts == confirmed else { throw StudyCheckpointError.conflict }
            resetSessionMemory()
            mode = point.mode
            let interrupted = point.pending != nil
            point.skip(confirmed)
            if let pending = point.pending, recovery.didCommitPending {
                point.commitPending()
                if pending.log?.rating == .again { point.cards.append(pending.wordID) }
                point.index += 1
                point.answerVisible = false
            } else {
                point.pending = nil
            }

            let items = try point.cards.map { id -> StudySession.Item in
                guard let word = recovery.words[id], let saved = point.words[id] else {
                    throw StudyCheckpointError.conflict
                }
                return .init(id: id, word: word, kind: saved.kind, dueAt: saved.originalDue)
            }
            session = StudySession(status: .ready, items: items)
            currentIndex = point.index
            isAnswerVisible = point.answerVisible
            for item in items where !submittedWordIDs.contains(item.id) {
                guard let saved = point.words[item.id], let stamp = saved.log,
                      let log = recovery.logs[stamp.id], let progress = item.word.progress else { continue }
                submittedWordIDs.insert(item.id)
                reviewLogsByWordID[item.id] = log
                retryCountsByWordID[item.id] = saved.retries
                reviewedCount += 1
                if saved.kind == .newWord { newWordCount += 1 }
                if saved.didLapse { lapseCount += 1 }
                let eligible = progress.state != .suspended
                var result = makeOutcome(
                    item: item, rating: stamp.rating, requiresExpressionSpelling: eligible,
                    requiresReadingSpelling: eligible && containsKanji(item.word.japanese), progress: progress
                )
                result.cardRetryCount = saved.retries
                outcomesByWordID[item.id] = result
                if eligible { spellingWords.append(item.word) }
            }

            if let saved = point.spelling {
                expressionSpellingQuestions = saved.expression
                readingSpellingQuestions = saved.reading
                let model = SpellingSessionViewModel(restoring: saved)
                connectSpelling(model, context: context)
                if let summary = model.summary {
                    isSpellingActive = false
                    pendingSpellingSummary = summary
                    flowState = .error
                    errorMessage = "正式评价已保存。请确认本组拼写结果，重复保存不会重复计分。"
                }
            } else if let currentItem {
                flowState = submittedWordIDs.contains(currentItem.id) ? .flashcardRetry : .flashcard
            } else {
                beginSpellingOrFinish(context: context, now: point.updated)
            }
            if interrupted || !confirmed.isEmpty { recordPoint(from: point) }
        } catch {
            pause()
            throw error
        }
    }
}
