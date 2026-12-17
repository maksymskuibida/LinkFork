import XCTest
@testable import PickerCore

final class EventLogTests: XCTestCase {
    private func tempFolder() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("eventlog-\(UUID().uuidString)", isDirectory: true)
            .appendingPathComponent("logs", isDirectory: true)
    }

    func testLineFormatAndFolderCreated() throws {
        let folder = tempFolder()
        defer { try? FileManager.default.removeItem(at: folder.deletingLastPathComponent()) }
        let log = EventLog(folder: folder, now: { Date(timeIntervalSince1970: 1700000000.25) })
        log.write(.urlArrived, seq: 7)
        log.writeProcessStarted(pid: 42, kernelStartMicroseconds: 1_699_999_999_000_005)
        let text = try String(contentsOf: folder.appendingPathComponent("events.log"), encoding: .utf8)
        XCTAssertEqual(text, "1700000000.250000 url-arrived seq=7\n1700000000.250000 process-started pid=42 kernel-start=1699999999.000005\n")
    }

    func testEveryEventName() throws {
        let folder = tempFolder()
        defer { try? FileManager.default.removeItem(at: folder.deletingLastPathComponent()) }
        let log = EventLog(folder: folder)
        for e in EventLog.Event.allCases where e != .processStarted { log.write(e, seq: 1) }
        let text = try String(contentsOf: folder.appendingPathComponent("events.log"), encoding: .utf8)
        for name in ["url-arrived", "link-refused", "picker-shown", "rule-matched", "launch-failed",
            "handoff-started", "handoff-socket", "handoff-open", "chrome-active"] {
            XCTAssertTrue(text.contains(" \(name) seq=1"), name)
        }
    }

    func testRotation() throws {
        let folder = tempFolder()
        defer { try? FileManager.default.removeItem(at: folder.deletingLastPathComponent()) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let old = Data(repeating: UInt8(ascii: "o"), count: 1_048_576 - 100)
        try old.write(to: folder.appendingPathComponent("events.log"))
        let log = EventLog(folder: folder)
        for i in 0..<1000 { log.write(.urlArrived, seq: i) }
        let rotated = try Data(contentsOf: folder.appendingPathComponent("events.log.1"))
        XCTAssertTrue(rotated.starts(with: old))
        XCTAssertGreaterThan(rotated.count, 1_048_576)
        let size = (try FileManager.default.attributesOfItem(atPath: folder.appendingPathComponent("events.log").path)[.size] as? NSNumber)?.intValue ?? -1
        XCTAssertEqual(size, 0)
        log.write(.pickerShown, seq: 1)
        let fresh = try String(contentsOf: folder.appendingPathComponent("events.log"), encoding: .utf8)
        XCTAssertEqual(fresh.split(separator: "\n").count, 1)
    }
}
