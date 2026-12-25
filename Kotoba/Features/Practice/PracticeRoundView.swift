import SwiftUI

struct PracticeRoundView: View {
    @Bindable var session: MistakePracticeSession
    let onReturnToList: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var isInputFocused = false

    var body: some View {
        if let question = session.current {
            VStack(spacing: 0) {
                HStack {
                    Text(question.direction.title).font(.headline)
                    if session.isRetry { Text("重练").foregroundStyle(.orange) }
                    Spacer()
                    Text("已通过 \(session.passedCount) / \(session.questions.count)")
                        .monospacedDigit().foregroundStyle(.secondary)
                }
                .padding(20)
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        if question.direction == .meaning {
                            meaningPrompt(question.entry)
                        } else if let spelling = question.spelling {
                            spellingPrompt(spelling)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 22)
                    .padding(.bottom, 16)
                }
                .id(session.index)
                Divider()
                controls(question)
                    .padding(18)
            }
        } else {
            results
        }
    }

    @ViewBuilder
    private func meaningPrompt(_ entry: PracticeEntry) -> some View {
        Text("回想这个词的中文意思").foregroundStyle(.secondary)
        Text(entry.expression).font(.system(size: 34, weight: .semibold))
        if session.isRevealed {
            Text(entry.reading).font(.title3).foregroundStyle(.secondary)
            Divider()
            Text(entry.meaning).font(.title2).textSelection(.enabled)
        }
    }

    @ViewBuilder
    private func spellingPrompt(_ spelling: SpellingQuestion) -> some View {
        let reading = spelling.direction == .expressionToReading
        Text(reading ? "写出这个词的假名" : "根据释义写出完整的日语单词")
            .foregroundStyle(.secondary)
        Text(spelling.prompt).font(.title2.weight(.semibold))
        if reading {
            Text(spelling.meaningChinese).foregroundStyle(.secondary)
        } else {
            if spelling.hasExampleContext {
                Text(spelling.contextText).font(.title3)
                if !spelling.exampleChinese.isEmpty {
                    Text(spelling.exampleChinese).foregroundStyle(.secondary)
                }
            }
            if session.usedHint {
                Text("假名提示　\(spelling.wordReading)")
            } else if session.feedback == nil {
                Button("假名提示  ⌘⇧H") { session.revealHint() }
                    .background {
                        SpellingHintKeyboardMonitor(phase: .expression) { session.revealHint() }
                            .frame(width: 0, height: 0)
                    }
            }
        }
        if let feedback = session.feedback {
            Text("你的答案　\(session.answer)").textSelection(.enabled)
            switch feedback {
            case .correct:
                Label("正确", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            case .usedHint:
                Text("提示后答对").foregroundStyle(.orange)
            case .incorrect:
                Text("正确答案　\(spelling.expectedAnswer)").font(.headline)
            }
        } else {
            // The native field already exposes its placeholder. Wrapping it in
            // a second SwiftUI accessibility label can recurse on macOS.
            IMEAwareTextField(
                text: $session.answer, isFocused: $isInputFocused,
                placeholder: reading ? "输入假名" : "输入日语单词",
                isEnabled: true,
                onSubmit: { session.submit(isMarkedTextActive: $0) }
            )
            .frame(height: 30)
            .task { isInputFocused = true }
        }
    }

    private func controls(_ question: PracticeQuestion) -> some View {
        HStack {
            if question.direction == .meaning {
                Spacer()
                if session.isRevealed {
                    Button("再练") { session.recall(remembered: false) }
                        .keyboardShortcut("1", modifiers: [])
                    Button("记得") { session.recall(remembered: true) }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                } else {
                    Button("显示释义") { session.revealMeaning() }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                }
            } else if let feedback = session.feedback {
                if feedback != .correct {
                    Text(session.isRetry ? "本词仍需练习" : "已加入队尾，独立答对后通过")
                        .font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                Button("下一题") { session.advance() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
            } else {
                Spacer()
                Button("提交") { session.submit() }
                    .buttonStyle(.borderedProminent)
                    .disabled(!session.canSubmit)
            }
        }
        .controlSize(.large)
    }

    private var results: some View {
        VStack(spacing: 18) {
            Spacer()
            Text("本次练习完成").font(.title2.weight(.semibold))
            HStack(spacing: 24) {
                resultCount("首答正确", session.firstPasses)
                resultCount("重试通过", session.retryPasses)
                resultCount("仍需练习", session.unresolved.count)
            }
            if !session.unresolved.isEmpty {
                ScrollView {
                    VStack(spacing: 6) {
                        ForEach(session.unresolved) { question in
                            Text("\(question.entry.expression) · \(question.entry.reading) · \(question.direction.title)")
                        }
                    }
                }
                .frame(maxHeight: 110)
                Button("只练未通过的词") { session.retryUnresolved() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
            }
            Spacer()
            Divider()
            HStack {
                Button("返回词单", action: onReturnToList)
                Spacer()
                Button("完成") { dismiss() }
                    .keyboardShortcutIf(session.unresolved.isEmpty, .return, modifiers: [])
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 18)
        }
    }

    private func resultCount(_ label: String, _ count: Int) -> some View {
        VStack(spacing: 4) {
            Text("\(count)").font(.title.weight(.semibold)).monospacedDigit()
            Text(label).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}
