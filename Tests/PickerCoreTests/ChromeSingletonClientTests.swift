import Darwin
import Foundation
import XCTest

@testable import PickerCore

// MARK: - Fake server

/// A small fake single-instance server: it accepts one connection on a Unix socket, optionally waits,
/// reads to end of file, records the bytes, optionally waits again and replies as the test says.
private final class FakeServer: @unchecked Sendable {
    enum Reply {
        /// Write these bytes, then close.
        case bytes(Data)
        /// Close with no reply.
        case close
        /// Keep the connection open and never reply, until the server stops.
        case hold
    }

    private let listenFD: Int32
    private let reply: Reply
    private let delayBeforeRead: TimeInterval
    private let delayBeforeReply: TimeInterval
    private let lock = NSLock()
    private var stopFlag = false
    private var received = Data()
    private let receivedSignal = DispatchSemaphore(value: 0)
    private let finished = DispatchSemaphore(value: 0)
    private var listening = true

    /// Binds and listens on `path`; the caller keeps the folder and removes it.
    init?(
        path: String, reply: Reply, delayBeforeRead: TimeInterval = 0, delayBeforeReply: TimeInterval = 0
    ) {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        withUnsafeMutableBytes(of: &address.sun_path) { raw in
            let bytes = Array(path.utf8)
            for (index, byte) in bytes.enumerated() { raw[index] = byte }
            raw[bytes.count] = 0
        }
        let bound = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard bound == 0, listen(fd, 4) == 0 else {
            close(fd)
            return nil
        }
        self.listenFD = fd
        self.reply = reply
        self.delayBeforeRead = delayBeforeRead
        self.delayBeforeReply = delayBeforeReply
        let thread = Thread { [self] in run() }
        thread.start()
    }

    /// The bytes the server read, once the connection ended; nil when no connection was served in time.
    func waitForReceived(timeout: TimeInterval) -> Data? {
        guard receivedSignal.wait(timeout: .now() + timeout) == .success else { return nil }
        lock.lock()
        defer { lock.unlock() }
        return received
    }

    /// Stops the thread and closes the listening socket. The socket file is left where it is.
    func stop() {
        lock.lock()
        stopFlag = true
        let wasListening = listening
        listening = false
        lock.unlock()
        guard wasListening else { return }
        _ = finished.wait(timeout: .now() + 5)
        close(listenFD)
    }

    private var stopped: Bool {
        lock.lock()
        defer { lock.unlock() }
        return stopFlag
    }

    private func run() {
        defer { finished.signal() }
        var connection: Int32 = -1
        while !stopped {
            var item = pollfd(fd: listenFD, events: Int16(POLLIN), revents: 0)
            if poll(&item, 1, 20) > 0 {
                connection = accept(listenFD, nil, nil)
                break
            }
        }
        guard connection >= 0 else { return }
        defer { close(connection) }
        // The peer may already be gone when the reply is written (SO_NOSIGPIPE cannot be set on a
        // socket whose peer has closed), so a broken pipe must not end the test process.
        signal(SIGPIPE, SIG_IGN)

        Thread.sleep(forTimeInterval: delayBeforeRead)
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while true {
            let count = read(connection, &buffer, buffer.count)
            if count > 0 {
                data.append(contentsOf: buffer[0..<count])
            } else if count < 0 && errno == EINTR {
                continue
            } else {
                break
            }
        }
        lock.lock()
        received = data
        lock.unlock()
        receivedSignal.signal()

        Thread.sleep(forTimeInterval: delayBeforeReply)
        switch reply {
        case .bytes(let bytes):
            _ = bytes.withUnsafeBytes { write(connection, $0.baseAddress, $0.count) }
        case .close:
            break
        case .hold:
            let until = Date().addingTimeInterval(5)
            while !stopped && Date() < until { Thread.sleep(forTimeInterval: 0.02) }
        }
    }
}

// MARK: - Fixture

/// A fake socket folder (mode 0700, short name) and a fake Chrome data folder with the links.
private final class Fixture {
    let root: URL
    let socketFolder: URL
    let dataFolder: URL
    var socketPath: String { socketFolder.appendingPathComponent("SingletonSocket").path }
    var dataSocketLink: String { dataFolder.appendingPathComponent("SingletonSocket").path }
    var dataCookieLink: String { dataFolder.appendingPathComponent("SingletonCookie").path }
    var folderCookieLink: String { socketFolder.appendingPathComponent("SingletonCookie").path }
    var server: FakeServer?

