import Foundation
import SQLite3
import XCTest
@testable import AgyPulseCore

/// POSIX `FastFileStat` 轻量元数据与 `SQLiteDatabaseHelper.readSummaryTitles` 缓存失效单测
final class FastFileStatTests: XCTestCase {
    func testFastFileStatReadAndOverwriteUpdates() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("fast-stat-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let fileURL = tmpDir.appendingPathComponent("sample.txt", isDirectory: false)
        XCTAssertNil(FastFileStat.read(path: fileURL.path))
        XCTAssertEqual(FastFileStat.modificationSec(path: fileURL.path), 0)

        try Data("hello".utf8).write(to: fileURL)
        let first = try XCTUnwrap(FastFileStat.read(path: fileURL.path))
        XCTAssertEqual(first.fileSize, 5)
        XCTAssertGreaterThan(first.mtimeSec, 0)
        XCTAssertGreaterThan(first.inode, 0)

        try Data("hello world!".utf8).write(to: fileURL)
        let second = try XCTUnwrap(FastFileStat.read(path: fileURL.path))
        XCTAssertEqual(second.fileSize, 12)
        XCTAssertGreaterThanOrEqual(second.mtimeSec, first.mtimeSec)
    }

    func testSummaryTitlesCacheHitsAndInvalidatesOnUpdateOrRemoval() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("summary-cache-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let dbURL = tmpDir.appendingPathComponent("conversation_summaries.db", isDirectory: false)
        try writeSummaryDB(at: dbURL.path, rows: [("conv-1", "初始标题")])

        let first = SQLiteDatabaseHelper.readSummaryTitles(in: tmpDir)
        XCTAssertEqual(first, ["conv-1": "初始标题"])
        XCTAssertEqual(SQLiteDatabaseHelper.readSummaryTitles(in: tmpDir), ["conv-1": "初始标题"])

        try writeSummaryDB(at: dbURL.path, rows: [("conv-1", "更新后标题"), ("conv-2", "新增会话")])
        let updated = SQLiteDatabaseHelper.readSummaryTitles(in: tmpDir)
        XCTAssertEqual(updated, ["conv-1": "更新后标题", "conv-2": "新增会话"])

        try FileManager.default.removeItem(at: dbURL)
        let removed = SQLiteDatabaseHelper.readSummaryTitles(in: tmpDir)
        XCTAssertTrue(removed.isEmpty)
    }

    private func writeSummaryDB(at path: String, rows: [(String, String)]) throws {
        try? FileManager.default.removeItem(atPath: path)
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(path, &db), SQLITE_OK)
        defer { if let db { sqlite3_close(db) } }

        let createSQL = "CREATE TABLE conversation_summaries (conversation_id TEXT PRIMARY KEY, title TEXT);"
        XCTAssertEqual(sqlite3_exec(db, createSQL, nil, nil, nil), SQLITE_OK)
        for (cid, title) in rows {
            let escaped = title.replacingOccurrences(of: "'", with: "''")
            let insertSQL = "INSERT INTO conversation_summaries (conversation_id, title) VALUES ('\(cid)', '\(escaped)');"
            XCTAssertEqual(sqlite3_exec(db, insertSQL, nil, nil, nil), SQLITE_OK)
        }
    }
}
