import SwiftUI

struct DailyPlanHeader: View {
    @Environment(\.studySessions) private var sessions
    @FocusState private var primaryFocused: Bool
    let plan: DailyPlan
    let bookID: UUID?
    let date: Date
    let compact: Bool
    let allowsShortcuts: Bool
    let primary: () -> Void
    let discard: () -> Void

    private var message: (title: String, detail: String, action: String) {
        switch plan.recommendation {
        case .selectBook:
            return ("选择你的第一本词书", "可以在词书管理中导入 CSV 词书。", "管理词书")
        case .checkGroup:
            let warning = sessions?.warning ?? "请先核对未完成的学习组。"
            if sessions?.writeError != nil { return ("上次学习还未保存", warning, "重试保存") }
            if sessions?.readError != nil { return ("无法读取上次学习", warning, "重新检查") }
            return ("上次学习需要核对", warning, "查看变化")
        case .resume:
            guard let point = sessions?.checkpoint else { return ("上次学习需要核对", "", "查看变化") }
            let action = point.bookID == bookID ? "继续学习" : "继续 \(point.bookName)"
            return (point.status, point.progressDescription, action)
        case .review:
            return ("先复习 \(plan.reviewGroup) 个词", "共 \(plan.due) 个词到期，今天已复习 \(plan.activity.reviews) 次。", "开始复习")
        case .learn:
            let remaining = (plan.goal ?? 0) - plan.activity.learned
            return ("今天还可以学 \(remaining) 个新词", "已学 \(plan.activity.learned) 个新词，本组学习 \(plan.newGroup) 个。", "学习新词")
        case .later(let due):
            let time = due.formatted(.dateTime.hour().minute().locale(Locale(identifier: "zh_CN")))
            return ("暂时学完了", "下一次复习在 \(time)，到时会自动更新。", "查看今日总结")
        case .chooseCount:
            return ("今天想学几个新词？", "词书还剩 \(plan.available) 个新词，可以自选本组数量。", "选择数量")
        case .completed:
            let detail = "学了 \(plan.activity.learned) 个新词，复习了 \(plan.activity.reviews) 次。"
            return (plan.goal == nil ? "今天的学习记录" : "今日计划已完成", detail, "查看今日总结")
        case .empty:
            return ("这本词书暂时没有学习任务", "可以切换词书，或在词书管理中添加词条。", "切换词书")
        }
    }

