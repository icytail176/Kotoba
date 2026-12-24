import SwiftUI

struct AutomaticBackupSection: View {
    let backups: AutomaticBackupCoordinator
    @ObservedObject var model: SettingsViewModel

    private var busy: Bool {
        !backups.isReady || backups.isRestoring || model.isImportingBackup || model.isReadingLocalBackup
    }

    var body: some View {
        Section("本地自动备份") {
            Toggle("自动备份学习数据", isOn: Binding(
                get: { backups.isEnabled }, set: { backups.setEnabled($0) }
            ))
            .disabled(busy || backups.isSaving)

            LabeledContent("上次成功备份") {
                if let latest = backups.entries.first {
                    Text(latest.date.formatted(date: .abbreviated, time: .shortened))
                } else {
                    Text("暂无备份").foregroundStyle(.secondary)
                }
            }
            if let error = backups.lastError {
                Label("上次备份未完成：\(error)", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
                    .textSelection(.enabled)
            }
            HStack {
                Button {
                    Task { await backups.backUpNow() }
                } label: {
                    Label(backups.lastError == nil ? "立即备份" : "重试备份", systemImage: "externaldrive.badge.plus")
                }
                .disabled(busy || backups.isSaving)
                if backups.isSaving {
                    ProgressView().controlSize(.small)
                    Text("正在校验并保存…")
                } else if backups.isEnabled && backups.scheduledAt != nil {
                    Text("有更改等待备份").foregroundStyle(.secondary)
                }
            }
            if !backups.entries.isEmpty {
                DisclosureGroup("查看本地备份（\(backups.entries.count)）") {
                    ForEach(backups.entries) { entry in
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(entry.date.formatted(date: .abbreviated, time: .shortened))
                                Text("\(entry.wordCount) 个词条 · \(ByteCountFormatter.string(fromByteCount: Int64(entry.byteCount), countStyle: .file))")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("另存为…") {
                                Task { await model.prepareLocalBackup(entry, from: backups, action: .export) }
                            }
                            Button("恢复…") {
                                Task { await model.prepareLocalBackup(entry, from: backups, action: .restore) }
                            }
                        }
                        .disabled(busy || backups.isSaving)
                        .padding(.vertical, 4)
                    }
                }
            }
            Text("每天保留一份，最多保留最近 7 个有备份的日期。关闭后保留已有副本。备份仅存于本机，建议定期另存到其他设备。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}
