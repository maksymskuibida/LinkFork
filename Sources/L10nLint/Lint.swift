import Foundation

struct Violation: Equatable {
  let file: String
  let line: Int
  let rule: String

  var description: String { "\(file):\(line): \(rule)" }
}

enum Lint {
  static let exemptKeys: Set<String> = ["CFBundleName", "CFBundleDisplayName"]
  static let keyPattern = "^[a-z][a-z0-9_]*(\\.[a-z][a-z0-9_]*)+$"

  // User-facing text APIs of R-12, each followed by a string literal.
  static let apiPatterns: [String] = [
    "\\bText\\(\\s*(?:verbatim\\s*:)?", "\\bLabel\\(", "\\bButton\\(",
    "\\bNSMenuItem\\(\\s*title:", "\\.title\\s*=(?!=)",
    "\\bmessageText\\s*=(?!=)", "\\binformativeText\\s*=(?!=)",
    "\\baddButton\\(\\s*withTitle:",
    "\\baccessibilityLabel\\s*(?:\\(|=(?!=)|:)", "\\bsetAccessibilityLabel\\(",
    "\\baccessibilityDescription\\s*(?::|=(?!=))",
    "\\.help\\(", "\\btoolTip\\s*(?:=(?!=)|:)",
  ]
  // Group 1 is the run of # of a raw literal and group 2 its text (it may hold a quote or end in a
  // backslash); group 3 is the text of a plain literal.
  static let literal =
    "\\s*(?:(#+)\"((?:(?!\"\\1)[\\s\\S])*)\"\\1|\"((?:[^\"\\\\]|\\\\.)*)\")"

  static func isKey(_ s: String) -> Bool {
    s.range(of: keyPattern, options: .regularExpression) != nil
  }

  static func parseStrings(_ url: URL) -> [String: String]? {
    guard let data = try? Data(contentsOf: url),
      let plist = try? PropertyListSerialization.propertyList(from: data, format: nil),
      let dict = plist as? [String: String]
    else { return nil }
    return dict
  }

  static func lineOf(_ needle: String, in url: URL) -> Int {
    guard let text = try? String(contentsOf: url, encoding: .utf8) else { return 1 }
    for (i, l) in text.components(separatedBy: "\n").enumerated() where l.contains("\"\(needle)\"")
    {
      return i + 1
    }
    return 1
  }