    var body: some View {
        let copy = message
        VStack(alignment: .leading, spacing: compact ? 6 : 8) {
            Text(date.formatted(.dateTime.month(.wide).day().weekday(.wide).locale(Locale(identifier: "zh_CN"))))
                .font(.callout.weight(.medium))
                .foregroundStyle(.secondary)
            if sessions?.owner != nil {
                Label("另一个窗口正在学习", systemImage: "macwindow.on.rectangle").font(.title2)
                Text("在该窗口暂停后即可在这里继续。").foregroundStyle(.secondary)
            } else {
                Text(copy.title)
                    .font(.system(size: compact ? 23 : 28, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                Text(copy.detail)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 14) {
                    Button(action: primary) {
                        HStack(spacing: 12) {
                            Text(copy.action).lineLimit(1)
                            Image(systemName: "return").imageScale(.small).accessibilityHidden(true)
                        }
                        .font(.body.weight(.semibold))
                        .padding(.horizontal, 5)
                    }
                    .controlSize(.large)
                    .buttonStyle(.borderedProminent)
                    .focused($primaryFocused)
                    .defaultFocus($primaryFocused, true)
                    .keyboardShortcutIf(allowsShortcuts, .return, modifiers: [])
                    if sessions?.hasGroup == true && sessions?.writeError == nil && sessions?.readError == nil {
                        Button("结束本组…", action: discard).buttonStyle(.link)
                    }
                }
                .padding(.top, 5)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct DailyPlanRows: View {
    let plan: DailyPlan
    let allowsShortcuts: Bool
    let review: () -> Void
    let learn: () -> Void

    var body: some View {
        VStack(spacing: 10) {
            HStack {
                Text("今日计划").font(.headline).accessibilityAddTraits(.isHeader)
                Spacer()
                Label("连续学习 \(plan.activity.streak) 天", systemImage: "flame.fill")
                    .foregroundStyle(.secondary)
                    .font(.callout)
                    .help("按所有词书的正式学习记录统计，含今天")
            }
            VStack(spacing: 0) {
                Button(action: review) {
                    row(title: "复习旧词", icon: "clock.arrow.circlepath", color: .accentColor,
                        detail: plan.due > 0 ? "还有 \(plan.due) 个词到期" : "当前没有到期词",
                        numerator: plan.activity.reviews, total: plan.reviewTotal, unit: "次", key: "R")
                }
                .keyboardShortcutIf(allowsShortcuts, "r", modifiers: [])
                .disabled(plan.due == 0)
                Divider().padding(.leading, 52)
                Button(action: learn) {
                    row(title: plan.goal != nil && plan.newGroup == 0 && plan.available > 0 ? "加学新词" : "学习新词",
                        icon: "sparkles", color: .teal, detail: newDetail,
                        numerator: plan.plannedLearned, total: plan.goal, unit: "个", key: "L")
                }
                .keyboardShortcutIf(allowsShortcuts, "l", modifiers: [])
                .disabled(plan.available == 0)
            }
            .buttonStyle(.plain)
            .overlay { RoundedRectangle(cornerRadius: 12).stroke(.separator).allowsHitTesting(false) }
        }
    }

    private var newDetail: String {
        if plan.extra > 0 { return "另加学 \(plan.extra) 个" }
        if plan.available == 0 { return "已无剩余新词" }
        if plan.goal == nil { return "剩余 \(plan.available) 个" }
        if plan.newGroup == 0 { return "已达目标" }
        return "本组 \(plan.newGroup) 个"
    }

    private func row(
        title: String, icon: String, color: Color, detail: String,
        numerator: Int, total: Int?, unit: String, key: String
    ) -> some View {
        let value = total.map { $0 == 0 ? "0 \(unit)" : "\(numerator) / \($0) \(unit)" } ?? "已学 \(numerator) \(unit)"
        return HStack(spacing: 12) {
            Image(systemName: icon).font(.title3.weight(.medium))
                .foregroundStyle(color).frame(width: 26)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.body.weight(.medium))
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: true, vertical: false)
            .frame(minWidth: 98, alignment: .leading)
            if let total, total > 0 {
                ProgressView(value: Double(numerator), total: Double(total))
                    .tint(color)
                    .progressViewStyle(.linear)
                    .accessibilityHidden(true)
            } else {
                Spacer(minLength: 0)
            }
            Text(value).monospacedDigit().frame(minWidth: 80, alignment: .trailing)
            Text(key).font(.caption.weight(.medium)).frame(width: 22, height: 19)
                .background(.quaternary, in: RoundedRectangle(cornerRadius: 4))
                .foregroundStyle(.secondary)
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title)，\(value)，\(detail)")
    }
}

struct DailySummarySheet: View {
    @Environment(\.dismiss) private var dismiss
    let plan: DailyPlan
    let bookName: String

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("今日总结").font(.title2.bold())
            Text(bookName).foregroundStyle(.secondary).lineLimit(2)
            Divider()
            metric("已学新词", "\(plan.activity.learned) 个")
            if plan.extra > 0 { metric("其中加学", "\(plan.extra) 个") }
            metric("复习", "\(plan.activity.reviews) 次")
            metric("忘记", "\(plan.activity.forgotten) 次")
            metric("可练错词", "\(plan.activity.mistakes) 个")
            Divider()
            Button("完成") { dismiss() }
                .keyboardShortcut(.defaultAction)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .onExitCommand { dismiss() }
        }
        .padding(24).frame(width: 340)
    }

    private func metric(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(value).monospacedDigit()
        }
        .accessibilityElement(children: .combine)
    }
}

struct DailyCountSheet: View {
    @Environment(\.dismiss) private var dismiss
    let maximum: Int
    let extra: Bool
    @Binding var count: Int
    let confirm: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(extra ? "加学新词" : "选择新词数量").font(.title2.bold())
            HStack {
                Text("本组学习")
                Spacer()
                Button { count -= 1 } label: { Image(systemName: "minus").frame(width: 18, height: 16) }
                    .accessibilityLabel("减少一个新词")
                    .keyboardShortcut(.downArrow, modifiers: [])
                    .disabled(count <= 1)
                Text("\(count) 个").monospacedDigit().frame(minWidth: 48)
                    .accessibilityLabel("本组 \(count) 个新词")
                Button { count += 1 } label: { Image(systemName: "plus").frame(width: 18, height: 16) }
                    .accessibilityLabel("增加一个新词")
                    .keyboardShortcut(.upArrow, modifiers: [])
                    .disabled(count >= maximum)
            }
            Text("用 ↑ ↓ 调整本组数量，最多 \(maximum) 个。").foregroundStyle(.secondary)
            HStack {
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("开始学习", action: confirm).keyboardShortcut(.defaultAction)
            }
        }
        .padding(24).frame(width: 340)
        .onChange(of: maximum) { count = min(count, maximum) }
    }
}
