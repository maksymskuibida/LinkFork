import Foundation
import XCTest

@testable import PickerCore

/// Probe p1: a rules.json that is a FIFO must not block RulesFileStore.load() (TH-5).
final class ProbeRulesFifoTests: XCTestCase {
  func testProbeFifoRulesFileDoesNotBlockLoad() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let rootPath = root.path
    let fifo = root.appendingPathComponent("rules.json").path
    XCTAssertEqual(mkfifo(fifo, 0o600), 0)
    let done = expectation(description: "load returned")
    DispatchQueue.global().async {
      let home = URL(fileURLWithPath: rootPath)
      let store = RulesFileStore(
        environment: AppEnvironment(environment: ["LINKFORK_SUPPORT_DIR": rootPath], home: home))
      _ = store.load()
      done.fulfill()
    }
    wait(for: [done], timeout: 3)
    let fd = open(fifo, O_WRONLY | O_NONBLOCK)
    if fd >= 0 { close(fd) }
    try? FileManager.default.removeItem(at: root)
  }
}
