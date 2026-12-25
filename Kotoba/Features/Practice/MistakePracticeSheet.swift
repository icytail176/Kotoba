import SwiftUI

struct MistakePracticeSheet: View {
    @Environment(\.dismiss) private var dismiss
    let title: String
    let entries: [PracticeEntry]
    var detail: String? = nil
    @State private var direction: PracticeDirection?
    @State private var page = 0
    @State private var session: MistakePracticeSession?
    private let service = MistakePracticeService()

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 5) {
                    Text(detail != nil && session != nil ? "单词练习" : title).font(.title3.weight(.semibold)).lineLimit(2)
                    if let detail, session == nil { Text(detail).lineLimit(3).textSelection(.enabled) }
                    Text("本次练习不计入正式学习，也不会改变复习时间。")
                        .font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                Button(session == nil ? "关闭" : "退出练习") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding(20)
            Divider()
            if let session {
                PracticeRoundView(session: session) { self.session = nil }
            } else if entries.isEmpty {
                ContentUnavailableView("此词暂无可练习的错误记录", systemImage: "checkmark.circle")
            } else {
                selection
            }
        }
        .frame(minWidth: 460, idealWidth: 590, maxWidth: 760, minHeight: 380, idealHeight: 515, maxHeight: 680)
    }

    private var selection: some View {
        let count = selectedCount(direction)
        let limit = MistakePracticeService.groupLimit
        let pages = max(1, (count + limit - 1) / limit)
        let selectedPage = min(page, pages - 1)
        let questions = service.questions(from: entries, direction: direction, page: selectedPage)

        return VStack(spacing: 0) {
            Picker("练习类型", selection: $direction) {
                Text("混合 \(entries.count)").tag(nil as PracticeDirection?)
                ForEach(PracticeDirection.allCases, id: \.self) { kind in
                    let total = selectedCount(kind)
                    Text("\(kind.title) \(total)").tag(Optional(kind)).disabled(total == 0)
                }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .padding(.horizontal, 20)
            .padding(.top, 16)
            .onChange(of: direction) { page = 0 }

            Text(direction == nil ? "每个词只出一题，优先练最近出错的类型。" : "按出错记录数和最近出错时间排序。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 20)
                .padding(.vertical, 10)
            Divider()
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(questions) { question in
                        PracticeEntryRow(question: question, mixed: direction == nil)
                        Divider()
                    }
                }
                .padding(.horizontal, 20)
            }
            .id("\(direction?.rawValue ?? -1)-\(selectedPage)")
            Divider()
            HStack(spacing: 12) {
                if pages > 1 {
                    Button { page = selectedPage - 1 } label: {
                        Label("上一组", systemImage: "chevron.left")
                    }
                    .labelStyle(.iconOnly)
                    .disabled(selectedPage == 0)
                    Text("第 \(selectedPage + 1) / \(pages) 组").monospacedDigit()
                    Button { page = selectedPage + 1 } label: {
                        Label("下一组", systemImage: "chevron.right")
                    }
                    .labelStyle(.iconOnly)
                    .disabled(selectedPage + 1 >= pages)
                }
                Spacer()
                Button("开始练习（\(questions.count) 词）") {
                    // macOS can retain the previous default button action after
                    // navigating back. Resolve both bindings at activation time.
                    let current = service.questions(from: entries, direction: direction, page: page)
                    guard !current.isEmpty else { return }
                    session = MistakePracticeSession(questions: current)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .keyboardShortcut(.defaultAction)
                .disabled(questions.isEmpty)
            }
            .padding(18)
        }
    }

    private func selectedCount(_ direction: PracticeDirection?) -> Int {
        guard let direction else { return entries.count }
        return entries.count { $0.mistakes[direction] != nil }
    }
}

private struct PracticeEntryRow: View {
    let question: PracticeQuestion
    let mixed: Bool

    var body: some View {
        let entry = question.entry
        let evidence = mixed ? entry.total : entry.mistakes[question.direction] ?? entry.total
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            VStack(alignment: .leading, spacing: 5) {
                Text(entry.expression).font(.headline)
                Text("\(entry.reading) · \(entry.meaning)")
                    .font(.callout).foregroundStyle(.secondary).lineLimit(2)
                HStack(spacing: 10) {
                    ForEach(PracticeDirection.allCases, id: \.self) { kind in
                        if entry.mistakes[kind] != nil {
                            if kind == question.direction {
                                Label(kind.title, systemImage: "checkmark.circle.fill")
                                    .foregroundStyle(Color.accentColor)
                                    .accessibilityLabel("本次练习\(kind.title)")
                            } else {
                                Text(kind.title).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .font(.caption.weight(.medium))
            }
            Spacer(minLength: 4)
            VStack(alignment: .trailing, spacing: 5) {
                Text("出错 \(evidence.count) 次")
                Text(evidence.latest.formatted(.dateTime.year().month().day().locale(Locale(identifier: "zh_CN"))))
            }
            .font(.callout)
            .foregroundStyle(.secondary)
        }
        .padding(.vertical, 12)
        .accessibilityElement(children: .combine)
    }
}