    init(reply: FakeServer.Reply = .bytes(Data("ACK".utf8)), listening: Bool = true,
        delayBeforeRead: TimeInterval = 0, delayBeforeReply: TimeInterval = 0) throws {
        let name = "lf" + String(UUID().uuidString.prefix(6))
        root = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        socketFolder = root.appendingPathComponent("s")
        dataFolder = root.appendingPathComponent("d")
        let fm = FileManager.default
        try fm.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try fm.createDirectory(at: socketFolder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try fm.createDirectory(at: dataFolder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        // The socket path must stay under 103 bytes.
        XCTAssertLessThanOrEqual(socketPath.utf8.count, 103)
        if listening {
            server = FakeServer(
                path: socketPath, reply: reply, delayBeforeRead: delayBeforeRead, delayBeforeReply: delayBeforeReply)
            XCTAssertNotNil(server, "the fake server must bind")
        }
        try fm.createSymbolicLink(atPath: dataSocketLink, withDestinationPath: socketPath)
        try fm.createSymbolicLink(atPath: dataCookieLink, withDestinationPath: "4242")
        try fm.createSymbolicLink(atPath: folderCookieLink, withDestinationPath: "4242")
    }

    /// Puts a different link at `path`.
    func relink(_ path: String, to destination: String) throws {
        try? FileManager.default.removeItem(atPath: path)
        try FileManager.default.createSymbolicLink(atPath: path, withDestinationPath: destination)
    }

    func tearDown() {
        server?.stop()
        // Open the folder again in case a test left it at an odd mode.
        chmod(socketFolder.path, 0o700)
        try? FileManager.default.removeItem(at: root)
    }
}

// MARK: - Tests

final class ChromeSingletonClientTests: XCTestCase {
    private var fixtures: [Fixture] = []

    override func tearDown() {
        fixtures.forEach { $0.tearDown() }
        fixtures = []
        super.tearDown()
    }

    private func makeFixture(
        reply: FakeServer.Reply = .bytes(Data("ACK".utf8)), listening: Bool = true,
        delayBeforeRead: TimeInterval = 0, delayBeforeReply: TimeInterval = 0
    ) throws -> Fixture {
        let fixture = try Fixture(
            reply: reply, listening: listening, delayBeforeRead: delayBeforeRead, delayBeforeReply: delayBeforeReply)
        fixtures.append(fixture)
        return fixture
    }

    private let client = ChromeSingletonClient()

    /// The good channel of (a), asserted as a precondition of every refusal case (rule P-9).
    private func assertGoodChannel(_ fixture: Fixture, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(
            client.channel(chromeData: fixture.dataFolder)?.path, fixture.socketPath,
            "the good channel must be trusted before one thing changes", file: file, line: line)
    }

    private func elapsed(_ body: () -> Void) -> Double {
        let start = ContinuousClock.now
        body()
        let span = ContinuousClock.now - start
        return Double(span.components.seconds) + Double(span.components.attoseconds) / 1e18
    }

    // (a)
    func testGoodChannelCarriesMessageAndReply() throws {
        let fixture = try makeFixture()
        let socket = try XCTUnwrap(client.channel(chromeData: fixture.dataFolder))
        XCTAssertEqual(socket.path, fixture.socketPath)
        let message = Data("--profile-directory=Profile 1 https://example.com/a?b=c".utf8)
        let reply = client.send(message, to: socket, timeout: ChromeSingletonClient.defaultTimeout)
        XCTAssertEqual(reply, Data("ACK".utf8))
        XCTAssertEqual(fixture.server?.waitForReceived(timeout: 2), message)
    }

    // (b)
    func testShutdownReplyIsReturnedAsIs() throws {
        let fixture = try makeFixture(reply: .bytes(Data("SHUTDOWN".utf8)))
        let reply = client.send(Data("x".utf8), to: URL(fileURLWithPath: fixture.socketPath), timeout: .seconds(2))
        XCTAssertEqual(reply, Data("SHUTDOWN".utf8))
    }

    // (c)
    func testServerClosingWithNoReplyGivesEmptyOrNil() throws {
        let fixture = try makeFixture(reply: .close)
        let reply = client.send(Data("x".utf8), to: URL(fileURLWithPath: fixture.socketPath), timeout: .seconds(2))
        XCTAssertTrue(reply == nil || reply?.isEmpty == true)
        XCTAssertEqual(fixture.server?.waitForReceived(timeout: 2), Data("x".utf8))
    }

    func testReplyIsCutAtSixtyFourBytes() throws {
        let fixture = try makeFixture(reply: .bytes(Data(repeating: 0x41, count: 200)))
        let reply = client.send(Data("x".utf8), to: URL(fileURLWithPath: fixture.socketPath), timeout: .seconds(2))
        XCTAssertEqual(reply, Data(repeating: 0x41, count: 64))
    }

    // (d)
    func testSilentServerEndsAtTheTimeout() throws {
        let fixture = try makeFixture(reply: .hold)
        var reply: Data? = Data("sentinel".utf8)
        let seconds = elapsed {
            reply = client.send(Data("x".utf8), to: URL(fileURLWithPath: fixture.socketPath), timeout: .milliseconds(300))
        }
        XCTAssertNil(reply)
        XCTAssertLessThan(seconds, 1.5)
        XCTAssertGreaterThanOrEqual(seconds, 0.25)
    }

    func testDefaultTimeoutIsTwoSeconds() {
        XCTAssertEqual(ChromeSingletonClient.defaultTimeout, .seconds(2))
    }

    // (d2)
    func testOneDeadlineCoversTheWholeExchange() throws {
        let message = Data(repeating: 0x61, count: 30_000)
        let slow = try makeFixture(delayBeforeRead: 0.2, delayBeforeReply: 0.2)
        var refused: Data? = Data("sentinel".utf8)
        let seconds = elapsed {
            refused = client.send(message, to: URL(fileURLWithPath: slow.socketPath), timeout: .milliseconds(300))
        }
        XCTAssertNil(refused)
        XCTAssertLessThan(seconds, 1.5)

        let slowAgain = try makeFixture(delayBeforeRead: 0.2, delayBeforeReply: 0.2)
        let accepted = client.send(message, to: URL(fileURLWithPath: slowAgain.socketPath), timeout: .seconds(1))
        XCTAssertEqual(accepted, Data("ACK".utf8))
        XCTAssertEqual(slowAgain.server?.waitForReceived(timeout: 2), message)
    }

    // (e)
    func testServerThatStoppedListeningGivesNilAtOnce() throws {
        let fixture = try makeFixture()
        fixture.server?.stop()
        fixture.server = nil
        XCTAssertTrue(FileManager.default.fileExists(atPath: fixture.socketPath), "the socket file is left")
        var reply: Data? = Data("sentinel".utf8)
        let seconds = elapsed {
            reply = client.send(Data("x".utf8), to: URL(fileURLWithPath: fixture.socketPath), timeout: .seconds(2))
        }
        XCTAssertNil(reply)
        XCTAssertLessThan(seconds, 0.5)
    }

    // (f)
    func testNoSingletonSocketGivesNil() throws {
        let fixture = try makeFixture()
        assertGoodChannel(fixture)
        try FileManager.default.removeItem(atPath: fixture.dataSocketLink)
        XCTAssertNil(client.channel(chromeData: fixture.dataFolder))
    }

    func testSingletonSocketAPlainFileGivesNil() throws {
        let fixture = try makeFixture()
        assertGoodChannel(fixture)
        try FileManager.default.removeItem(atPath: fixture.dataSocketLink)
        FileManager.default.createFile(atPath: fixture.dataSocketLink, contents: Data("x".utf8))
        XCTAssertNil(client.channel(chromeData: fixture.dataFolder))
    }

    func testRelativeLinkTextGivesNil() throws {
        let fixture = try makeFixture()
        assertGoodChannel(fixture)
        // The data folder and the socket folder are siblings, so this relative text reaches the socket.
        try fixture.relink(fixture.dataSocketLink, to: "../s/SingletonSocket")
        XCTAssertTrue(
            FileManager.default.fileExists(atPath: fixture.dataSocketLink), "the relative link must reach the socket")
        XCTAssertNil(client.channel(chromeData: fixture.dataFolder))
    }

    func testLinkToMissingTargetGivesNil() throws {
        let fixture = try makeFixture()
        assertGoodChannel(fixture)
        try fixture.relink(fixture.dataSocketLink, to: fixture.socketFolder.appendingPathComponent("gone").path)
        XCTAssertNil(client.channel(chromeData: fixture.dataFolder))
    }

    func testTargetThatIsAPlainFileGivesNil() throws {
        let fixture = try makeFixture()
        assertGoodChannel(fixture)
        let plain = fixture.socketFolder.appendingPathComponent("plain").path
        FileManager.default.createFile(atPath: plain, contents: Data("x".utf8))
        try fixture.relink(fixture.dataSocketLink, to: plain)
        XCTAssertNil(client.channel(chromeData: fixture.dataFolder))
    }

    func testTargetThatIsALinkToTheGoodSocketGivesNil() throws {
        let fixture = try makeFixture()
        assertGoodChannel(fixture)
        let alias = fixture.socketFolder.appendingPathComponent("alias").path
        try FileManager.default.createSymbolicLink(atPath: alias, withDestinationPath: fixture.socketPath)
        try fixture.relink(fixture.dataSocketLink, to: alias)
        var info = stat()
        XCTAssertEqual(stat(alias, &info), 0)
        XCTAssertEqual(info.st_mode & S_IFMT, S_IFSOCK, "the alias reaches the socket when followed")
        XCTAssertNil(client.channel(chromeData: fixture.dataFolder))
    }

    func testFolderGroupWritableGivesNil() throws {
        let fixture = try makeFixture()
        assertGoodChannel(fixture)
        XCTAssertEqual(chmod(fixture.socketFolder.path, 0o730), 0)
        XCTAssertNil(client.channel(chromeData: fixture.dataFolder))
    }

    func testFolderOthersWritableGivesNil() throws {
        let fixture = try makeFixture()
        assertGoodChannel(fixture)
        XCTAssertEqual(chmod(fixture.socketFolder.path, 0o703), 0)
        XCTAssertNil(client.channel(chromeData: fixture.dataFolder))
    }

    func testDifferentCookiesGiveNil() throws {
        let fixture = try makeFixture()
        assertGoodChannel(fixture)
        try fixture.relink(fixture.folderCookieLink, to: "9999")
        XCTAssertNil(client.channel(chromeData: fixture.dataFolder))
    }

    func testEmptyCookieTextCannotMatch() throws {
        // A link cannot have an empty text on this system, so the non-empty rule is held by
        // the link reads themselves: a cookie that is a plain file is refused.
        let fixture = try makeFixture()
        assertGoodChannel(fixture)
        try FileManager.default.removeItem(atPath: fixture.dataCookieLink)
        FileManager.default.createFile(atPath: fixture.dataCookieLink, contents: Data())
        XCTAssertNil(client.channel(chromeData: fixture.dataFolder))
    }

    func testMissingDataCookieGivesNil() throws {
        let fixture = try makeFixture()
        assertGoodChannel(fixture)
        try FileManager.default.removeItem(atPath: fixture.dataCookieLink)
        XCTAssertNil(client.channel(chromeData: fixture.dataFolder))
    }

    func testMissingFolderCookieGivesNil() throws {
        let fixture = try makeFixture()
        assertGoodChannel(fixture)
        try FileManager.default.removeItem(atPath: fixture.folderCookieLink)
        XCTAssertNil(client.channel(chromeData: fixture.dataFolder))
    }

    func testTargetOfOneHundredFourBytesGivesNil() throws {
        let fixture = try makeFixture()
        assertGoodChannel(fixture)
        let long = "/" + String(repeating: "a", count: 103)
        XCTAssertEqual(long.utf8.count, 104)
        try fixture.relink(fixture.dataSocketLink, to: long)
        XCTAssertNil(client.channel(chromeData: fixture.dataFolder))
    }

    // (g)
    func testOwnerIDIsComparedAndDefaultsToTheCurrentUser() throws {
        let fixture = try makeFixture()
        assertGoodChannel(fixture)
        // The socket and its folder are each compared with ownerID in `channel`; that cannot be
        // told apart without a second account, so this proves that the id is compared at all:
        // a channel the current user owns is refused when another owner is expected.
        XCTAssertNil(ChromeSingletonClient(ownerID: getuid() + 1).channel(chromeData: fixture.dataFolder))
        XCTAssertEqual(ChromeSingletonClient().channel(chromeData: fixture.dataFolder)?.path, fixture.socketPath)
    }

    // (g2)
    func testPeerOfAnotherOwnerReceivesNothing() throws {
        let refused = try makeFixture()
        let other = ChromeSingletonClient(ownerID: getuid() + 1)
        // Called directly with the socket's path, so that `channel`'s own checks are not reached.
        let reply = other.send(Data("secret link".utf8), to: URL(fileURLWithPath: refused.socketPath), timeout: .seconds(2))
        XCTAssertNil(reply)
        XCTAssertEqual(refused.server?.waitForReceived(timeout: 2), Data(), "the server must see a connection with no bytes")

        let accepted = try makeFixture()
        let message = Data("secret link".utf8)
        let answer = ChromeSingletonClient().send(message, to: URL(fileURLWithPath: accepted.socketPath), timeout: .seconds(2))
        XCTAssertEqual(answer, Data("ACK".utf8))
        XCTAssertEqual(accepted.server?.waitForReceived(timeout: 2), message)
    }
}
