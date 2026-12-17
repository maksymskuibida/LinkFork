import XCTest
@testable import PickerCore

final class LaunchCommandTests: XCTestCase {
    private let url = "https://example.com/a?b=1;$(x)'\"q"

    func testProfile() throws {
        let link = try XCTUnwrap(Link(urlString: url))
        XCTAssertEqual(LaunchCommand.profile(directory: "Profile 1", link: link).arguments,
                       ["-g", "-na", "Google Chrome", "--args", "--profile-directory=Profile 1", url])
    }

    func testIncognito() throws {
        let link = try XCTUnwrap(Link(urlString: url))
        XCTAssertEqual(LaunchCommand.incognito(link: link).arguments,
                       ["-g", "-na", "Google Chrome", "--args", "--incognito", url])
    }

    func testOpen() throws {
        let link = try XCTUnwrap(Link(urlString: url))
        XCTAssertEqual(LaunchCommand.open(link: link).arguments,
                       ["-g", "-na", "Google Chrome", "--args", url])
    }

    func testShellCharactersLastElementByteForByte() throws {
        let link = try XCTUnwrap(Link(urlString: url))
        XCTAssertEqual(LaunchCommand.open(link: link).arguments.last, url)
    }

    func testDashGIsFirstAndUrlLastInEveryArray() throws {
        let link = try XCTUnwrap(Link(urlString: url))
        let all = [
            LaunchCommand.profile(directory: "Profile 1", link: link),
            LaunchCommand.incognito(link: link),
            LaunchCommand.open(link: link),
        ]
        for command in all {
            XCTAssertEqual(command.arguments.first, "-g")
            XCTAssertEqual(command.arguments.last, url)
        }
    }

    func testChromeArgumentsAreTheExpectedLists() throws {
        let link = try XCTUnwrap(Link(urlString: url))
        XCTAssertEqual(LaunchCommand.profile(directory: "Profile 1", link: link).chromeArguments,
                       ["--profile-directory=Profile 1", url])
        XCTAssertEqual(LaunchCommand.incognito(link: link).chromeArguments, ["--incognito", url])
        XCTAssertEqual(LaunchCommand.open(link: link).chromeArguments, [url])
    }

    func testArgumentsArePrefixThenChromeArguments() throws {
        let link = try XCTUnwrap(Link(urlString: url))
        let all = [
            LaunchCommand.profile(directory: "Profile 1", link: link),
            LaunchCommand.incognito(link: link),
            LaunchCommand.open(link: link),
        ]
        for command in all {
            XCTAssertEqual(command.arguments, ["-g", "-na", "Google Chrome", "--args"] + command.chromeArguments)
            XCTAssertEqual(command.chromeArguments.last, url)
        }
    }
}
