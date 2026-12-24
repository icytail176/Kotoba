//
//  CSVParser.swift
//  Kotoba
//
//  Created by Codex on 2026/6/16.
//

import Foundation

struct CSVTable: Equatable {
    let headers: [String]
    let rows: [CSVRecord]
}

struct CSVRecord: Equatable {
    let lineNumber: Int
    let fields: [String]
}

enum CSVParserError: LocalizedError, Equatable {
    case emptyFile
    case unterminatedQuotedField(line: Int)

    var errorDescription: String? {
        switch self {
        case .emptyFile:
            return "CSV 文件为空。"
        case .unterminatedQuotedField(let line):
            return "第 \(line) 行存在未闭合的双引号。"
        }
    }
}

struct CSVParser {
    func parse(_ text: String) throws -> CSVTable {
        var input = text
        let records = try input.withUTF8 { try parseRecords($0) }
        guard let headerRecord = records.first else {
            throw CSVParserError.emptyFile
        }

        return CSVTable(headers: headerRecord.fields, rows: Array(records.dropFirst()))
    }

    private func parseRecords(_ bytes: UnsafeBufferPointer<UInt8>) throws -> [CSVRecord] {
        var records: [CSVRecord] = []
        var fields: [String] = []
        // CSV delimiters are ASCII. They cannot occur inside a multibyte UTF-8 character.
        let quote = UInt8(ascii: "\"")
        let comma = UInt8(ascii: ",")
        let cr = UInt8(ascii: "\r")
        let lf = UInt8(ascii: "\n")
        var field: [UInt8] = []
        var isInsideQuotes = false
        var lineNumber = 1
        var recordStartLine = 1
        var index = bytes.startIndex
        if bytes.starts(with: [0xEF, 0xBB, 0xBF]) {
            index = 3
        }

        func finishField() {
            fields.append(String(decoding: field, as: UTF8.self))
            field.removeAll(keepingCapacity: true)
        }

        while index < bytes.endIndex {
            let byte = bytes[index]
            index += 1

            // All four delimiters are at or below the comma in ASCII.
            if byte > comma {
                field.append(byte)
            } else if byte == cr || byte == lf {
                if byte == cr, index < bytes.endIndex, bytes[index] == lf {
                    index += 1
                }
                lineNumber += 1
                if isInsideQuotes {
                    field.append(lf)
                } else {
                    finishField()
                    appendRecordIfNeeded(fields: fields, lineNumber: recordStartLine, to: &records)
                    fields = []
                    recordStartLine = lineNumber
                }
            } else if byte == quote, isInsideQuotes {
                if index < bytes.endIndex, bytes[index] == quote {
                    field.append(quote)
                    index += 1
                } else {
                    isInsideQuotes = false
                }
            } else if byte == quote, field.isEmpty {
                isInsideQuotes = true
            } else if byte == comma, !isInsideQuotes {
                finishField()
            } else {
                field.append(byte)
            }
        }

        if isInsideQuotes {
            throw CSVParserError.unterminatedQuotedField(line: recordStartLine)
        }
        if !fields.isEmpty || !field.isEmpty {
            finishField()
            appendRecordIfNeeded(fields: fields, lineNumber: recordStartLine, to: &records)
        }
        return records
    }

    private func appendRecordIfNeeded(fields: [String], lineNumber: Int, to records: inout [CSVRecord]) {
        guard fields.contains(where: { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) else {
            return
        }

        records.append(CSVRecord(lineNumber: lineNumber, fields: fields))
    }
}
