import SwiftData
import SwiftUI

struct StudyView: View {
    @Environment(\.modelContext) private var modelContext
    @ObservedObject var viewModel: StudySessionViewModel
    @State private var confirmsSkip = false
    let completedTitle: String
    let completedMessage: String
    let onReturnHome: () -> Void

    var body: some View {
        Group {
            if let coordinator = viewModel.coordinator, coordinator.owner == viewModel.ownerID,
               coordinator.isBlocked {
                if coordinator.isImporting {
                    ProgressView("正在恢复备份，学习已暂停…")
                } else {
                    VStack(spacing: 16) {
                        EmptyStateView(
                            systemImage: "exclamationmark.triangle", title: "本组已暂停",
                            message: coordinator.warning ?? "请返回首页核对学习进度。"
                        )
                        if coordinator.writeError != nil {
                            Button("重试保存") { viewModel.retryCheckpoint(context: modelContext) }
                                .buttonStyle(.borderedProminent)
                        }
                        Button("返回首页", action: onReturnHome)
                    }
                }
            } else if let summary = viewModel.summary {
                StudySummaryView(summary: summary, onReturnHome: onReturnHome)
            } else if viewModel.hasRecoverableRatingSaveFailure {
                VStack(spacing: 16) {
                    EmptyStateView(
                        systemImage: "exclamationmark.triangle",
                        title: "评价保存失败",
                        message: viewModel.errorMessage ?? "评价尚未保存，可以重试或返回当前卡片。"
                    )
                    HStack {
                        Button("重试保存") { viewModel.retrySavingRating(context: modelContext) }
                            .buttonStyle(.borderedProminent)
                        Button("返回卡片") { viewModel.cancelRatingSaveFailure() }
                            .buttonStyle(.bordered)
                    }
                }
            } else if viewModel.hasRecoverableSpellingSaveFailure {
                VStack(spacing: 16) {
                    EmptyStateView(
                        systemImage: "exclamationmark.triangle",
                        title: "拼写记录待保存",
                        message: viewModel.errorMessage ?? "学习进度已保存，但拼写记录尚未保存。"
                    )
                    HStack {
                        Button("重试保存") { viewModel.retrySavingSpelling(context: modelContext) }
                            .buttonStyle(.borderedProminent)
                        Button("跳过拼写记录…") { confirmsSkip = true }
                            .buttonStyle(.bordered)
                    }
                }
            } else if let errorMessage = viewModel.errorMessage {
                EmptyStateView(systemImage: "exclamationmark.triangle", title: "学习队列加载失败", message: errorMessage)
            } else if viewModel.isSpellingActive, let spelling = viewModel.spellingModel {
                SpellingView(viewModel: spelling)
            } else if let item = viewModel.currentItem {
                StudyCardView(
                    item: item,
                    progressText: viewModel.progressText,
                    isAnswerVisible: viewModel.isAnswerVisible,
                    isSubmittingRating: viewModel.isSubmittingRating,
                    conjugation: viewModel.currentConjugation,
                    onShowAnswer: { viewModel.showAnswer() },
                    onToggleFavorite: { viewModel.handleShortcut(.toggleFavorite, context: modelContext) },
                    onRate: { viewModel.handleShortcut(.rate($0), context: modelContext) },
                    onPause: onReturnHome
                )
            } else {
                EmptyStateView(systemImage: "checkmark.circle", title: completedTitle, message: completedMessage)
            }
        }
        .alert("跳过拼写记录？", isPresented: $confirmsSkip) {
            Button("取消", role: .cancel) {}
            Button("跳过未保存的拼写", role: .destructive) { viewModel.continueAfterSpellingSaveFailure() }
        } message: {
            Text("未保存的拼写错误和提示记录将丢失，已保存的正式评价不会改变。")
        }
    }
}

#Preview {
    StudyView(viewModel: StudySessionViewModel(), completedTitle: "今日学习已完成", completedMessage: "暂无待学词。") {}
        .modelContainer(PreviewModelContainer.make())
        .frame(width: 760, height: 620)
}
