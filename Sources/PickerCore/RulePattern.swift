import Foundation

/// Why a rules file is broken, when the reader can say more than "other" (C-3): the catch-all `**` written
/// with a path or in the old `host` field gets its own message (R-22, D-24).
public enum RulesBrokenReason: Error, Equatable, Sendable {
  case other
  case catchAll
}

/// The parsed form of one rule's pattern, by D-24's grammar: a host pattern of whole labels and an optional
/// exact or `*`-ended path. Pure; no I/O.
public struct RulePattern: Equatable, Sendable {
  public enum Label: Equatable, Sendable {
    case literal(String)
    /// `*`: exactly one label.
    case one
  }

  public enum Host: Equatable, Sendable {
    /// The catch-all `**`: every present rule host (D-24).
    case catchAll
    /// `deep` is a leading `**` (zero or more labels in front of `labels`).
    case labels(deep: Bool, [Label])
  }

  public enum Path: Equatable, Sendable {
    case any
    /// An exact path, as written.
    case exact(String)
    /// The text before the final `*`.
    case prefix(String)
  }

  public var host: Host
  public var path: Path

  /// The sortable value of D-24: path kind, prefix length, host kind, literal label count.
  public struct Specificity: Comparable, Equatable, Sendable {
    var pathKind: Int
    var prefixLength: Int
    var hostKind: Int
    var literalLabels: Int

    public static func < (a: Specificity, b: Specificity) -> Bool {
      if a.pathKind != b.pathKind { return a.pathKind < b.pathKind }
      if a.prefixLength != b.prefixLength { return a.prefixLength < b.prefixLength }
      if a.hostKind != b.hostKind { return a.hostKind < b.hostKind }
      return a.literalLabels < b.literalLabels
    }
  }

  public var specificity: Specificity {
    var pathKind = 0
    var prefixLength = 0
    switch path {
    case .any: break
    case .prefix(let text):
      pathKind = 1
      prefixLength = text.utf8.count
    case .exact: pathKind = 2
    }
    var hostKind = 0
    var literals = 0
    switch host {
    case .catchAll: break
    case .labels(let deep, let labels):
      literals = labels.filter { if case .literal = $0 { return true } else { return false } }.count
      if deep {
        hostKind = 1
      } else if literals == labels.count {
        hostKind = 3
      } else {
        hostKind = 2
      }
    }
    return Specificity(
      pathKind: pathKind, prefixLength: prefixLength, hostKind: hostKind, literalLabels: literals)
  }

  // MARK: parsing

  static let maxHostLength = 253
  static let maxLabelLength = 63
  static let maxPathLength = 2048

  /// The `match` form: a host pattern, then optionally a path pattern that starts with `/`.
  public static func parse(match text: String) -> Result<RulePattern, RulesBrokenReason> {
    if text == "**" { return .success(RulePattern(host: .catchAll, path: .any)) }
    let hostText: Substring
    var pathText: Substring?
    if let slash = text.firstIndex(of: "/") {
      hostText = text[..<slash]
      pathText = text[slash...]
    } else {
      hostText = Substring(text)
    }
    if hostText == "**", pathText != nil { return .failure(.catchAll) }
    guard let host = parseHost(String(hostText)) else { return .failure(.other) }
    var path = Path.any
    if let pathText {
      guard let parsed = parsePath(String(pathText)) else { return .failure(.other) }
      path = parsed
    }
    return .success(RulePattern(host: host, path: path))
  }

  /// The old `host` form: an exact host, or `*.x` read as `**.x` (D-14, R-22).
  public static func parse(host text: String) -> Result<RulePattern, RulesBrokenReason> {
    if text == "**" { return .failure(.catchAll) }
    if text.hasPrefix("*.") {
      guard !text.dropFirst(2).contains("*"),
        let host = parseHost("**." + text.dropFirst(2))
      else { return .failure(.other) }
      return .success(RulePattern(host: host, path: .any))
    }
    guard !text.contains("*"), let host = parseHost(text) else { return .failure(.other) }
    return .success(RulePattern(host: host, path: .any))
  }

