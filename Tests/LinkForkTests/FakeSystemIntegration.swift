import Foundation

@testable import LinkFork

/// Shared fake of `SystemIntegrating`: records each call, answers with the chosen state and error (C-21).
final class FakeSystemIntegration: SystemIntegrating {
  enum Call: Equatable {
    case isDefaultBrowser, makeDefault, openAccessSettings, openDefaultBrowserSettings, isChromeFound
  }

  var calls: [Call] = []
  var defaultState = false
  var chromeState = true
  var error: Error?

  func isDefaultBrowser() -> Bool {
    calls.append(.isDefaultBrowser)
    return defaultState
  }

  func makeDefault(completion: @escaping (Error?) -> Void) {
    calls.append(.makeDefault)
    completion(error)
  }

  func openAccessSettings() { calls.append(.openAccessSettings) }
  func openDefaultBrowserSettings() { calls.append(.openDefaultBrowserSettings) }

  func isChromeFound() -> Bool {
    calls.append(.isChromeFound)
    return chromeState
  }
}
