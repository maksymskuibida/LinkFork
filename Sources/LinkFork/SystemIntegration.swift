import AppKit
import PickerCore

/// Every call the status menu (C-12) and the welcome window (C-20) make on macOS settings (C-21).
protocol SystemIntegrating: AnyObject {
  func isDefaultBrowser() -> Bool
  func makeDefault(completion: @escaping (Error?) -> Void)
  func openAccessSettings()
  func openDefaultBrowserSettings()
  func isChromeFound() -> Bool
}

/// The error a default-browser request completes with under `failRequests` (D-19).
struct SystemRequestFailed: Error, Equatable {}

/// C-21: the one adapter to macOS settings. With `systemRecord` set, every request appends one JSON
/// line to that file and touches no system setting (D-19).
final class SystemIntegration: SystemIntegrating, SystemPort {
  static let fullDiskAccessURL = "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles"
  static let privacyURL = "x-apple.systempreferences:com.apple.preference.security"
  static let desktopDockURL = "x-apple.systempreferences:com.apple.Desktop-Settings.extension"

  private let record: SystemRecordSwitch?
  private let chromeFinder: () -> Bool
  private let isTestBuild: Bool
  private let setDefault: (URL, String, @escaping (Error?) -> Void) -> Void
  private let openURL: (URL) -> Bool
  private let lock = NSLock()

  init(
    environment: AppEnvironment,
    chromeFinder: (() -> Bool)? = nil,
    isTestBuild: Bool = Bundle.main.object(forInfoDictionaryKey: "LinkForkTestBuild") as? Bool == true,
    setDefault: @escaping (URL, String, @escaping (Error?) -> Void) -> Void = { url, scheme, done in
      NSWorkspace.shared.setDefaultApplication(at: url, toOpenURLsWithScheme: scheme, completion: done)
    },
    openURL: @escaping (URL) -> Bool = { NSWorkspace.shared.open($0) }
  ) {
    self.record = environment.systemRecord
    self.isTestBuild = isTestBuild
    self.setDefault = setDefault
    self.openURL = openURL
    self.chromeFinder = chromeFinder ?? { ChromeLauncher(environment: environment).isChromeFound() }
  }

  func isDefaultBrowser() -> Bool {
    guard let https = URL(string: "https://example.com"),
      let handler = NSWorkspace.shared.urlForApplication(toOpen: https)
    else { return false }
    return handler.resolvingSymlinksInPath() == Bundle.main.bundleURL.resolvingSymlinksInPath()
  }

  func makeDefault(completion: @escaping (Error?) -> Void) {
    if let record {
      appendLine(["request": "default-browser", "scheme": "http"], to: record.file)
      if record.failRequests {
        DispatchQueue.main.async { completion(SystemRequestFailed()) }
        return
      }
      appendLine(["request": "default-browser", "scheme": "https"], to: record.file)
      DispatchQueue.main.async { completion(nil) }
      return
    }
    if isTestBuild {
      DispatchQueue.main.async { completion(SystemRequestFailed()) }
      return
    }
    NSApp?.activate()
    let app = Bundle.main.bundleURL
    let setDefault = self.setDefault
    setDefault(app, "http") { error in
      DispatchQueue.main.async {
        if let error { completion(error); return }
        setDefault(app, "https") { error in
          DispatchQueue.main.async { completion(error) }
        }
      }
    }
  }

  func openAccessSettings() {
    if let record {
      appendLine(["request": "open-settings", "page": "full-disk-access"], to: record.file)
      return
    }
    if isTestBuild { return }
    if let url = URL(string: Self.fullDiskAccessURL), openURL(url) { return }
    if let url = URL(string: Self.privacyURL) { _ = openURL(url) }
  }

  func openDefaultBrowserSettings() {
    if let record {
      appendLine(["request": "open-settings", "page": "desktop-dock"], to: record.file)
      return
    }
    if isTestBuild { return }
    if let url = URL(string: Self.desktopDockURL) { _ = openURL(url) }
  }

  func isChromeFound() -> Bool { chromeFinder() }

  private func appendLine(_ object: [String: String], to file: URL) {
    lock.lock()
    defer { lock.unlock() }
    guard var line = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
    else { return }
    line.append(0x0A)
    let fm = FileManager.default
    do {
      try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
      if !fm.fileExists(atPath: file.path) { _ = fm.createFile(atPath: file.path, contents: nil) }
      let handle = try FileHandle(forWritingTo: file)
      defer { try? handle.close() }
      try handle.seekToEnd()
      try handle.write(contentsOf: line)
    } catch {}
  }
}
