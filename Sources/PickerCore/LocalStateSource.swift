import Foundation

/// C-6: reads Chrome's Local State and the profile pictures off the main thread, for every link. Caches nothing (R-4).
public final class LocalStateSource: LocalStatePort, @unchecked Sendable {
  private let dataFolder: URL
  private let localStatePath: URL
  private let delay: Duration?
  private let forcedDenied: Bool
  private let queue = DispatchQueue(label: "local-state-source", qos: .userInitiated)

  public init(environment: AppEnvironment) {
    self.dataFolder = environment.chromeDataFolder
    self.localStatePath = environment.localStatePath
    self.delay = environment.localStateDelay
    self.forcedDenied = environment.localStateForcedDenied
  }

  public init(dataFolder: URL, delay: Duration? = nil, forcedDenied: Bool = false) {
    self.forcedDenied = forcedDenied
    self.dataFolder = dataFolder
    self.localStatePath = dataFolder.appendingPathComponent("Local State", isDirectory: false)
    self.delay = delay
  }

  /// True only for a name that is not empty and holds no `/` and no `..` (TH-4).
  public static func isSafeProfileName(_ name: String) -> Bool {
    !name.isEmpty && !name.contains("/") && !name.contains("..")
  }

  public func isProfileFolder(_ name: String) -> Bool {
    guard Self.isSafeProfileName(name) else { return false }
    let preferences = dataFolder.appendingPathComponent(name, isDirectory: true)
      .appendingPathComponent("Preferences", isDirectory: false)
    return FileManager.default.fileExists(atPath: preferences.path)
  }

  /// `<data folder>/<directory>/<file>`, or nil unless both names are plain (R-4, TH-4).
  public func picturePath(directory: String, file: String) -> URL? {
    guard Self.isSafeProfileName(directory), Self.isSafeProfileName(file) else { return nil }
    return dataFolder.appendingPathComponent(directory, isDirectory: true)
      .appendingPathComponent(file, isDirectory: false)
  }

  /// `.denied` only for POSIX EPERM on the error or its underlying error (D-25); EACCES is `.other`.
  public static func classify(_ error: Error) -> LocalStateReadError {
    func isEPERM(_ e: Error) -> Bool {
      let ns = e as NSError
      return ns.domain == NSPOSIXErrorDomain && ns.code == Int(EPERM)
    }
    if isEPERM(error) { return .denied }
    if let underlying = (error as NSError).userInfo[NSUnderlyingErrorKey] as? Error, isEPERM(underlying) {
      return .denied
    }
    return .other
  }

  public func read() async -> (ProfileCatalog, [String: Data]) {
    await withCheckedContinuation { continuation in
      queue.async { [self] in
        if let delay {
          let parts = delay.components
          let seconds = Double(parts.seconds) + Double(parts.attoseconds) / 1e18
          Thread.sleep(forTimeInterval: seconds)
        }
        continuation.resume(returning: readNow())
      }
    }
  }

  private func readNow() -> (ProfileCatalog, [String: Data]) {
    let result: Result<Data, LocalStateReadError>
    if forcedDenied {
      result = .failure(.denied)
    } else {
      do { result = .success(try Data(contentsOf: localStatePath)) } catch {
        result = .failure(Self.classify(error))
      }
    }
    let catalog = ProfileCatalog.parse(result)
    var pictures: [String: Data] = [:]
    if case .profiles(let list) = catalog {
      for profile in list {
        guard let file = profile.pictureFileName,
          let path = picturePath(directory: profile.directory, file: file),
          let data = try? Data(contentsOf: path)
        else { continue }
        pictures[profile.directory] = data
      }
    }
    return (catalog, pictures)
  }
}
