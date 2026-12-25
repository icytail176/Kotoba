import Combine
import SwiftData
import SwiftUI

/// Re-fetch only the active scope. Cancelled tasks never publish into a new book.
struct PracticeHistoryView<Content: View>: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.calendar) private var calendar
    @Environment(\.automaticBackups) private var backups
    @State private var refresh = 0
    @State private var entries: [PracticeEntry]?
    @State private var error: String?
    let source: MistakePracticeService.Source
    @ViewBuilder let content: ([PracticeEntry]) -> Content

    var body: some View {
        Group {
            if let error {
                VStack(alignment: .leading, spacing: 8) {
                    Text("无法加载错词记录").font(.headline)
                    Text(error).foregroundStyle(.secondary)
                    HStack {
                        Button("重新加载") { refresh += 1 }
                        if case .word = source {
                            Button("关闭") { dismiss() }.keyboardShortcut(.cancelAction)
                        }
                    }
                }
            } else if let entries {
                content(entries)
            } else {
                ProgressView("正在加载错词…").controlSize(.small)
            }
        }
        .task(id: refresh) {
            error = nil
            do {
                let values = try await MistakePracticeService().history(source, in: context.container, calendar: calendar)
                try Task.checkCancellation()
                entries = values
            } catch {
                if !Task.isCancelled { self.error = error.localizedDescription }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: ModelContext.didSave, object: context)) { _ in
            refresh += 1
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in refresh += 1 }
        .onChange(of: backups?.restoreVersion) { refresh += 1 }
    }
}

struct MistakePracticeSection: View {
    let bookID: UUID
    let bookName: String
    @State private var period = PracticePeriod.lastWeek
    @State private var showingList = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("错词强化", systemImage: "rectangle.stack.badge.play")
                    .font(.headline)
                Spacer()
                Picker("错词范围", selection: $period) {
                    ForEach(PracticePeriod.allCases, id: \.self) { range in
                        Text(range.title).tag(range)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(width: 150)
            }
            PracticeHistoryView(source: .book(bookID, period)) { entries in
                if entries.isEmpty {
                    Text("这段时间没有错词").foregroundStyle(.secondary)
                } else {
                    HStack {
                        VStack(alignment: .leading, spacing: 5) {
                            Text("\(period.title)错过的词 · \(entries.count) 个")
                                .font(.body.weight(.medium))
                            Text(categoryCounts(entries))
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer()
                        Button("查看错词") { showingList = true }
                    }
                    .sheet(isPresented: $showingList) {
                        MistakePracticeSheet(title: "\(bookName) · \(period.title)错过的词", entries: entries)
                    }
                }
            }
            .id(period)
        }
    }

    private func categoryCounts(_ entries: [PracticeEntry]) -> String {
        PracticeDirection.allCases.map { direction in
            "\(direction.title) \(entries.count { $0.mistakes[direction] != nil })"
        }.joined(separator: "　")
    }
}
