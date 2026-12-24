//
//  SettingsViewModel.swift
//  Kotoba
//
//  Created by Codex on 2026/6/16.
//

import Combine
import Foundation
import SwiftData

enum KotobaBackupExportKind {
    case full
    case rawCopy

    var successMessage: String {
        switch self {
        case .full:
            return "全部数据备份已导出。"
        case .rawCopy:
            return "原始数据已另存。请保留之前的备份，这份副本需要修复后才能恢复。"
        }
    }

    var fileNamePrefix: String {
        switch self {
        case .full:
            return "Kotoba_Backup"
        case .rawCopy:
            return "Kotoba_RawData"
        }
    }
}

@MainActor
final class SettingsViewModel: ObservableObject {
    @Published var exportDocument: VocabularyCSVDocument?
    @Published var backupDocument: KotobaBackupDocument?
    @Published var isExporterPresented = false
    @Published var isBackupExporterPresented = false
    @Published var backupExportWarning: String?
    @Published var isBackupImporterPresented = false
    @Published var isBackupImportConfirmationPresented = false
    @Published var backupImportStrategy: KotobaBackupImportStrategy = .merge
    @Published private(set) var isImportingBackup = false
    @Published private(set) var isReadingLocalBackup = false
    @Published private(set) var backupImportSummary: String?
    @Published private(set) var backupImportStatus: String?
    @Published private(set) var backupExportKind: KotobaBackupExportKind = .full
    @Published var errorMessage: String?
    @Published var successMessage: String?

    private let exportService: VocabularyCSVExportService
    private let backupService: KotobaBackupService
    private var backupImporter: (any KotobaBackupImporting)?
    private var pendingBackupImportData: Data?
    private var localExportDay: String?
    private var backupExportTask: Task<Void, Never>?
    private var backupImportTask: Task<Void, Never>?

    init(
        exportService: VocabularyCSVExportService? = nil,
        backupService: KotobaBackupService? = nil,
        backupImporter: (any KotobaBackupImporting)? = nil
    ) {
        self.exportService = exportService ?? VocabularyCSVExportService()
        self.backupService = backupService ?? KotobaBackupService()
        self.backupImporter = backupImporter
    }

    var defaultBackupFileName: String {
        if let localExportDay { return "Kotoba_Backup_\(localExportDay).json" }
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        return "\(backupExportKind.fileNamePrefix)_\(formatter.string(from: Date())).json"
    }

    func prepareExport(context: ModelContext) {
        do {
            let csv = try exportService.exportCSV(in: context)
            exportDocument = VocabularyCSVDocument(text: csv)
            isExporterPresented = true
            errorMessage = nil
        } catch {
            errorMessage = "导出失败：\(error.localizedDescription)"
        }
    }

    func handleExportCompletion(_ result: Result<URL, Error>) {
        switch result {
        case .success:
            successMessage = "词书 CSV 已导出。"
        case .failure(let error):
            errorMessage = "导出失败：\(error.localizedDescription)"
        }
    }

    func prepareFullBackupExport(context: ModelContext) {
        backupExportTask?.cancel()
        localExportDay = nil
        backupDocument = nil
        backupExportWarning = nil
        successMessage = nil
        errorMessage = nil
        do {
            let snapshot = try backupService.makeBackup(in: context)
            backupExportTask = Task { [weak self, snapshot] in
                do {
                    let (data, warning) = try await Task.detached(priority: .userInitiated) { () -> (Data, String?) in
                        do {
                            return (try KotobaBackupService().encodeFullBackup(snapshot), nil)
                        } catch let issue as KotobaBackupValidationError {
                            return (try KotobaBackupService.encodeBackupSnapshot(snapshot), issue.localizedDescription)
                        }
                    }.value
                    guard !Task.isCancelled else { return }
                    self?.backupDocument = KotobaBackupDocument(data: data)
                    self?.backupExportKind = warning == nil ? .full : .rawCopy
                    self?.backupExportWarning = warning
                    self?.isBackupExporterPresented = warning == nil
                } catch {
                    guard !Task.isCancelled else { return }
                    self?.errorMessage = "备份导出失败：\(error.localizedDescription)"
                }
            }
        } catch {
            errorMessage = "备份导出失败：\(error.localizedDescription)"
        }
    }

    func confirmRawCopyExport() {
        guard backupExportKind == .rawCopy, backupDocument != nil else { return }
        backupExportWarning = nil
        isBackupExporterPresented = true
    }

    func cancelRawCopyExport() {
        backupExportWarning = nil
        backupDocument = nil
    }

