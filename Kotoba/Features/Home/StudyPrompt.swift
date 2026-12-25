import Foundation

struct StudyPrompt {
    let id: UUID?
    let sequence: Int?
    let bookID: UUID?
    let currentBook: UUID?
    let conflicts: Set<UUID>
    let newMode: StudySession.Mode?
    let chosenCount: Int?
    let resumeOnly: Bool
    let canResume: Bool
    let title: String
    let message: String
    var switchesBook: Bool { bookID != currentBook }

    init(
        sessions: StudySessionCoordinator, currentBook: UUID?, newMode: StudySession.Mode?,
        resumeOnly: Bool, chosenCount: Int? = nil
    ) {
        let point = sessions.checkpoint
        id = point?.id
        sequence = point?.sequence
        bookID = point?.bookID
        self.currentBook = currentBook
        conflicts = sessions.conflicts
        self.newMode = newMode
        self.chosenCount = chosenCount
        self.resumeOnly = resumeOnly
        canResume = (resumeOnly || newMode != nil) && !sessions.missingBook
            && conflicts.count < (point?.words.count ?? 0)
        title = resumeOnly ? "继续原来的学习组？" : (newMode == nil ? "结束本组？" : "还有未完成的学习组")
        var lines: [String] = []
        if let point { lines.append("\(point.bookName) · \(point.status)") }
        if let warning = sessions.warning { lines.append(warning) }
        if canResume, let point, point.bookID != currentBook {
            lines.append("继续原组将切换到「\(point.bookName)」。")
        }
        if !resumeOnly { lines.append("结束本组会丢弃未完成的练习和未写回的拼写结果，已保存的评价不会改变。") }
        message = lines.joined(separator: "\n")
    }
}

extension StudySessionCoordinator {
    var homeGroupState: DailyPlanCalculator.GroupState {
        if warning != nil { return .needsCheck }
        return hasGroup ? .paused : .none
    }
}

extension StudyCheckpoint {
    var progressDescription: String {
        if let spelling, spelling.phase != .completed {
            let total = spelling.phase == .expression ? spelling.expression.count : spelling.reading.count
            return "\(bookName) · 已通过 \(total - spelling.remaining) / \(total) 题"
        }
        let rated = words.values.count { $0.log != nil }
        return "\(bookName) · 已评价 \(rated) / \(words.count) 个词"
    }
}
