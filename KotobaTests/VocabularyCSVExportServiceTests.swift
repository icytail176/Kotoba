//
//  VocabularyCSVExportServiceTests.swift
//  KotobaTests
//
//  Created by Codex on 2026/6/16.
//

import XCTest
@testable import Kotoba

final class VocabularyCSVExportServiceTests: XCTestCase {
    func testRoundTripKeepsCRLFAndCombiningMarksInTheCorrectFields() throws {
        let row = VocabularyExportRow(
            expression: "今日", reading: "きょう", meaningChinese: "今,\u{0301}天", partOfSpeech: "名词",
            exampleJapanese: "一行目\r\n二行目", exampleChinese: "答\"\u{0301}案", jlptLevel: "N5", tags: []
        )
        let csv = VocabularyCSVExportService().makeCSV(from: [row, row])
        let table = try CSVParser().parse(csv)
        XCTAssertEqual(table.rows.map(\.lineNumber), [2, 4])
        XCTAssertEqual(table.rows.first?.fields, ["今日", "きょう", "今,\u{0301}天", "名词", "一行目\n二行目", "答\"\u{0301}案", "N5", ""])
    }

    func testQualityReportEscapesEmbeddedCRLF() throws {
        let report = VocabularyImportQualityReport(
            totalRows: 1,
            issues: [.init(severity: .warning, lineNumber: 3, expression: "今日", reason: "第一行\r\n第二行")],
            conjugatableMissingValidDataCount: 0
        )
        let table = try CSVParser().parse(report.makeCSVReport())
        XCTAssertEqual(table.rows.map(\.fields), [["警告", "3", "今日", "第一行\n第二行"]])
    }

    func testExportEscapesCommasQuotesAndNewlines() {
        let service = VocabularyCSVExportService()
        let csv = service.makeCSV(from: [
            VocabularyExportRow(
                expression: "食べる",
                reading: "たべる",
                meaningChinese: "吃, 食用",
                partOfSpeech: "动词",
                exampleJapanese: "彼は「ご飯」を食べる\n水も飲む。",
                exampleChinese: "他说\"好\"。",
                jlptLevel: "N5",
                tags: ["生活", "动作"]
            )
        ])

        XCTAssertTrue(csv.hasPrefix("expression,reading,meaningChinese,partOfSpeech,exampleJapanese,exampleChinese,jlptLevel,tags\n"))
        XCTAssertTrue(csv.contains("\"吃, 食用\""))
        XCTAssertTrue(csv.contains("\"彼は「ご飯」を食べる\n水も飲む。\""))
        XCTAssertTrue(csv.contains("\"他说\"\"好\"\"。\""))
        XCTAssertTrue(csv.contains("生活;动作"))
        XCTAssertEqual(try? CSVParser().parse(csv).headers.count, 8)
        XCTAssertEqual(
            try? CSVParser().parse(csv).headers,
            ["expression", "reading", "meaningChinese", "partOfSpeech", "exampleJapanese", "exampleChinese", "jlptLevel", "tags"]
        )
    }
}
