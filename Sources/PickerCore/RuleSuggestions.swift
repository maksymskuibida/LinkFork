import Foundation

/// What a suggested rule covers, for S-3's plain-words line (C-18).
public enum RuleScope: Equatable, Sendable {
  case exactPath
  case pathPrefix(String)
  case host(String)
  case subdomains(String)
}

/// One suggested rule: the `match` text and its scope.
public struct RuleOption: Equatable, Sendable {
  public var pattern: String
  public var scope: RuleScope

  public init(pattern: String, scope: RuleScope) {
    self.pattern = pattern
    self.scope = scope
  }
}

/// C-18, D-26: the rule suggestions for a link, at most nine, each one parsing (TH-12). Pure.
public enum RuleSuggestions {
  public static func make(link: Link) -> [RuleOption] {
    guard var host = link.ruleHost, !host.isEmpty else { return [] }
    if host.hasSuffix(".") { host.removeLast() }
    if host.isEmpty { return [] }
    var options: [RuleOption] = [RuleOption(pattern: host, scope: .host(host))]

    if let path = link.rulePath, !path.contains("*") {
      if path != "/" {
        options.append(RuleOption(pattern: host + path, scope: .exactPath))
        let segments = path.split(separator: "/", omittingEmptySubsequences: true)
        for count in stride(from: 3, through: 1, by: -1) where count < segments.count {
          let prefix = host + "/" + segments.prefix(count).joined(separator: "/")
          options.append(RuleOption(pattern: prefix + "/*", scope: .pathPrefix(prefix)))
        }
      }
    }

    let labels = host.split(separator: ".", omittingEmptySubsequences: false)
    var made = 0
    var keep = labels.count
    while keep >= 2, made < 3 {
      let domain = labels.suffix(keep).joined(separator: ".")
      options.append(RuleOption(pattern: "**." + domain, scope: .subdomains(domain)))
      made += 1
      keep -= 1
    }

    return Array(
      options.filter { option in
        guard option.pattern != "**", case .success = RulePattern.parse(match: option.pattern)
        else { return false }
        return true
      }.prefix(9))
  }
}
