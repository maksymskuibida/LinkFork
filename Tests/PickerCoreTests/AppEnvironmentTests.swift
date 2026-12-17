import XCTest
@testable import PickerCore

final class AppEnvironmentTests: XCTestCase {
    private let home = URL(fileURLWithPath: "/tmp/made-up-home")

    func testDefaults() {
        let e = AppEnvironment(environment: [:], home: home)
        XCTAssertEqual(e.chromeDataFolder.path, "/tmp/made-up-home/Library/Application Support/Google/Chrome")
        XCTAssertEqual(e.localStatePath.path, "/tmp/made-up-home/Library/Application Support/Google/Chrome/Local State")
        XCTAssertEqual(e.supportFolder.path, "/tmp/made-up-home/Library/Application Support/LinkFork")
        XCTAssertEqual(e.rulesPath.path, "/tmp/made-up-home/Library/Application Support/LinkFork/rules.json")
        XCTAssertEqual(e.logFolder.path, "/tmp/made-up-home/Library/Logs/LinkFork")
        XCTAssertFalse(e.chromeForcedAbsent)
        XCTAssertNil(e.launchRecordFile)
        XCTAssertNil(e.localStateDelay)
        XCTAssertNil(e.pickerTimeout)
    }

    func testSwitches() {
        let e = AppEnvironment(environment: [
            "LINKFORK_CHROME_DATA": "/tmp/x/data",
            "LINKFORK_SUPPORT_DIR": "/tmp/x/support",
            "LINKFORK_LOG_DIR": "/tmp/x/log",
            "LINKFORK_CHROME": "absent",
            "LINKFORK_LAUNCH_RECORD": "/tmp/x/rec",
            "LINKFORK_LOCAL_STATE_DELAY_MS": "150",
            "LINKFORK_PICKER_TIMEOUT_MS": "500",
        ], home: home)
        XCTAssertEqual(e.chromeDataFolder.path, "/tmp/x/data")
        XCTAssertEqual(e.localStatePath.path, "/tmp/x/data/Local State")
        XCTAssertEqual(e.rulesPath.path, "/tmp/x/support/rules.json")
        XCTAssertEqual(e.logFolder.path, "/tmp/x/log")
        XCTAssertTrue(e.chromeForcedAbsent)
        XCTAssertEqual(e.launchRecordFile?.path, "/tmp/x/rec")
        XCTAssertEqual(e.localStateDelay, .milliseconds(150))
        XCTAssertEqual(e.pickerTimeout, .milliseconds(500))
    }

    func testBadNumbersAreIgnored() {
        for bad in ["-5", "abc", "1e3", " 10", "4294967296", "", "10 ", "+5", "١٠"] {
            let e = AppEnvironment(environment: [
                "LINKFORK_LOCAL_STATE_DELAY_MS": bad,
                "LINKFORK_PICKER_TIMEOUT_MS": bad,
            ], home: home)
            XCTAssertNil(e.localStateDelay, bad)
            XCTAssertNil(e.pickerTimeout, bad)
        }
        let e = AppEnvironment(environment: ["LINKFORK_PICKER_TIMEOUT_MS": "4294967295"], home: home)
        XCTAssertEqual(e.pickerTimeout, .milliseconds(4294967295))
    }

    func testRelativePathBecomesAbsolute() {
        let e = AppEnvironment(environment: ["LINKFORK_CHROME_DATA": "Fixtures/chrome-3"], home: home)
        XCTAssertTrue(e.chromeDataFolder.path.hasPrefix("/"))
        XCTAssertTrue(e.chromeDataFolder.path.hasSuffix("/Fixtures/chrome-3"))
    }

    private static let twelve = [
        "LINKFORK_CHROME_DATA", "LINKFORK_SUPPORT_DIR", "LINKFORK_LOG_DIR", "LINKFORK_CHROME",
        "LINKFORK_LAUNCH_RECORD", "LINKFORK_LOCAL_STATE_DELAY_MS", "LINKFORK_PICKER_TIMEOUT_MS",
        "LINKFORK_LOCAL_STATE_ERROR", "LINKFORK_SYSTEM_RECORD", "LINKFORK_SHOW_WELCOME",
    ]