  private static func isLiteralLabel(_ label: Substring) -> Bool {
    guard !label.isEmpty, label.utf8.count <= maxLabelLength else { return false }
    return label.utf8.allSatisfy { b in
      (b >= 0x30 && b <= 0x39) || (b >= 0x41 && b <= 0x5A) || (b >= 0x61 && b <= 0x7A) || b == 0x2D
    }
  }

  /// A host pattern other than the bare `**`; nil when it breaks the grammar.
  private static func parseHost(_ text: String) -> Host? {
    guard !text.isEmpty, text.utf8.count <= maxHostLength else { return nil }
    var parts = text.lowercased().split(separator: ".", omittingEmptySubsequences: false)
    var deep = false
    if parts.first == "**" {
      deep = true
      parts.removeFirst()
    }
    if parts.isEmpty { return nil }
    var labels: [Label] = []
    for part in parts {
      if part == "*" {
        labels.append(.one)
      } else if isLiteralLabel(part) {
        labels.append(.literal(String(part)))
      } else {
        return nil
      }
    }
    if deep || labels.contains(.one) {
      guard labels.count >= 2, labels[labels.count - 1] != .one, labels[labels.count - 2] != .one
      else { return nil }
    }
    return .labels(deep: deep, labels)
  }

  /// A path pattern that starts with `/`: exact, or ending in one `*` as a prefix.
  private static func parsePath(_ text: String) -> Path? {
    guard text.hasPrefix("/"), text.utf8.count <= maxPathLength else { return nil }
    for b in text.utf8 {
      if b < 0x21 || b > 0x7E || b == UInt8(ascii: "?") || b == UInt8(ascii: "#")
        || b == UInt8(ascii: "\\")
      {
        return nil
      }
    }
    let stars = text.utf8.filter { $0 == UInt8(ascii: "*") }.count
    if stars == 0 { return .exact(text) }
    if stars == 1, text.hasSuffix("*") { return .prefix(String(text.dropLast())) }
    return nil
  }

  // MARK: matching

  /// Lower-cased host with port and trailing dot removed.
  static func normalized(_ value: String) -> String {
    var text = value.lowercased()
    if text.hasPrefix("[") {
      if let close = text.firstIndex(of: "]") { text = String(text[...close]) }
    } else if text.filter({ $0 == ":" }).count == 1, let colon = text.firstIndex(of: ":") {
      text = String(text[..<colon])
    }
    while text.hasSuffix(".") { text.removeLast() }
    return text
  }

  /// True when the link's rule host and rule path match (D-24, R-22). A nil path is an absent rule path,
  /// which no path rule matches.
  public func matches(host candidate: String, path linkPath: String?) -> Bool {
    let target = RulePattern.normalized(candidate).split(
      separator: ".", omittingEmptySubsequences: false)
    if target.contains(where: { $0.isEmpty }) { return false }
    guard matchesHost(target) else { return false }
    switch path {
    case .any: return true
    case .exact(let text):
      guard let p = RulePattern.usablePath(linkPath) else { return false }
      return p == text
    case .prefix(let text):
      guard let p = RulePattern.usablePath(linkPath) else { return false }
      if p.hasPrefix(text) { return true }
      return text.hasSuffix("/") && p == String(text.dropLast())
    }
  }

  private func matchesHost(_ target: [Substring]) -> Bool {
    switch host {
    case .catchAll:
      return true
    case .labels(let deep, let labels):
      if deep {
        if target.count < labels.count { return false }
      } else if target.count != labels.count {
        return false
      }
      let tail = target.suffix(labels.count)
      for (given, wanted) in zip(tail, labels) {
        if case .literal(let text) = wanted, text != given { return false }
      }
      return true
    }
  }

  /// The link path a path rule is compared with: nil when absent or when it holds a dot segment (TH-3).
  private static func usablePath(_ path: String?) -> String? {
    guard let path else { return nil }
    let p = path.isEmpty ? "/" : path
    for segment in p.split(separator: "/", omittingEmptySubsequences: true) {
      let lower = segment.lowercased().replacingOccurrences(of: "%2e", with: ".")
      if lower == "." || lower == ".." { return nil }
    }
    return p
  }
}
