import Foundation

/// C-18, D-26: the byte-exact edit that appends a rule to the rules file's text. Pure; no I/O.
public enum RulesFileEdit {
  public static let sizeLimit = 1_048_576

  public enum Fault: Error, Equatable, Sendable {
    case fileBroken(line: Int, column: Int)
    case tooLarge
  }

  public static func appending(match: String, profile: String, to file: Data?) -> Result<
    Data, Fault
  > {
    let rule = serialise(match: match, profile: profile)
    guard let file else {
      let text = "{\n    \"rules\": [\n        \(rule)\n    ]\n}\n"
      return checked(Data(text.utf8))
    }
    if case .broken(let line, let column, _) = Rules.parse(file) {
      return .failure(.fileBroken(line: line, column: column))
    }
    let bytes = [UInt8](file)
    guard case .success(let root) = RulesJSON.parse(bytes),
      case .object(let members) = root.value,
      let list = members.first(where: { $0.key == "rules" })?.value,
      case .array(let items) = list.value
    else { return .failure(.fileBroken(line: 1, column: 1)) }

    let ruleBytes = [UInt8](rule.utf8)
    let newline: [UInt8] = usesCRLF(bytes) ? [13, 10] : [10]
    var out = bytes
    if let first = items.first, let last = items.last {
      let lineStart = lineStart(bytes, before: first.startOffset)
      let lead = Array(bytes[lineStart..<first.startOffset])
      let separator: [UInt8]
      if lead.allSatisfy({ $0 == 32 || $0 == 9 }), first.at.line > list.at.line {
        separator = [44] + newline + lead
      } else {
        separator = [44, 32]
      }
      out.insert(contentsOf: separator + ruleBytes, at: last.endOffset)
    } else {
      let open = list.startOffset + 1
      let lineBegin = lineStart(bytes, before: list.startOffset)
      let listIndent = Array(bytes[lineBegin..<list.startOffset].prefix { $0 == 32 || $0 == 9 })
      let tight = bytes[open] == UInt8(ascii: "]")
      var insert = newline + listIndent + [32, 32, 32, 32] + ruleBytes
      if tight { insert += newline + listIndent }
      out.insert(contentsOf: insert, at: open)
    }
    return checked(Data(out))
  }

  private static func checked(_ data: Data) -> Result<Data, Fault> {
    data.count > sizeLimit ? .failure(.tooLarge) : .success(data)
  }

  /// The rule as one line, `match` then `profile`, escaped by `JSONSerialization`.
  static func serialise(match: String, profile: String) -> String {
    func string(_ s: String) -> String {
      let data =
        (try? JSONSerialization.data(
          withJSONObject: [s], options: [.withoutEscapingSlashes])) ?? Data()
      var text = String(decoding: data, as: UTF8.self)
      text.removeFirst()
      text.removeLast()
      return text
    }
    return "{\"match\": \(string(match)), \"profile\": \(string(profile))}"
  }

  private static func lineStart(_ bytes: [UInt8], before offset: Int) -> Int {
    var i = offset
    while i > 0, bytes[i - 1] != 10 { i -= 1 }
    return i
  }

  private static func usesCRLF(_ bytes: [UInt8]) -> Bool {
    guard let nl = bytes.firstIndex(of: 10) else { return false }
    return nl > 0 && bytes[nl - 1] == 13
  }
}
