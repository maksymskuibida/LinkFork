import XCTest

@testable import PickerCore

final class ProcessStartTests: XCTestCase {
  nonisolated(unsafe) private static var classStart = Date.distantFuture

  override class func setUp() {
    super.setUp()
    classStart = Date()
  }

  /// The kernel's process start is the start of this process: after the machine booted,
  /// before this test class began, and so in the past however long the suite has been running.
  func testKernelStartIsThisProcessStart() throws {
    let start = try XCTUnwrap(ProcessStart.kernelStartTime())
    let now = Date()
    let boot = now.addingTimeInterval(-ProcessInfo.processInfo.systemUptime)
    XCTAssertGreaterThan(now.timeIntervalSince(start), 0)
    XCTAssertGreaterThanOrEqual(start.timeIntervalSince(boot), -2)
    XCTAssertLessThanOrEqual(start, Self.classStart)
  }
}