    func handleBackupExportCompletion(_ result: Result<URL, Error>) {
        backupDocument = nil
        localExportDay = nil
        switch result {
        case .success:
            successMessage = backupExportKind.successMessage
        case .failure(let error):
            errorMessage = "备份导出失败：\(error.localizedDescription)"
        }
    }

    enum LocalAction { case export, restore }

    func prepareLocalBackup(
        _ entry: LocalBackup, from backups: AutomaticBackupCoordinator, action: LocalAction
    ) async {
        guard !isReadingLocalBackup, !isImportingBackup, !backups.isRestoring else { return }
        backupExportTask?.cancel()
        isReadingLocalBackup = true
        defer { isReadingLocalBackup = false }
        errorMessage = nil
        successMessage = nil
        do {
            let data = try await backups.data(for: entry)
            switch action {
            case .export:
                localExportDay = entry.day
                backupExportKind = .full
                backupDocument = KotobaBackupDocument(data: data)
                isBackupExporterPresented = true
            case .restore:
                stage(data, date: entry.date, books: entry.bookCount, words: entry.wordCount, logs: entry.logCount)
            }
        } catch {
            errorMessage = "无法读取本地备份：\(error.localizedDescription)"
        }
    }

    func prepareBackupImport(from url: URL) {
        guard !isImportingBackup else { return }
        let didAccess = url.startAccessingSecurityScopedResource()
        defer {
            if didAccess {
                url.stopAccessingSecurityScopedResource()
            }
        }

        do {
            let data = try Data(contentsOf: url)
            try stageBackupImport(data: data)
        } catch {
            pendingBackupImportData = nil
            errorMessage = "备份文件无效：\(error.localizedDescription)"
        }
    }

    func stageBackupImport(data: Data) throws {
        guard !isImportingBackup else {
            throw KotobaBackupImportError.alreadyInProgress
        }

        let snapshot = try backupService.decodeBackup(from: data)
        stage(data, date: snapshot.exportedAt, books: snapshot.wordBooks.count,
              words: snapshot.vocabularyWords.count, logs: snapshot.reviewLogs.count)
    }

    private func stage(_ data: Data, date: Date, books: Int, words: Int, logs: Int) {
        backupImportSummary = "\(date.formatted(date: .abbreviated, time: .shortened)) · \(books) 本词书 · \(words) 个词条 · \(logs) 条复习记录"
        pendingBackupImportData = data
        backupImportStrategy = .merge
        isBackupImportConfirmationPresented = true
        errorMessage = nil
    }

    func cancelBackupImport() {
        guard !isImportingBackup else { return }
        pendingBackupImportData = nil
        backupImportSummary = nil
        isBackupImportConfirmationPresented = false
    }

    func confirmBackupImport(
        context: ModelContext, automaticBackups: AutomaticBackupCoordinator? = nil,
        sessions: StudySessionCoordinator? = nil
    ) {
        guard !isImportingBackup, let pendingBackupImportData else {
            return
        }

        let importer = backupImporter ?? KotobaBackupImportCoordinator(modelContainer: context.container)
        backupImporter = importer
        let strategy = backupImportStrategy

        isImportingBackup = true
        backupImportStatus = "正在导入备份…"
        errorMessage = nil
        successMessage = nil

        backupImportTask = Task { [weak self, importer, pendingBackupImportData, strategy, context] in
            do {
                try await automaticBackups?.beginRestore()
                var changed = false
                defer { automaticBackups?.finishRestore(changed: changed) }
                try sessions?.beginImport()
                defer { sessions?.finishImport(changed: changed, context: context) }
                let result = try await importer.importBackup(from: pendingBackupImportData, strategy: strategy)
                changed = result.insertedWordBookCount + result.insertedWordCount + result.insertedProgressCount
                    + result.insertedReviewLogCount + result.updatedCount > 0

                // SwiftData publishes saves from the sibling context. Processing
                // pending changes here ensures observation is delivered before
                // the success state is shown and subsequent screens re-fetch.
                context.processPendingChanges()
                StudyStatisticsService.invalidateCache()

                self?.pendingBackupImportData = nil
                self?.backupImportSummary = nil
                self?.isBackupImportConfirmationPresented = false
                self?.successMessage = "备份导入完成：新增词书 \(result.insertedWordBookCount)，新增词条 \(result.insertedWordCount)，新增复习记录 \(result.insertedReviewLogCount)。"
            } catch {
                self?.errorMessage = "备份导入失败：\(error.localizedDescription)"
            }

            self?.isImportingBackup = false
            self?.backupImportStatus = nil
            self?.backupImportTask = nil
        }
    }

}
