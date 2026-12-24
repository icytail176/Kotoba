//
//  CSVParserTests.swift
//  KotobaTests
//
//  Created by Codex on 2026/6/16.
//

import XCTest
@testable import Kotoba

final class CSVParserTests: XCTestCase {
    func testMultibyteAndCombiningCharactersNextToDelimitersStayInTheirFields() throws {
        let table = try CSVParser().parse("a,b,c,d\r\n𠮷,か\u{3099},\u{0301}e,\"🍵,茶\"\n空,,,")
        XCTAssertEqual(table.rows.map(\.fields), [["𠮷", "か\u{3099}", "\u{0301}e", "🍵,茶"], ["空", "", "", ""]])
    }

    func testQuotedBOMHeaderAndMixedLineEndingsKeepPhysicalRowNumbers() throws {
        let csv = "\u{FEFF}\"expression\",exampleJapanese\r\n\r\n確認,\"一行目\r\n二行目\"\r水,水です。\n"
        let table = try CSVParser().parse(csv)

        XCTAssertEqual(table.headers, ["expression", "exampleJapanese"])
        XCTAssertEqual(table.rows, [
            CSVRecord(lineNumber: 3, fields: ["確認", "一行目\n二行目"]),
            CSVRecord(lineNumber: 5, fields: ["水", "水です。"])
        ])
    }

    func testUnclosedQuoteAfterCRLFReportsRecordStart() {
        XCTAssertThrowsError(try CSVParser().parse("a,b\r\n1,2\r\n3,\"未完成\r\n下一行")) { error in
            XCTAssertEqual(error as? CSVParserError, .unterminatedQuotedField(line: 3))
        }
    }

    func testParsesQuotedCommasAndEscapedQuotes() throws {
        let csv = """
        expression,exampleJapanese
        確認,"先生は「""確認、お願いします""」と言いました。"
        """

        let table = try CSVParser().parse(csv)

        XCTAssertEqual(table.headers, ["expression", "exampleJapanese"])
        XCTAssertEqual(table.rows.count, 1)
        XCTAssertEqual(table.rows.first?.fields[0], "確認")
        XCTAssertEqual(table.rows.first?.fields[1], "先生は「\"確認、お願いします\"」と言いました。")
    }

    func testIgnoresEmptyLinesAndKeepsPhysicalLineNumbers() throws {
        let csv = """
        expression,reading

        学生,がくせい

        水,みず
        """

        let table = try CSVParser().parse(csv)

        XCTAssertEqual(table.rows.map(\.lineNumber), [3, 5])
        XCTAssertEqual(table.rows.map { $0.fields[0] }, ["学生", "水"])
    }

    func testParsesQuotedNewlineAsSingleField() throws {
        let csv = "expression,exampleJapanese\n確認,\"一行目\n二行目\"\n"

        let table = try CSVParser().parse(csv)

        XCTAssertEqual(table.rows.count, 1)
        XCTAssertEqual(table.rows.first?.lineNumber, 2)
        XCTAssertEqual(table.rows.first?.fields[1], "一行目\n二行目")
    }

    func testThrowsForUnterminatedQuote() {
        let csv = "expression,exampleJapanese\n確認,\"未完成\n"

        XCTAssertThrowsError(try CSVParser().parse(csv)) { error in
            XCTAssertEqual(error as? CSVParserError, .unterminatedQuotedField(line: 2))
        }
    }
}
