import Foundation
import PickerCore

/// C-14: prints the one decision a URL would get and opens nothing. Interface layer (D-6).
/// The tokens are machine output for checks and for testing rules, not user-facing copy (D-11).
enum ResolveCommand {
  static let usageStatus: Int32 = 64

  /// `arguments` are the words after `--resolve`: exactly one URL string.
  static func run(arguments: [String], environment: AppEnvironment) -> (
    output: String?, status: Int32, diagnostic: String?
  ) {
    guard arguments.count == 1 else { return (nil, usageStatus, nil) }
    guard let link = Link(urlString: arguments[0]) else { return ("refused", 0, nil) }

    let chromeFound = ChromeLauncher(environment: environment).isChromeFound()
    let rules = RulesFileStore(environment: environment).load()
    let source = LocalStateSource(environment: environment)
    let catalog = readCatalog(source)
    let resolution = Resolver.resolve(
      host: link.ruleHost, path: link.rulePath, rules: rules, profiles: catalog, chromeFound: chromeFound,
      isProfileFolder: { source.isProfileFolder($0) })

    var diagnostic: String?
    if case .broken(let line, let column, let reason) = rules, reason == .catchAll {
      diagnostic = L10n.string(.rulesErrorCatchAll, line, column)
    }

    switch resolution {
    case .open(let directory, let rule):
      return ("rule \(rule.source) \(directory)", 0, diagnostic)
    case .picker(let notes):
      let tokens = ["picker"] + (notes.isEmpty ? ["no-rule"] : notes.map(token))
      return (tokens.joined(separator: " "), 0, diagnostic)
    }
  }

  private static func token(_ note: PickerNote) -> String {
    switch note {
    case .chromeNotFound: return "chrome-not-found"
    case .profilesUnreadable: return "profiles-unreadable"
    case .profilesDenied: return "profiles-denied"
    case .noProfiles: return "no-profiles"
    case .rulesBroken(let line, let column): return "rules-broken \(line):\(column)"
    case .ruleProfileMissing: return "rule-profile-missing"
    case .ruleProfileAmbiguous: return "rule-profile-ambiguous"
    }
  }

  /// Runs the async read to its end on a worker task and waits for it on this thread.
  private static func readCatalog(_ source: LocalStateSource) -> ProfileCatalog {
    let box = Box()
    let done = DispatchSemaphore(value: 0)
    Task.detached {
      box.catalog = await source.read().0
      done.signal()
    }
    done.wait()
    return box.catalog
  }

  private final class Box: @unchecked Sendable {
    var catalog: ProfileCatalog = .unreadable
  }
}
