import Foundation
import Observation

/// A round owns only value snapshots. It cannot change scheduling or formal study.
@MainActor
@Observable
final class MistakePracticeSession {
    enum Feedback: Equatable {
        case correct, incorrect, usedHint
    }

    let questions: [PracticeQuestion]
    private let normalizer: SpellingAnswerNormalizer
    private var queue: [PracticeQuestion]
    private var roundCount: Int
    private var missed = Set<UUID>()
    private var passed = Set<UUID>()
    private(set) var firstPasses = 0
    private(set) var index = 0
    private(set) var isRevealed = false
    private(set) var usedHint = false
    private(set) var feedback: Feedback?
    var answer = ""

    init(questions: [PracticeQuestion], normalizer: SpellingAnswerNormalizer? = nil) {
        self.questions = questions
        self.normalizer = normalizer ?? SpellingAnswerNormalizer()
        queue = questions
        roundCount = questions.count
    }

    var current: PracticeQuestion? { queue.indices.contains(index) ? queue[index] : nil }
    var isRetry: Bool { index >= roundCount }
    var retryPasses: Int { passed.count - firstPasses }
    var unresolved: [PracticeQuestion] { questions.filter { !passed.contains($0.id) } }
    var passedCount: Int { passed.count }
    var canSubmit: Bool {
        current?.spelling != nil && feedback == nil
            && !answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func revealMeaning() {
        guard current?.direction == .meaning else { return }
        isRevealed = true
    }

    func recall(remembered: Bool) {
        guard isRevealed, current?.direction == .meaning else { return }
        record(independentPass: remembered)
        next()
    }

    @discardableResult
    func revealHint(isMarkedTextActive: Bool = false) -> Bool {
        guard !isMarkedTextActive, current?.direction == .spelling, !usedHint, feedback == nil else { return false }
        usedHint = true
        return true
    }

    func submit(isMarkedTextActive: Bool = false) {
        guard !isMarkedTextActive, canSubmit, let spelling = current?.spelling else { return }
        let correct = normalizer.isCorrect(
            answer: answer, expected: spelling.expectedAnswer, acceptsKanaOnly: current?.direction == .reading
        )
        feedback = correct ? (usedHint ? .usedHint : .correct) : .incorrect
        record(independentPass: correct && !usedHint)
    }

    func advance() {
        guard feedback != nil else { return }
        next()
    }

    func retryUnresolved() {
        guard current == nil, !unresolved.isEmpty else { return }
        queue = unresolved
        roundCount = queue.count
        index = 0
    }

    private func record(independentPass: Bool) {
        guard let question = current else { return }
        if independentPass {
            if passed.insert(question.id).inserted, !missed.contains(question.id) { firstPasses += 1 }
        } else {
            missed.insert(question.id)
            // One automatic retry per round. Further practice is optional in the results.
            if !isRetry { queue.append(question) }
        }
    }

    private func next() {
        isRevealed = false
        usedHint = false
        answer = ""
        feedback = nil
        index += 1
    }
}
