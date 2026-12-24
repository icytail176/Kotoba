//
//  SettingsBackupImportTests.swift
//  KotobaTests
//

import SwiftData
import XCTest
@testable import Kotoba

@MainActor
final class SettingsBackupImportTests: XCTestCase {
    func testUnlinkedProgressCanBeSavedIntactOnlyAfterRawCopyConfirmation() async throws {
        let container = try makeInMemoryTestContainer()
        let context = container.mainContext
        let progress = LearningProgress(reviewCount: 7)
        context.insert(progress)
        try context.save()
        let viewModel = SettingsViewModel()

        viewModel.prepareFullBackupExport(context: context)
        await waitUntil { viewModel.backupExportWarning != nil }
        XCTAssertTrue(viewModel.backupExportWarning?.contains("学习进度没有关联单词") == true)
        XCTAssertFalse(viewModel.isBackupExporterPresented)
        XCTAssertNil(viewModel.successMessage)
        XCTAssertNil(viewModel.errorMessage)
        XCTAssertTrue(viewModel.defaultBackupFileName.hasPrefix("Kotoba_RawData_"))

        viewModel.confirmRawCopyExport()
        XCTAssertTrue(viewModel.isBackupExporterPresented)
        XCTAssertNil(viewModel.backupExportWarning)
        let data = try XCTUnwrap(viewModel.backupDocument?.data)
        let copy = try KotobaBackupService().decodeBackup(from: data)
        XCTAssertEqual(copy.learningProgress.map(\.id), [progress.id])
        XCTAssertEqual(copy.learningProgress.first?.reviewCount, 7)
        XCTAssertNil(copy.learningProgress.first?.wordID)
        XCTAssertFalse(context.hasChanges)
        viewModel.handleBackupExportCompletion(.success(URL(fileURLWithPath: "/tmp/copy.json")))
        XCTAssertTrue(viewModel.successMessage?.contains("需要修复") == true)
        XCTAssertNil(viewModel.backupDocument)
    }

    func testCancellingRawCopyDoesNotAffectNextValidBackup() async throws {
        let container = try makeInMemoryTestContainer()
        let context = container.mainContext
        let word = VocabularyWord(japanese: "猫", kana: "ねこ", chineseMeaning: "猫", jlptLevel: "N5")
        context.insert(word)
        try context.save()
        let viewModel = SettingsViewModel()
        viewModel.prepareFullBackupExport(context: context)
        await waitUntil { viewModel.backupExportWarning != nil }
        viewModel.cancelRawCopyExport()
        XCTAssertNil(viewModel.backupDocument)
        XCTAssertNil(viewModel.backupExportWarning)
        XCTAssertFalse(viewModel.isBackupExporterPresented)
        XCTAssertFalse(context.hasChanges)

        let book = WordBook(name: "动物")
        context.insert(book)
        word.wordBook = book
        try context.save()
        viewModel.prepareFullBackupExport(context: context)
        await waitUntil { viewModel.isBackupExporterPresented }
        XCTAssertNil(viewModel.backupExportWarning)
        XCTAssertTrue(viewModel.defaultBackupFileName.hasPrefix("Kotoba_Backup_"))
        let data = try XCTUnwrap(viewModel.backupDocument?.data)
        let target = try makeInMemoryTestContainer()
        let result = try KotobaBackupService().importBackup(from: data, strategy: .merge, in: target.mainContext)
        XCTAssertEqual(result.insertedWordCount, 1)
        let fresh = ModelContext(target)
        let restored = try fresh.fetch(FetchDescriptor<VocabularyWord>())
        XCTAssertEqual(restored.first?.wordBook?.id, book.id)
    }

