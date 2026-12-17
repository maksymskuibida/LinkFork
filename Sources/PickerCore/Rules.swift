import Foundation

/// One rule of the rules file (D-14): a pattern and the profile it names, with its position in the file.
public struct Rule: Equatable, Sendable {
  public var pattern: RulePattern
  /// The `match` or old `host` text as written in the file (printed by the resolve mode).
  public var source: String
  public var profile: String
  public var line: Int
  public var column: Int

  public init(pattern: RulePattern, source: String, profile: String, line: Int, column: Int) {
    self.pattern = pattern
    self.source = source
    self.profile = profile
    self.line = line
    self.column = column
  }

  /// A rule from a `match` text, nil when the text breaks D-24's grammar.
  public init?(match: String, profile: String, line: Int, column: Int) {
    guard case .success(let pattern) = RulePattern.parse(match: match) else { return nil }
    self.init(pattern: pattern, source: match, profile: profile, line: line, column: column)
  }

  /// Whether the rule's pattern matches the link's rule host and rule path (D-24). Without a path only
  /// host-only rules match.
  public func matches(host candidate: String, path: String? = nil) -> Bool {
    pattern.matches(host: candidate, path: path)
  }
}

/// The value a rules load gives.
public enum Rules: Equatable, Sendable {
  case none
  case rules([Rule])
  case broken(line: Int, column: Int, reason: RulesBrokenReason = .other)
}
