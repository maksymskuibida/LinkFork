import XCTest

@testable import PickerCore

final class RulesFileStoreTests: XCTestCase {
  var root: URL!
  var support: URL!

  override func setUpWithError() throws {
    root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    support = root.appendingPathComponent("support")
    try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
  }

  override func tearDown() {
    try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root.path)
    try? FileManager.default.removeItem(at: root)
  }

  func store(_ folder: URL? = nil) -> RulesFileStore {
    RulesFileStore(
      environment: AppEnvironment(
        environment: ["LINKFORK_SUPPORT_DIR": (folder ?? support).path],
        home: root))
  }

  var path: URL { support.appendingPathComponent("rules.json") }

  func testAFifoInPlaceOfTheFileIsBrokenAndDoesNotBlock() throws {
    let fifo = path.path
    XCTAssertEqual(mkfifo(fifo, 0o600), 0)
    let sut = store()
    let done = expectation(description: "load returned")
    var result: Rules?
    DispatchQueue.global().async {
      result = sut.load()
      done.fulfill()
    }
    wait(for: [done], timeout: 3)
    let fd = open(fifo, O_WRONLY | O_NONBLOCK)
    if fd >= 0 { close(fd) }
    XCTAssertEqual(result, .broken(line: 1, column: 1))
  }

  func testNoFileIsNone() { XCTAssertEqual(store().load(), .none) }

  func testTwoMegabyteFileIsBrokenAtOneOne() throws {
    try Data(repeating: 0x20, count: 2 * 1024 * 1024).write(to: path)
    XCTAssertEqual(store().load(), .broken(line: 1, column: 1))
  }

  func testFileOfExactlyOneMegabyteIsParsed() throws {
    var d = Data("{\"rules\":[]}".utf8)
    d.append(Data(repeating: 0x20, count: RulesFileStore.sizeLimit - d.count))
    try d.write(to: path)
    XCTAssertEqual(store().load(), .rules([]))
  }

  func testOneByteOverTheLimitIsBroken() throws {
    var d = Data("{\"rules\":[]}".utf8)
    d.append(Data(repeating: 0x20, count: RulesFileStore.sizeLimit + 1 - d.count))
    try d.write(to: path)
    XCTAssertEqual(store().load(), .broken(line: 1, column: 1))
  }

  func testAFolderInPlaceOfTheFileIsBroken() throws {
    try FileManager.default.createDirectory(at: path, withIntermediateDirectories: true)
    XCTAssertEqual(store().load(), .broken(line: 1, column: 1))
  }

  func testValidFileGivesItsRules() throws {
    try Data(#"{"rules":[{"host":"a.test","profile":"Default"}]}"#.utf8).write(to: path)
    guard case .rules(let list) = store().load() else { return XCTFail("not rules") }
    XCTAssertEqual(list.map(\.source), ["a.test"])
    XCTAssertEqual(list.map(\.profile), ["Default"])
  }

  func testAnEditBetweenTwoLoadsIsSeen() throws {
    let s = store()
    try Data(#"{"rules":[{"host":"a.test","profile":"Default"}]}"#.utf8).write(to: path)
    guard case .rules(let first) = s.load() else { return XCTFail("first") }
    XCTAssertEqual(first.map(\.source), ["a.test"])
    try Data(#"{"rules":[{"host":"b.test","profile":"Default"}]}"#.utf8).write(to: path)
    guard case .rules(let second) = s.load() else { return XCTFail("second") }
    XCTAssertEqual(second.map(\.source), ["b.test"])
  }

  func testEnsureExistsWritesTheExample() throws {
    XCTAssertNil(store().ensureExists())
    guard case .rules(let list) = store().load() else { return XCTFail("not rules") }
    XCTAssertEqual(list.count, 1)
    XCTAssertEqual(list[0].source, "**.example.invalid")
    XCTAssertEqual(list[0].profile, "Default")
  }

  func testEnsureExistsCreatesAMissingFolder() {
    let nested = root.appendingPathComponent("a/b/support")
    XCTAssertNil(store(nested).ensureExists())
    XCTAssertTrue(
      FileManager.default.fileExists(atPath: nested.appendingPathComponent("rules.json").path))
  }

  func testEnsureExistsLeavesAnExistingFileAlone() throws {
    let bytes = Data("not json at all".utf8)
    try bytes.write(to: path)
    XCTAssertNil(store().ensureExists())
    XCTAssertEqual(try Data(contentsOf: path), bytes)
  }

  func testEnsureExistsReturnsAnErrorWithoutWritePermission() throws {
    try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: support.path)
    defer {
      try? FileManager.default.setAttributes(
        [.posixPermissions: 0o755], ofItemAtPath: support.path)
    }
    try XCTSkipIf(access(support.path, W_OK) == 0, "folder stays writable (running as root)")
    XCTAssertNotNil(store().ensureExists())
    XCTAssertFalse(FileManager.default.fileExists(atPath: path.path))
  }
}
