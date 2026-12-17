import XCTest
@testable import PickerCore

final class SingletonMessageTests: XCTestCase {
    private let url = "https://example.com/a?b=1;$(x)'\"q"
    private let program = "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"

    /// `START`, NUL, `/`, NUL, then the program, written out byte by byte.
    private var prefixBytes: [UInt8] {
        var bytes: [UInt8] = [0x53, 0x54, 0x41, 0x52, 0x54, 0x00, 0x2F, 0x00]
        bytes += Array("/Applications/Google Chrome.app/Contents/MacOS/Google Chrome".utf8)
        return bytes
    }

    /// The URL `https://example.com/a?b=1;$(x)'"q` as bytes.
    private let urlBytes: [UInt8] = [
        0x68, 0x74, 0x74, 0x70, 0x73, 0x3A, 0x2F, 0x2F, 0x65, 0x78, 0x61, 0x6D, 0x70, 0x6C, 0x65, 0x2E,
        0x63, 0x6F, 0x6D, 0x2F, 0x61, 0x3F, 0x62, 0x3D, 0x31, 0x3B, 0x24, 0x28, 0x78, 0x29, 0x27, 0x22, 0x71,
    ]

    func testProfileCommandBytes() throws {
        let link = try XCTUnwrap(Link(urlString: url))
        let command = LaunchCommand.profile(directory: "Profile 1", link: link)
        let expected: [UInt8] = prefixBytes
            + [0x00] + Array("--profile-directory=Profile 1".utf8)
            + [0x00] + urlBytes
        let data = SingletonMessage.encode(program: program, currentDirectory: "/", arguments: command.chromeArguments)
        XCTAssertEqual(data.map { [UInt8]($0) }, expected)
    }

    func testIncognitoCommandBytes() throws {
        let link = try XCTUnwrap(Link(urlString: url))
        let command = LaunchCommand.incognito(link: link)
        let expected: [UInt8] = prefixBytes
            + [0x00, 0x2D, 0x2D, 0x69, 0x6E, 0x63, 0x6F, 0x67, 0x6E, 0x69, 0x74, 0x6F]
            + [0x00] + urlBytes
        let data = SingletonMessage.encode(program: program, currentDirectory: "/", arguments: command.chromeArguments)
        XCTAssertEqual(data.map { [UInt8]($0) }, expected)
    }

    func testOpenCommandBytes() throws {
        let link = try XCTUnwrap(Link(urlString: url))
        let command = LaunchCommand.open(link: link)
        let expected: [UInt8] = prefixBytes + [0x00] + urlBytes
        let data = SingletonMessage.encode(program: program, currentDirectory: "/", arguments: command.chromeArguments)
        XCTAssertEqual(data.map { [UInt8]($0) }, expected)
    }

    func testEmptyArgumentListGivesNil() {
        XCTAssertNil(SingletonMessage.encode(program: program, currentDirectory: "/", arguments: []))
    }

    func testNulInProgramGivesNil() {
        XCTAssertNil(SingletonMessage.encode(program: "/a\u{0}b", currentDirectory: "/", arguments: [url]))
    }

    func testNulInFolderGivesNil() {
        XCTAssertNil(SingletonMessage.encode(program: program, currentDirectory: "/a\u{0}b", arguments: [url]))
    }

    func testNulInUrlGivesNil() {
        XCTAssertNil(SingletonMessage.encode(program: program, currentDirectory: "/", arguments: ["https://example.com/a\u{0}--remote-debugging-port=9222"]))
    }

    func testNulInProfileDirectoryGivesNil() throws {
        let link = try XCTUnwrap(Link(urlString: url))
        let command = LaunchCommand.profile(directory: "Profile 1\u{0}--remote-debugging-port=9222", link: link)
        XCTAssertNil(SingletonMessage.encode(program: program, currentDirectory: "/", arguments: command.chromeArguments))
    }

    func testMaxBytesIsPinnedAt32000() {
        XCTAssertEqual(SingletonMessage.maxBytes, 32_000)
    }

    func testMessageOfExactlyMaxBytesEncodesAndOneMoreIsNil() throws {
        // START + NUL + "/" + NUL + "p" + NUL = 10 bytes before the argument.
        let overhead = 10
        let fits = String(repeating: "a", count: 32_000 - overhead)
        let data = try XCTUnwrap(SingletonMessage.encode(program: "p", currentDirectory: "/", arguments: [fits]))
        XCTAssertEqual(data.count, 32_000)
        XCTAssertNil(SingletonMessage.encode(program: "p", currentDirectory: "/", arguments: [fits + "a"]))
    }

    func testLettersOutsideAsciiAreCarriedByteForByte() throws {
        let text = "https://example.com/\u{E9}\u{4E2D}"
        let expectedTail: [UInt8] = Array("https://example.com/".utf8) + [0xC3, 0xA9, 0xE4, 0xB8, 0xAD]
        let data = try XCTUnwrap(SingletonMessage.encode(program: "p", currentDirectory: "/", arguments: [text]))
        XCTAssertEqual([UInt8](data), [0x53, 0x54, 0x41, 0x52, 0x54, 0x00, 0x2F, 0x00, 0x70, 0x00] + expectedTail)
    }

    func testAcknowledgement() {
        XCTAssertTrue(SingletonMessage.isAcknowledgement(Data("ACK".utf8)))
        XCTAssertTrue(SingletonMessage.isAcknowledgement(Data("ACK\n".utf8)))
        XCTAssertFalse(SingletonMessage.isAcknowledgement(Data()))
        XCTAssertFalse(SingletonMessage.isAcknowledgement(Data("AC".utf8)))
        XCTAssertFalse(SingletonMessage.isAcknowledgement(Data("SHUTDOWN".utf8)))
        XCTAssertFalse(SingletonMessage.isAcknowledgement(Data("NACK".utf8)))
    }
}
