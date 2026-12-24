import SwiftData
import SwiftUI

struct StudyPrompt {
    let id: UUID?
    let sequence: Int?
    let bookID: UUID?
    let currentBook: UUID?
    let conflicts: Set<UUID>
    let newMode: StudySession.Mode?
    let resumeOnly: Bool
    let canResume: Bool
    let title: String
    let message: String
    var switchesBook: Bool { bookID != currentBook }

    init(sessions: StudySessionCoordinator, currentBook: UUID?, newMode: StudySession.Mode?, resumeOnly: Bool) {
        let point = sessions.checkpoint
        id = point?.id
        sequence = point?.sequence
        bookID = point?.bookID
        self.currentBook = currentBook
        conflicts = sessions.conflicts
        self.newMode = newMode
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

struct StudyResumeSection: View {
    @Environment(\.modelContext) private var context
    @FocusState private var resumeFocused: Bool
    let sessions: StudySessionCoordinator
    let allowsShortcut: Bool
    let onResume: () -> Void
    let onDiscard: () -> Void

    var body: some View {
        if sessions.isImporting {
            ProgressView("正在恢复备份…")
        } else if sessions.owner != nil {
            Label("另一个窗口正在学习，在该窗口暂停后即可在这里继续。", systemImage: "macwindow.on.rectangle")
                .foregroundStyle(.secondary)
        } else if sessions.hasGroup || sessions.warning != nil {
            VStack(alignment: .leading, spacing: 10) {
                if let point = sessions.checkpoint {
                    Label("继续学习 · \(point.bookName)", systemImage: "pause.circle")
                        .font(.headline)
                    Text(point.status).foregroundStyle(.secondary)
                }
                if let warning = sessions.warning {
                    Text(warning).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                HStack {
                    if sessions.writeError != nil {
                        Button("重试保存") { sessions.retryWrite(in: context) }
                    } else if sessions.readError != nil {
                        Button("重新检查") { sessions.refresh(in: context) }
                    } else {
                        if let point = sessions.checkpoint, !sessions.missingBook,
                           sessions.conflicts.count < point.words.count {
                            Button(sessions.conflicts.isEmpty ? "继续学习" : "核对并继续…", action: onResume)
                                .buttonStyle(.borderedProminent)
                                .focused($resumeFocused)
                                .defaultFocus($resumeFocused, true)
                                .keyboardShortcutIf(allowsShortcut, .return, modifiers: [])
                        }
                        if sessions.missingBook || !sessions.conflicts.isEmpty {
                            Button("重新检查") { sessions.refresh(in: context) }
                        }
                        Button("结束本组…", action: onDiscard)
                    }
                }
            }
            Divider()
        }
    }
}
