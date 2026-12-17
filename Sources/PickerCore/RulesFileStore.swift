import Foundation

/// C-7: the rules file, read for every link and menu opening (R-17, R-18, R-19).
public struct RulesFileStore: RulesPort, RulesWriterPort {
  /// The largest file that is parsed; one more byte read means the file is too big (TH-5).
  public static let sizeLimit = 1_048_576

  private let supportFolder: URL
  private let rulesPath: URL

  public init(environment: AppEnvironment) {
    supportFolder = environment.supportFolder
    rulesPath = environment.rulesPath
  }

  /// A missing file is no rules; a file over 1 MB or any other read error is broken at 1:1, unparsed.
  public func load() -> Rules {
    switch Self.read(rulesPath) {
    case .missing: return .none
    case .broken: return .broken(line: 1, column: 1)
    case .bytes(let bytes): return Rules.parse(bytes)
    }
  }

  private enum ReadResult {
    case missing
    case broken
    case bytes(Data)
  }

  private static func read(_ url: URL) -> ReadResult {
    var info = stat()
    if stat(url.path, &info) == 0, (info.st_mode & S_IFMT) != S_IFREG { return .broken }
    let handle: FileHandle
    do {
      handle = try FileHandle(forReadingFrom: url)
    } catch {
      return isMissing(error) ? .missing : .broken
    }
    defer { try? handle.close() }
    do {
      let bytes = try handle.read(upToCount: sizeLimit + 1) ?? Data()
      return bytes.count > sizeLimit ? .broken : .bytes(bytes)
    } catch {
      return .broken
    }
  }

  /// D-26: appends one rule beside the file's real target, atomically, and reads it back (H-17).
  public func append(match: String, profile: String, link: Link) -> SaveOutcome {
    let fm = FileManager.default
    let target = rulesPath.resolvingSymlinksInPath()
    let folder = target.deletingLastPathComponent()
    let current: Data?
    switch Self.read(target) {
    case .missing: current = nil
    case .broken: return .fileBroken(line: 1, column: 1)
    case .bytes(let bytes): current = bytes
    }
    let newBytes: Data
    switch RulesFileEdit.appending(match: match, profile: profile, to: current) {
    case .success(let data): newBytes = data
    case .failure(.fileBroken(let line, let column)): return .fileBroken(line: line, column: column)
    case .failure(.tooLarge): return .tooLarge
    }
    if newBytes.count > Self.sizeLimit { return .tooLarge }

    var permissions = 0o644
    if current != nil,
      let attrs = try? fm.attributesOfItem(atPath: target.path),
      let mode = attrs[.posixPermissions] as? NSNumber
    {
      permissions = mode.intValue
    }
    let temporary = folder.appendingPathComponent(".rules.\(UUID().uuidString).tmp")
    defer { try? fm.removeItem(at: temporary) }
    do {
      try fm.createDirectory(at: folder, withIntermediateDirectories: true)
      try newBytes.write(to: temporary, options: .withoutOverwriting)
      try fm.setAttributes([.posixPermissions: permissions], ofItemAtPath: temporary.path)
      if current == nil {
        try fm.moveItem(at: temporary, to: target)
      } else {
        _ = try fm.replaceItemAt(target, withItemAt: temporary)
      }
    } catch {
      return .writeFailed
    }

    guard case .bytes(let back) = Self.read(target), case .rules(let list) = Rules.parse(back),
      let last = list.last, last.source == match, last.profile == profile,
      let host = link.ruleHost, last.matches(host: host, path: link.rulePath)
    else { return .notConfirmed }
    return .saved(.rules(list))
  }

  /// Creates the folder and the example file only when no file is there; returns the error when it cannot.
  public func ensureExists() -> Error? {
    let fm = FileManager.default
    if fm.fileExists(atPath: rulesPath.path) { return nil }
    do {
      try fm.createDirectory(at: supportFolder, withIntermediateDirectories: true)
      try Self.example.write(to: rulesPath, options: .withoutOverwriting)
      return nil
    } catch {
      if fm.fileExists(atPath: rulesPath.path) { return nil }
      return error
    }
  }

  /// D-14: one harmless rule for a reserved name.
  static let example = Data(
    """
    {
      "rules": [
        {
          "match": "**.example.invalid",
          "profile": "Default"
        }
      ]
    }

    """.utf8)

  private static func isMissing(_ error: Error) -> Bool {
    let e = error as NSError
    if e.domain == NSCocoaErrorDomain {
      return e.code == NSFileReadNoSuchFileError || e.code == NSFileNoSuchFileError
    }
    if e.domain == NSPOSIXErrorDomain { return e.code == Int(ENOENT) }
    if let u = e.userInfo[NSUnderlyingErrorKey] as? NSError, u.domain == NSPOSIXErrorDomain {
      return u.code == Int(ENOENT)
    }
    return false
  }
}