    func testForcedDenied() {
        XCTAssertTrue(AppEnvironment(environment: ["LINKFORK_LOCAL_STATE_ERROR": "denied"], home: home).localStateForcedDenied)
        for v in ["Denied", "true", "", "denied "] {
            XCTAssertFalse(AppEnvironment(environment: ["LINKFORK_LOCAL_STATE_ERROR": v], home: home).localStateForcedDenied, v)
        }
    }

    func testSystemRecord() {
        let a = AppEnvironment(environment: ["LINKFORK_SYSTEM_RECORD": "/tmp/x/sys"], home: home).systemRecord
        XCTAssertEqual(a, SystemRecordSwitch(file: URL(fileURLWithPath: "/tmp/x/sys"), failRequests: false))
        let b = AppEnvironment(environment: ["LINKFORK_SYSTEM_RECORD": "fail:/tmp/x/sys"], home: home).systemRecord
        XCTAssertEqual(b, SystemRecordSwitch(file: URL(fileURLWithPath: "/tmp/x/sys"), failRequests: true))
        for v in ["", "fail:"] {
            XCTAssertNil(AppEnvironment(environment: ["LINKFORK_SYSTEM_RECORD": v], home: home).systemRecord, v)
        }
    }

    func testShowWelcome() {
        XCTAssertTrue(AppEnvironment(environment: ["LINKFORK_SHOW_WELCOME": "1"], home: home).showWelcomeAtLaunch)
        for v in ["true", "0", "", "11"] {
            XCTAssertFalse(AppEnvironment(environment: ["LINKFORK_SHOW_WELCOME": v], home: home).showWelcomeAtLaunch, v)
        }
    }

    func testIsTestInstance() {
        XCTAssertFalse(AppEnvironment(environment: [:], home: home).isTestInstance)
        for k in ["LINKFORK_CHROME_DATA", "LINKFORK_SUPPORT_DIR", "LINKFORK_LOG_DIR",
                  "LINKFORK_LAUNCH_RECORD", "LINKFORK_SYSTEM_RECORD"] {
            XCTAssertTrue(AppEnvironment(environment: [k: "/tmp/x/y"], home: home).isTestInstance, k)
        }
        XCTAssertFalse(AppEnvironment(environment: ["LINKFORK_SHOW_WELCOME": "1", "LINKFORK_CHROME": "absent"], home: home).isTestInstance)
    }

    func testWelcomePolicy() {
        XCTAssertTrue(WelcomePolicy.showAtLaunch(isTestInstance: false, forced: false, alreadyShown: false))
        XCTAssertFalse(WelcomePolicy.showAtLaunch(isTestInstance: false, forced: false, alreadyShown: true))
        XCTAssertFalse(WelcomePolicy.showAtLaunch(isTestInstance: true, forced: false, alreadyShown: false))
        XCTAssertTrue(WelcomePolicy.showAtLaunch(isTestInstance: true, forced: true, alreadyShown: true))
    }

    func testEffectiveEnvironment() {
        var env = ["HOME": "/h", "PATH": "/bin", "LINKFORK_X": "1"]
        for k in Self.twelve { env[k] = "/tmp/x/v" }
        let release = AppEnvironment.effectiveEnvironment(env, isTestBuild: false)
        XCTAssertEqual(release, ["HOME": "/h", "PATH": "/bin"])
        XCTAssertEqual(AppEnvironment.effectiveEnvironment(env, isTestBuild: true), env)
        let e = AppEnvironment(environment: release, home: home)
        XCTAssertFalse(e.isTestInstance)
        XCTAssertEqual(e, AppEnvironment(environment: [:], home: home))
    }
}
