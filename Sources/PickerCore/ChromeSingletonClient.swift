import Darwin
import Foundation

/// The two calls the launcher needs from Chrome's single-instance channel (C-23).
/// The launcher takes this protocol, so its tests pass a fake.
public protocol ChromeSingletonPort: Sendable {
    /// The socket to use for the Chrome data folder, or nil when it cannot be trusted.
    func channel(chromeData: URL) -> URL?
    /// Sends one message and returns the reply's bytes (at most 64), or nil.
    /// Blocking: never call it on the main queue.
    func send(_ message: Data, to socket: URL, timeout: Duration) -> Data?
}

/// The system implementation of `ChromeSingletonPort` (C-23, TH-14).
public struct ChromeSingletonClient: ChromeSingletonPort {
    /// The hand-off's own bound, from the launcher's call (C-24).
    public static let defaultTimeout: Duration = .seconds(2)

    /// The longest socket path a Unix socket address takes on macOS (104), less its ending NUL.
    private static let maxSocketPathBytes = 103
    /// The longest reply the client reads.
    private static let maxReplyBytes = 64

    private let ownerID: uid_t

    /// `ownerID` is the user the channel must belong to. The app builds the client
    /// with the default only; a test passes another id.
    public init(ownerID: uid_t = getuid()) {
        self.ownerID = ownerID
    }

    // MARK: channel

    public func channel(chromeData: URL) -> URL? {
        let linkPath = chromeData.appendingPathComponent("SingletonSocket").path
        // The link and the socket are each judged by lstat's file type, so a link is never followed.
        guard let linkInfo = Self.lstatInfo(linkPath), Self.fileType(linkInfo) == S_IFLNK,
            let target = Self.linkText(linkPath),
            target.hasPrefix("/"),
            target.utf8.count <= Self.maxSocketPathBytes,
            let socketInfo = Self.lstatInfo(target),
            Self.fileType(socketInfo) == S_IFSOCK
        else { return nil }
        // The socket and its folder are each compared with the expected owner. A test cannot
        // tell the two comparisons apart without a second account: it can only prove that the
        // owner id is compared at all (ownerID of another user refuses the whole channel).
        guard socketInfo.st_uid == ownerID else { return nil }

        let folder = (target as NSString).deletingLastPathComponent
        guard !folder.isEmpty,
            let folderInfo = Self.lstatInfo(folder), Self.fileType(folderInfo) == S_IFDIR,
            folderInfo.st_uid == ownerID,
            folderInfo.st_mode & (S_IWGRP | S_IWOTH) == 0
        else { return nil }

        // Only the three links, read by name: no folder is listed (macOS privacy protection
        // can refuse a listing of Chrome's data folder while each link reads by its name).
        let dataCookie = chromeData.appendingPathComponent("SingletonCookie").path
        let socketCookie = folder + "/SingletonCookie"
        guard let dataInfo = Self.lstatInfo(dataCookie), Self.fileType(dataInfo) == S_IFLNK,
            let socketCookieInfo = Self.lstatInfo(socketCookie), Self.fileType(socketCookieInfo) == S_IFLNK,
            let dataText = Self.linkText(dataCookie), !dataText.isEmpty,
            let socketText = Self.linkText(socketCookie),
            dataText == socketText
        else { return nil }

        return URL(fileURLWithPath: target)
    }

    // MARK: send

