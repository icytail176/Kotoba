//
//  VocabularyCSVExportService.swift
//  Kotoba
//
//  Created by Codex on 2026/6/16.
//

import Foundation
import SwiftData

struct VocabularyExportRow: Equatable {
    let expression: String
    let reading: String
    let meaningChinese: String
    let partOfSpeech: String
    let exampleJapanese: String
    let exampleChinese: String
    let jlptLevel: String
    let tags: [String]
}

struct VocabularyCSVExportService {
    private static let headers = [
        "expression",
        "reading",
        "meaningChinese",
        "partOfSpeech",
        "exampleJapanese",
        "exampleChinese",
        "jlptLevel",
        "tags"
    ]

    @MainActor
    func exportCSV(in context: ModelContext) throws -> String {
        let descriptor = FetchDescriptor<VocabularyWord>(
            sortBy: [
                SortDescriptor(\.japanese, order: .forward),
                SortDescriptor(\.kana, order: .forward)
            ]
        )
        let words = try context.fetch(descriptor)

        return makeCSV(from: words.lazy.map { word in
            VocabularyExportRow(
                expression: word.japanese,
                reading: word.kana,
                meaningChinese: word.chineseMeaning,
                partOfSpeech: word.partOfSpeech,
                exampleJapanese: word.exampleJapanese,
                exampleChinese: word.exampleChinese,
                jlptLevel: word.jlptLevel,
                tags: word.tags
            )
        })
    }

    func makeCSV(from rows: some Sequence<VocabularyExportRow>) -> String {
        var csv = Self.headers.joined(separator: ",") + "\n"
        for row in rows {
            csv += CSVWriter.line([
                row.expression,
                row.reading,
                row.meaningChinese,
                row.partOfSpeech,
                row.exampleJapanese,
                row.exampleChinese,
                row.jlptLevel,
                row.tags.joined(separator: ";")
            ])
            csv.append("\n")
        }
        return csv
    }
}

enum CSVWriter {
    static func line(_ fields: [String]) -> String {
        var line = ""
        for (index, field) in fields.enumerated() {
            if index > 0 { line.append(",") }
            // Delimiters are bytes, even in CRLF pairs or next to combining marks.
            let bytes = field.utf8
            let hasQuote = bytes.contains(UInt8(ascii: "\""))
            if hasQuote || bytes.contains(UInt8(ascii: ",")) || bytes.contains(10) || bytes.contains(13) {
                line.append("\"")
                line += hasQuote ? field.replacingOccurrences(of: "\"", with: "\"\"", options: .literal) : field
                line.append("\"")
            } else {
                line += field
            }
        }
        return line
    }
}
