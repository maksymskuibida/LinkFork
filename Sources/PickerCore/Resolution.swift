import Foundation

/// A message the picker shows, in S-1's order (C-14 prints them in this order).
public enum PickerNote: Equatable, Sendable {
    case chromeNotFound
    case profilesUnreadable
    case profilesDenied
    case noProfiles
    case rulesBroken(line: Int, column: Int)
    case ruleProfileMissing(rule: Rule)
    case ruleProfileAmbiguous(rule: Rule)
}

/// The one decision for a link (R-3).
public enum Resolution: Equatable, Sendable {
    case open(directory: String, rule: Rule)
    case picker(notes: [PickerNote])
}

public enum Resolver {
    public static func resolve(host: String?, path: String? = nil, rules: Rules, profiles: ProfileCatalog,
                               chromeFound: Bool, isProfileFolder: (String) -> Bool) -> Resolution {
        var notes: [PickerNote] = []
        if !chromeFound { notes.append(.chromeNotFound) }
        switch profiles {
        case .unreadable: notes.append(.profilesUnreadable)
        case .denied: notes.append(.profilesDenied)
        case .profiles(let list): if list.isEmpty { notes.append(.noProfiles) }
        }

        // Every rule is evaluated; the most specific match wins, the earlier rule winning a tie (D-24, R-17).
        var matched: Rule?
        switch rules {
        case .broken(let line, let column, _): notes.append(.rulesBroken(line: line, column: column))
        case .rules(let list):
            if let host = host {
                var best: RulePattern.Specificity?
                for rule in list where rule.matches(host: host, path: path) {
                    let s = rule.pattern.specificity
                    if best == nil || s > best! {
                        best = s
                        matched = rule
                    }
                }
            }
        case .none: break
        }

        guard let rule = matched else { return .picker(notes: notes) }

        var opened: String?
        switch profiles {
        case .unreadable, .denied:
            if isProfileFolder(rule.profile) { opened = rule.profile } else { notes.append(.ruleProfileMissing(rule: rule)) }
        case .profiles:
            if let byDirectory = profiles.profile(directory: rule.profile) {
                opened = byDirectory.directory
            } else {
                let named = profiles.profiles(named: rule.profile)
                if named.count == 1 { opened = named[0].directory }
                else if named.isEmpty { notes.append(.ruleProfileMissing(rule: rule)) }
                else { notes.append(.ruleProfileAmbiguous(rule: rule)) }
            }
        }
        if chromeFound, let directory = opened { return .open(directory: directory, rule: rule) }
        return .picker(notes: notes)
    }
}