    func testImportingStateIsTrueUntilSuccessThenClears() async throws {
        let container = try makeInMemoryTestContainer()
        let importer = ControlledBackupImporter()
        let viewModel = SettingsViewModel(backupImporter: importer)
        try viewModel.stageBackupImport(data: try validBackupData())

        viewModel.confirmBackupImport(context: container.mainContext)

        XCTAssertTrue(viewModel.isImportingBackup)
        XCTAssertEqual(viewModel.backupImportStatus, "正在导入备份…")
        await importer.waitUntilStarted()
        XCTAssertTrue(viewModel.isImportingBackup)

        await importer.succeed()
        await waitUntil { !viewModel.isImportingBackup }

        XCTAssertNil(viewModel.backupImportStatus)
        XCTAssertFalse(viewModel.isBackupImportConfirmationPresented)
        XCTAssertNotNil(viewModel.successMessage)
        XCTAssertNil(viewModel.errorMessage)
    }

    func testImportingStateClearsAndErrorPropagatesAfterFailure() async throws {
        let container = try makeInMemoryTestContainer()
        let importer = ControlledBackupImporter()
        let viewModel = SettingsViewModel(backupImporter: importer)
        try viewModel.stageBackupImport(data: try validBackupData())

        viewModel.confirmBackupImport(context: container.mainContext)
        await importer.waitUntilStarted()
        await importer.fail()
        await waitUntil { !viewModel.isImportingBackup }

        XCTAssertNil(viewModel.backupImportStatus)
        XCTAssertTrue(viewModel.isBackupImportConfirmationPresented)
        XCTAssertNil(viewModel.successMessage)
        XCTAssertTrue(viewModel.errorMessage?.contains("备份导入失败") == true)
    }

    func testRapidRepeatedConfirmationStartsOnlyOneViewModelTask() async throws {
        let container = try makeInMemoryTestContainer()
        let importer = ControlledBackupImporter()
        let viewModel = SettingsViewModel(backupImporter: importer)
        try viewModel.stageBackupImport(data: try validBackupData())

        viewModel.confirmBackupImport(context: container.mainContext)
        viewModel.confirmBackupImport(context: container.mainContext)
        await importer.waitUntilStarted()

        let callCount = await importer.callCount()
        XCTAssertEqual(callCount, 1)
        await importer.succeed()
        await waitUntil { !viewModel.isImportingBackup }
    }

    private func validBackupData() throws -> Data {
        let date = Date(timeIntervalSinceReferenceDate: 10)
        let bookID = UUID()
        let backup = KotobaBackupFile(
            appVersion: "test",
            schemaVersion: KotobaBackupService.schemaVersion,
            exportedAt: date,
            wordBooks: [
                BackupWordBook(
                    id: bookID,
                    name: "UI 测试",
                    bookDescription: "",
                    createdAt: date,
                    updatedAt: date,
                    isBuiltIn: false
                )
            ],
            vocabularyWords: [],
            learningProgress: [],
            reviewLogs: []
        )
        return try KotobaBackupService.encodeBackupSnapshot(backup)
    }

    private func waitUntil(
        timeout: Duration = .seconds(1),
        condition: @escaping @MainActor () -> Bool
    ) async {
        let deadline = ContinuousClock.now.advanced(by: timeout)
        while !condition(), ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(1))
        }
        XCTAssertTrue(condition())
    }
}

private enum ControlledBackupImporterError: Error, Sendable {
    case expected
}

private actor ControlledBackupImporter: KotobaBackupImporting {
    private var started = false
    private var calls = 0
    private var continuation: CheckedContinuation<KotobaBackupImportResult, Error>?

    func importBackup(
        from data: Data,
        strategy: KotobaBackupImportStrategy
    ) async throws -> KotobaBackupImportResult {
        calls += 1
        started = true
        return try await withCheckedThrowingContinuation { continuation = $0 }
    }

    func waitUntilStarted() async {
        while !started {
            await Task.yield()
        }
    }

    func callCount() -> Int {
        calls
    }

    func succeed() {
        continuation?.resume(returning: KotobaBackupImportResult(
            insertedWordBookCount: 1,
            insertedWordCount: 0,
            insertedProgressCount: 0,
            insertedReviewLogCount: 0,
            updatedCount: 0,
            skippedCount: 0
        ))
        continuation = nil
    }

    func fail() {
        continuation?.resume(throwing: ControlledBackupImporterError.expected)
        continuation = nil
    }
}
