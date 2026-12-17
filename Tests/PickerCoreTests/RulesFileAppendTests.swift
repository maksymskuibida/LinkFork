import XCTest

@testable import PickerCore

final class RulesFileAppendTests: XCTestCase {
  var root: URL!
  var support: URL!
  let link = Link(urlString: "https://code.example/team/repo")!

  override func setUpWithError() throws {
    root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    support = root.appendingPathComponent("support")
    try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
  }

  override func tearDown() {
    try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: support.path)
    try? FileManager.default.removeItem(at: root)
  }

  var store: RulesFileStore {
    RulesFileStore(
      environment: AppEnvironment(
        environment: ["LINKFORK_SUPPORT_DIR": support.path], home: root))
  }

  var path: URL { support.appendingPathComponent("rules.json") }

  func names(_ folder: URL) -> [String] {
    ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted()
  }

  func testMissingFileIsCreatedWithOnlyTheNewRule() throws {
    try FileManager.default.removeItem(at: support)
    let outcome = store.append(match: "code.example", profile: "Profile 1", link: link)
    guard case .saved(.rules(let list)) = outcome else { return XCTFail("\(outcome)") }
    XCTAssertEqual(list.map(\.source), ["code.example"])
    XCTAssertEqual(names(support), ["rules.json"])
  }

  func testExistingFileKeepsEveryEarlierByte() throws {
    let old =
      "{ \"rules\" : [\n\t{\"host\":\"a.test\",  \"profile\":\"Default\"},\n   {\"match\":\"b.test\",\"profile\":\"Profile 2\"}\n ]  }\n"
    try Data(old.utf8).write(to: path)
    let outcome = store.append(match: "code.example/team/*", profile: "Profile 1", link: link)
    guard case .saved(.rules(let list)) = outcome else { return XCTFail("\(outcome)") }
    XCTAssertEqual(list.count, 3)
    XCTAssertEqual(list.last?.source, "code.example/team/*")
    let new = try Data(contentsOf: path)
    let oldBytes = Array(old.utf8)
    let newBytes = Array(new)
    // The edit is a text insert: everything before the closing bracket of the list is kept.
    let prefix = Array(old.utf8.prefix(while: { $0 != UInt8(ascii: "]") }))
    let trimmed = prefix.reversed().drop(while: { $0 == 10 || $0 == 32 || $0 == 9 }).reversed()
    XCTAssertEqual(Array(newBytes.prefix(trimmed.count)), Array(trimmed))
    XCTAssertGreaterThan(newBytes.count, oldBytes.count)
    XCTAssertEqual(names(support), ["rules.json"])
  }

  func testSymlinkedFileKeepsItsSymlink() throws {
    let real = root.appendingPathComponent("real")
    try FileManager.default.createDirectory(at: real, withIntermediateDirectories: true)
    let target = real.appendingPathComponent("rules.json")
    try Data(#"{"rules":[]}"#.utf8).write(to: target)
    try FileManager.default.createSymbolicLink(at: path, withDestinationURL: target)
    let outcome = store.append(match: "code.example", profile: "Default", link: link)
    guard case .saved = outcome else { return XCTFail("\(outcome)") }
    XCTAssertNotNil(try? FileManager.default.destinationOfSymbolicLink(atPath: path.path))
    XCTAssertTrue(try String(contentsOf: target, encoding: .utf8).contains("code.example"))
    XCTAssertEqual(names(real), ["rules.json"])
    XCTAssertEqual(names(support), ["rules.json"])
  }

  func testBrokenFileGivesFileBrokenAndStaysTheSame() throws {
    let bytes = Data("{\"rules\": [".utf8)
    try bytes.write(to: path)
    let outcome = store.append(match: "code.example", profile: "Default", link: link)
    guard case .fileBroken = outcome else { return XCTFail("\(outcome)") }
    XCTAssertEqual(try Data(contentsOf: path), bytes)
    XCTAssertEqual(names(support), ["rules.json"])
  }

  func testFileThatWouldPassOneMegabyteGivesTooLarge() throws {
    let pad = String(repeating: " ", count: RulesFileStore.sizeLimit - 40)
    let text = "{\"rules\":[]" + pad + "}"
    let bytes = Data(text.utf8)
    XCTAssertLessThanOrEqual(bytes.count, RulesFileStore.sizeLimit)
    try bytes.write(to: path)
    XCTAssertEqual(
      store.append(match: "code.example", profile: "Default", link: link), .tooLarge)
    XCTAssertEqual(try Data(contentsOf: path), bytes)
    XCTAssertEqual(names(support), ["rules.json"])
  }

  func testReadOnlyFolderGivesWriteFailed() throws {
    let bytes = Data(#"{"rules":[]}"#.utf8)
    try bytes.write(to: path)
    try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: support.path)
    try XCTSkipIf(access(support.path, W_OK) == 0, "folder stays writable (running as root)")
    XCTAssertEqual(
      store.append(match: "code.example", profile: "Default", link: link), .writeFailed)
    XCTAssertEqual(try Data(contentsOf: path), bytes)
    XCTAssertEqual(names(support), ["rules.json"])
  }

  func testModeIsKept() throws {
    try Data(#"{"rules":[]}"#.utf8).write(to: path)
    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path.path)
    guard case .saved = store.append(match: "code.example", profile: "Default", link: link)
    else { return XCTFail("not saved") }
    let mode = try FileManager.default.attributesOfItem(atPath: path.path)[.posixPermissions]
    XCTAssertEqual((mode as? NSNumber)?.intValue, 0o600)
    XCTAssertEqual(names(support), ["rules.json"])
  }

  func testRuleThatDoesNotMatchTheLinkIsNotConfirmed() throws {
    try Data(#"{"rules":[]}"#.utf8).write(to: path)
    let outcome = store.append(match: "other.example", profile: "Default", link: link)
    XCTAssertEqual(outcome, .notConfirmed)
    XCTAssertEqual(names(support), ["rules.json"])
  }
}