    public func send(_ message: Data, to socket: URL, timeout: Duration) -> Data? {
        // One deadline, taken once; every step below waits only for the time left.
        let deadline = ContinuousClock.now + timeout

        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        defer { Darwin.close(fd) }

        var one: Int32 = 1
        guard setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size)) == 0
        else { return nil }
        let flags = fcntl(fd, F_GETFL)
        guard flags >= 0, fcntl(fd, F_SETFL, flags | O_NONBLOCK) == 0 else { return nil }

        guard Self.connect(fd, path: socket.path, deadline: deadline) else { return nil }

        // The peer check comes after the connect and before the first write: the process that
        // listens must run as the expected owner (TH-14).
        var peerUID: uid_t = 0
        var peerGID: gid_t = 0
        guard getpeereid(fd, &peerUID, &peerGID) == 0, peerUID == ownerID else { return nil }

        guard Self.writeAll(fd, message, deadline: deadline) else { return nil }
        guard Darwin.shutdown(fd, SHUT_WR) == 0 else { return nil }
        return Self.readReply(fd, deadline: deadline)
    }

    // MARK: file system helpers

    private static func lstatInfo(_ path: String) -> stat? {
        var info = stat()
        return lstat(path, &info) == 0 ? info : nil
    }

    private static func fileType(_ info: stat) -> mode_t {
        info.st_mode & S_IFMT
    }

    private static func linkText(_ path: String) -> String? {
        var buffer = [UInt8](repeating: 0, count: Int(PATH_MAX))
        let count = buffer.withUnsafeMutableBytes { raw in
            readlink(path, raw.baseAddress!.assumingMemoryBound(to: CChar.self), raw.count)
        }
        guard count > 0, count < buffer.count else { return nil }
        return String(bytes: buffer[0..<count], encoding: .utf8)
    }

    // MARK: socket helpers

    /// Milliseconds left until the deadline, rounded up; nil when none is left.
    private static func millisecondsLeft(until deadline: ContinuousClock.Instant) -> Int32? {
        let left = deadline - ContinuousClock.now
        guard left > .zero else { return nil }
        let parts = left.components
        let ms = parts.seconds * 1000 + (parts.attoseconds + 999_999_999_999_999) / 1_000_000_000_000_000
        return Int32(clamping: max(1, ms))
    }

    /// Waits for `events` on `fd` for at most the time left. True when the descriptor is ready
    /// (or reports a hang-up or error, which the next call then names); false at the deadline.
    private static func wait(_ fd: Int32, events: Int32, deadline: ContinuousClock.Instant) -> Bool {
        while true {
            guard let ms = millisecondsLeft(until: deadline) else { return false }
            var item = pollfd(fd: fd, events: Int16(events), revents: 0)
            let result = poll(&item, 1, ms)
            if result > 0 { return true }
            if result == 0 { return false }
            if errno != EINTR { return false }
        }
    }

    private static func connect(_ fd: Int32, path: String, deadline: ContinuousClock.Instant) -> Bool {
        guard path.utf8.count <= maxSocketPathBytes else { return false }
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        withUnsafeMutableBytes(of: &address.sun_path) { raw in
            let bytes = Array(path.utf8)
            for (index, byte) in bytes.enumerated() { raw[index] = byte }
            raw[bytes.count] = 0
        }
        let result = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        if result == 0 { return true }
        guard errno == EINPROGRESS else { return false }
        guard wait(fd, events: Int32(POLLOUT), deadline: deadline) else { return false }
        var failure: Int32 = 0
        var length = socklen_t(MemoryLayout<Int32>.size)
        guard getsockopt(fd, SOL_SOCKET, SO_ERROR, &failure, &length) == 0 else { return false }
        return failure == 0
    }

    private static func writeAll(_ fd: Int32, _ message: Data, deadline: ContinuousClock.Instant) -> Bool {
        let bytes = [UInt8](message)
        var offset = 0
        while offset < bytes.count {
            let written = bytes.withUnsafeBytes { raw in
                Darwin.write(fd, raw.baseAddress! + offset, raw.count - offset)
            }
            if written > 0 {
                offset += written
            } else if written < 0 && errno == EINTR {
                continue
            } else if written < 0 && (errno == EAGAIN || errno == EWOULDBLOCK) {
                guard wait(fd, events: Int32(POLLOUT), deadline: deadline) else { return false }
            } else {
                return false
            }
        }
        return true
    }

    private static func readReply(_ fd: Int32, deadline: ContinuousClock.Instant) -> Data? {
        var reply = Data()
        var buffer = [UInt8](repeating: 0, count: maxReplyBytes)
        while reply.count < maxReplyBytes {
            // The deadline returns what was read before it.
            guard wait(fd, events: Int32(POLLIN), deadline: deadline) else { break }
            let wanted = maxReplyBytes - reply.count
            let count = buffer.withUnsafeMutableBytes { Darwin.read(fd, $0.baseAddress!, wanted) }
            if count > 0 {
                reply.append(contentsOf: buffer[0..<count])
            } else if count == 0 {
                break
            } else if errno == EINTR || errno == EAGAIN || errno == EWOULDBLOCK {
                continue
            } else {
                return nil
            }
        }
        return reply.isEmpty ? nil : reply
    }
}