  static func swiftFiles(under folder: URL) -> [URL] {
    guard let e = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil) else {
      return []
    }
    return (e.allObjects as? [URL] ?? []).filter { $0.pathExtension == "swift" }.sorted {
      $0.path < $1.path
    }
  }

  static func matches(_ pattern: String, in line: String) -> [[String]] {
    guard let re = try? NSRegularExpression(pattern: pattern) else { return [] }
    let ns = line as NSString
    return re.matches(in: line, range: NSRange(location: 0, length: ns.length)).map { m in
      (0..<m.numberOfRanges).map { i in
        m.range(at: i).location == NSNotFound ? "" : ns.substring(with: m.range(at: i))
      }
    }
  }

  /// Replaces line comments with spaces, keeping every offset.
  static func maskComments(_ text: String) -> String {
    guard let re = try? NSRegularExpression(pattern: "(?m)(?:^|(?<=\\s))//[^\\n]*") else {
      return text
    }
    let ns = text as NSString
    var out = text
    for m in re.matches(in: text, range: NSRange(location: 0, length: ns.length)).reversed() {
      let r = Range(m.range, in: out)!
      out.replaceSubrange(r, with: String(repeating: " ", count: m.range.length))
    }
    return out
  }

  static func lineOffsets(_ text: String) -> [Int] {
    var starts = [0]
    var i = 0
    for u in text.utf16 {
      i += 1
      if u == 0x0A { starts.append(i) }
    }
    return starts
  }

  /// Blanks string bodies and nested parentheses, keeping offsets, so only top-level labels remain.
  static func flatten(_ s: String) -> String {
    var out: [UInt16] = []
    var depth = 0
    var inString = false
    var escaped = false
    for c in s.utf16 {
      if inString {
        if escaped {
          escaped = false
        } else if c == 0x5C {
          escaped = true
        } else if c == 0x22 {
          inString = false
        }
        out.append(0x20)
      } else if c == 0x22 {
        inString = true
        out.append(0x20)
      } else if c == 0x28 {
        depth += 1
        out.append(0x20)
      } else if c == 0x29 {
        depth = max(0, depth - 1)
        out.append(0x20)
      } else {
        out.append(depth > 0 ? 0x20 : c)
      }
    }
    return String(decoding: out, as: UTF16.self)
  }

  static func run(sources: URL, catalog: URL) -> [Violation] {
    var out: [Violation] = []
    var english: [String: String] = [:]

    var isDir: ObjCBool = false
    for (folder, ext) in [(sources, "swift"), (catalog, "strings")] {
      if !FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDir)
        || !isDir.boolValue
      {
        out.append(Violation(file: folder.path, line: 0, rule: "folder does not exist"))
      } else if ((try? FileManager.default.subpathsOfDirectory(atPath: folder.path)) ?? [])
        .filter({ $0.hasSuffix("." + ext) }).isEmpty
      {
        out.append(Violation(file: folder.path, line: 0, rule: "folder has no .\(ext) files"))
      }
    }
    if !out.isEmpty { return out }

    // Catalog files.
    let stringsFiles =
      ((try? FileManager.default.contentsOfDirectory(at: catalog, includingPropertiesForKeys: nil))
      ?? [])
      .filter { $0.pathExtension == "strings" }.sorted { $0.path < $1.path }
    for file in stringsFiles {
      guard let dict = parseStrings(file) else {
        out.append(Violation(file: file.path, line: 1, rule: "R-12 catalog file does not parse"))
        continue
      }
      for key in dict.keys.sorted() {
        if exemptKeys.contains(key) {
          if dict[key]?.isEmpty == false { english[key] = dict[key] }
          continue
        }
        if !isKey(key) {
          out.append(
            Violation(
              file: file.path, line: lineOf(key, in: file),
              rule: "R-12 catalog key \"\(key)\" is not a dotted lower-case identifier"))
        } else if let v = dict[key], !v.isEmpty {
          english[key] = v
        }
      }
    }

    // Swift sources: matched against the whole file text so wrapped calls are caught.
    for file in swiftFiles(under: sources) {
      guard let raw = try? String(contentsOf: file, encoding: .utf8) else { continue }
      let text = maskComments(raw)
      let ns = text as NSString
      let lineStarts = lineOffsets(text)
      func lineAt(_ offset: Int) -> Int {
        var lo = 0
        var hi = lineStarts.count - 1
        while lo < hi {
          let mid = (lo + hi + 1) / 2
          if lineStarts[mid] <= offset { lo = mid } else { hi = mid - 1 }
        }
        return lo + 1
      }
      for api in apiPatterns {
        guard let re = try? NSRegularExpression(pattern: api + literal) else { continue }
        for m in re.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
          let litRange = m.range(at: 2).location != NSNotFound ? m.range(at: 2) : m.range(at: 3)
          let lit = ns.substring(with: litRange)
          if !(isKey(lit) && english[lit] != nil) {
            out.append(
              Violation(
                file: file.path, line: lineAt(m.range.location),
                rule:
                  "R-12 literal \"\(lit)\" passed to a user-facing text API is not a catalog key"))
          }
        }
      }
      // Any value: or defaultValue: given to a localisation call, except value: nil.
      if let call = try? NSRegularExpression(
        pattern:
          "\\b(?:localizedString|NSLocalizedString|LocalizedStringResource)\\b[^(]*\\(|\\bString\\s*\\((?=\\s*localized\\b)"
      ),
        let arg = try? NSRegularExpression(
          pattern: "(?<![A-Za-z0-9_])(?:value|defaultValue)\\s*:\\s*+(?!nil\\b)")
      {
        for m in call.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
          let start = m.range.location + m.range.length
          var depth = 1
          var i = start
          var inString = false
          while i < ns.length, depth > 0 {
            let c = ns.character(at: i)
            if inString {
              if c == 0x5C { i += 1 } else if c == 0x22 { inString = false }
            } else if c == 0x22 {
              inString = true
            } else if c == 0x28 {
              depth += 1
            } else if c == 0x29 {
              depth -= 1
            }
            i += 1
          }
          let span = NSRange(location: start, length: max(0, i - start))
          // Only top-level labels count: blank out nested parentheses and string bodies first.
          let flat = flatten(ns.substring(with: span))
          let fns = flat as NSString
          for a in arg.matches(in: flat, range: NSRange(location: 0, length: fns.length)) {
            out.append(
              Violation(
                file: file.path, line: lineAt(start + a.range.location),
                rule: "R-12 localisation call gives a value: or defaultValue: argument"))
          }
        }
      }
      if text.contains("enum L10nKey"),
        let re = try? NSRegularExpression(pattern: "\\bcase\\s+\\w+\\s*=\\s*\"([^\"]*)\"")
      {
        for m in re.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
          let v = ns.substring(with: m.range(at: 1))
          if english[v] == nil {
            out.append(
              Violation(
                file: file.path, line: lineAt(m.range.location),
                rule: "R-12 L10nKey raw value \"\(v)\" has no English value in the catalog"))
          }
        }
      }
    }
    return out
  }
}
