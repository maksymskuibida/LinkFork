import Foundation

/// A position in the file, 1-based.
struct JSONPosition: Error, Equatable, Sendable {
  var line: Int
  var column: Int
}

/// A JSON value with the position where it starts and the byte offsets where it starts and ends in the
/// file's bytes (the end is exclusive, a byte-order mark counts), which the save of D-26 inserts at (C-18).
struct JSONNode: Equatable, Sendable {
  indirect enum Value: Equatable, Sendable {
    case null
    case bool(Bool)
    case number
    case string(String)
    case array([JSONNode])
    case object([(key: String, keyAt: JSONPosition, value: JSONNode)])

    static func == (lhs: Value, rhs: Value) -> Bool {
      switch (lhs, rhs) {
      case (.null, .null), (.number, .number): return true
      case (.bool(let a), .bool(let b)): return a == b
      case (.string(let a), .string(let b)): return a == b
      case (.array(let a), .array(let b)): return a == b
      case (.object(let a), .object(let b)):
        return a.count == b.count
          && zip(a, b).allSatisfy {
            $0.key == $1.key && $0.keyAt == $1.keyAt && $0.value == $1.value
          }
      default: return false
      }
    }
  }

  var value: Value
  var at: JSONPosition
  var startOffset = 0
  var endOffset = 0
}

/// A small recursive-descent JSON reader that keeps the 1-based line and column of every value and of the
/// first fault (C-3, TH-5). It reports every fault as a position and stops at 64 nested arrays and objects.
enum RulesJSON {
  static let depthLimit = 64

  /// The value of `bytes`, or the position of the first fault.
  static func parse(_ bytes: [UInt8]) -> Result<JSONNode, JSONPosition> {
    if let bad = firstInvalidUTF8(bytes) { return .failure(bad) }
    var reader = Reader(bytes: bytes)
    reader.skipBOM()
    reader.skipSpace()
    let value = reader.value(depth: 1)
    guard case .success(let node) = value else { return value }
    reader.skipSpace()
    if !reader.atEnd { return .failure(reader.position) }
    return .success(node)
  }

  /// Position of the first byte that is not well-formed UTF-8, if any.
  private static func firstInvalidUTF8(_ bytes: [UInt8]) -> JSONPosition? {
    var i = 0
    var pos = JSONPosition(line: 1, column: 1)
    let n = bytes.count
    // A byte-order mark is not counted as a column, as in `Reader.skipBOM`.
    if n >= 3, bytes[0] == 0xEF, bytes[1] == 0xBB, bytes[2] == 0xBF { i = 3 }
    func cont(_ k: Int) -> Bool { k < n && bytes[k] & 0xC0 == 0x80 }
    while i < n {
      let b = bytes[i]
      var len = 1
      var ok = true
      if b < 0x80 {
        len = 1
      } else if b >= 0xC2 && b <= 0xDF {
        len = 2
        ok = cont(i + 1)
      } else if b >= 0xE0 && b <= 0xEF {
        len = 3
        ok = cont(i + 1) && cont(i + 2)
        if ok && b == 0xE0 && bytes[i + 1] < 0xA0 { ok = false }
        if ok && b == 0xED && bytes[i + 1] > 0x9F { ok = false }
      } else if b >= 0xF0 && b <= 0xF4 {
        len = 4
        ok = cont(i + 1) && cont(i + 2) && cont(i + 3)
        if ok && b == 0xF0 && bytes[i + 1] < 0x90 { ok = false }
        if ok && b == 0xF4 && bytes[i + 1] > 0x8F { ok = false }
      } else {
        ok = false
      }
      if !ok { return pos }
      if b == 0x0A {
        pos.line += 1
        pos.column = 1
      } else {
        pos.column += 1
      }
      i += len
    }
    return nil
  }

  private struct Reader {
    let bytes: [UInt8]
    var index = 0
    var position = JSONPosition(line: 1, column: 1)

    init(bytes: [UInt8]) { self.bytes = bytes }

    var atEnd: Bool { index >= bytes.count }
    var peek: UInt8? { index < bytes.count ? bytes[index] : nil }

    mutating func advance() {
      guard index < bytes.count else { return }
      let b = bytes[index]
      index += 1
      if b == 0x0A {
        position.line += 1
        position.column = 1
      } else if b & 0xC0 != 0x80 {
        position.column += 1
      }
    }

    mutating func skipBOM() {
      if bytes.count >= 3, bytes[0] == 0xEF, bytes[1] == 0xBB, bytes[2] == 0xBF {
        index = 3
      }
    }

    mutating func skipSpace() {
      while let b = peek, b == 0x20 || b == 0x09 || b == 0x0A || b == 0x0D { advance() }
    }

    mutating func value(depth: Int) -> Result<JSONNode, JSONPosition> {
      let startIndex = index
      let result = valueBody(depth: depth)
      guard case .success(var node) = result else { return result }
      node.startOffset = startIndex
      node.endOffset = index
      return .success(node)
    }

    mutating func valueBody(depth: Int) -> Result<JSONNode, JSONPosition> {
      let start = position
      guard let b = peek else { return .failure(start) }
      switch b {
      case UInt8(ascii: "["):
        if depth > RulesJSON.depthLimit { return .failure(start) }
        return array(depth: depth, start: start)
      case UInt8(ascii: "{"):
        if depth > RulesJSON.depthLimit { return .failure(start) }
        return object(depth: depth, start: start)
      case UInt8(ascii: "\""):
        switch string() {
        case .success(let text): return .success(JSONNode(value: .string(text), at: start))
        case .failure(let at): return .failure(at)
        }
      case UInt8(ascii: "t"):
        return literal("true", .bool(true), start)
      case UInt8(ascii: "f"):
        return literal("false", .bool(false), start)
      case UInt8(ascii: "n"):
        return literal("null", .null, start)
      default:
        if b == UInt8(ascii: "-") || (b >= 0x30 && b <= 0x39) { return number(start) }
        return .failure(start)
      }
    }

    mutating func literal(_ word: String, _ value: JSONNode.Value, _ start: JSONPosition) -> Result<
      JSONNode, JSONPosition
    > {
      for expected in word.utf8 {
        if peek != expected { return .failure(position) }
        advance()
      }
      return .success(JSONNode(value: value, at: start))
    }

    mutating func digits() -> Bool {
      var any = false
      while let b = peek, b >= 0x30 && b <= 0x39 {
        any = true
        advance()
      }
      return any
    }

    mutating func number(_ start: JSONPosition) -> Result<JSONNode, JSONPosition> {
      if peek == UInt8(ascii: "-") { advance() }
      if peek == 0x30 {
        advance()
      } else if !digits() {
        return .failure(position)
      }
      if peek == UInt8(ascii: ".") {
        advance()
        if !digits() { return .failure(position) }
      }
      if peek == UInt8(ascii: "e") || peek == UInt8(ascii: "E") {
        advance()
        if peek == UInt8(ascii: "+") || peek == UInt8(ascii: "-") { advance() }
        if !digits() { return .failure(position) }
      }
      return .success(JSONNode(value: .number, at: start))
    }

    func hexValue(_ b: UInt8) -> UInt32? {
      switch b {
      case 0x30...0x39: return UInt32(b - 0x30)
      case 0x41...0x46: return UInt32(b - 0x41 + 10)
      case 0x61...0x66: return UInt32(b - 0x61 + 10)
      default: return nil
      }
    }

    mutating func hex4() -> UInt32? {
      var result: UInt32 = 0
      for _ in 0..<4 {
        guard let b = peek, let h = hexValue(b) else { return nil }
        result = result * 16 + h
        advance()
      }
      return result
    }

    mutating func string() -> Result<String, JSONPosition> {
      advance()  // opening quote
      var out: [UInt8] = []
      while true {
        guard let b = peek else { return .failure(position) }
        if b == UInt8(ascii: "\"") {
          advance()
          return .success(String(decoding: out, as: UTF8.self))
        }
        if b < 0x20 { return .failure(position) }
        if b != UInt8(ascii: "\\") {
          out.append(b)
          advance()
          continue
        }
        advance()
        guard let e = peek else { return .failure(position) }
        switch e {
        case UInt8(ascii: "\""), UInt8(ascii: "\\"), UInt8(ascii: "/"):
          out.append(e)
          advance()
        case UInt8(ascii: "b"):
          out.append(0x08)
          advance()
        case UInt8(ascii: "f"):
          out.append(0x0C)
          advance()
        case UInt8(ascii: "n"):
          out.append(0x0A)
          advance()
        case UInt8(ascii: "r"):
          out.append(0x0D)
          advance()
        case UInt8(ascii: "t"):
          out.append(0x09)
          advance()
        case UInt8(ascii: "u"):
          advance()
          guard var code = hex4() else { return .failure(position) }
          if code >= 0xD800 && code <= 0xDBFF,
            index + 1 < bytes.count, bytes[index] == UInt8(ascii: "\\"),
            bytes[index + 1] == UInt8(ascii: "u")
          {
            let save = (index, position)
            advance()
            advance()
            if let low = hex4(), low >= 0xDC00 && low <= 0xDFFF {
              code = 0x10000 + ((code - 0xD800) << 10) + (low - 0xDC00)
            } else {
              index = save.0
              position = save.1
            }
          }
          let scalar = Unicode.Scalar(code) ?? "\u{FFFD}"
          out.append(contentsOf: Array(String(Character(scalar)).utf8))
        default:
          return .failure(position)
        }
      }
    }

    mutating func array(depth: Int, start: JSONPosition) -> Result<JSONNode, JSONPosition> {
      advance()
      var items: [JSONNode] = []
      skipSpace()
      if peek == UInt8(ascii: "]") {
        advance()
        return .success(JSONNode(value: .array(items), at: start))
      }
      while true {
        skipSpace()
        switch value(depth: depth + 1) {
        case .success(let node): items.append(node)
        case .failure(let at): return .failure(at)
        }
        skipSpace()
        if peek == UInt8(ascii: ",") {
          advance()
        } else if peek == UInt8(ascii: "]") {
          advance()
          return .success(JSONNode(value: .array(items), at: start))
        } else {
          return .failure(position)
        }
      }
    }

    mutating func object(depth: Int, start: JSONPosition) -> Result<JSONNode, JSONPosition> {
      advance()
      var members: [(key: String, keyAt: JSONPosition, value: JSONNode)] = []
      skipSpace()
      if peek == UInt8(ascii: "}") {
        advance()
        return .success(JSONNode(value: .object(members), at: start))
      }
      while true {
        skipSpace()
        let keyAt = position
        guard peek == UInt8(ascii: "\"") else { return .failure(position) }
        let key: String
        switch string() {
        case .success(let text): key = text
        case .failure(let at): return .failure(at)
        }
        skipSpace()
        guard peek == UInt8(ascii: ":") else { return .failure(position) }
        advance()
        skipSpace()
        switch value(depth: depth + 1) {
        case .success(let node): members.append((key, keyAt, node))
        case .failure(let at): return .failure(at)
        }
        skipSpace()
        if peek == UInt8(ascii: ",") {
          advance()
        } else if peek == UInt8(ascii: "}") {
          advance()
          return .success(JSONNode(value: .object(members), at: start))
        } else {
          return .failure(position)
        }
      }
    }
  }
}

extension Rules {
  /// The rules in the file's bytes (D-14, R-18): nil is no file; any fault is `.broken` at its position.
  public static func parse(_ bytes: Data?) -> Rules {
    guard let bytes else { return .none }
    let root: JSONNode
    switch RulesJSON.parse([UInt8](bytes)) {
    case .success(let node): root = node
    case .failure(let at): return .broken(line: at.line, column: at.column)
    }
    func broken(_ at: JSONPosition, _ reason: RulesBrokenReason = .other) -> Rules {
      .broken(line: at.line, column: at.column, reason: reason)
    }

    guard case .object(let members) = root.value else { return broken(root.at) }
    guard let listMember = members.first(where: { $0.key == "rules" }) else {
      return broken(root.at)
    }
    guard case .array(let items) = listMember.value.value else {
      return broken(listMember.value.at)
    }

    var rules: [Rule] = []
    rules.reserveCapacity(items.count)
    for item in items {
      guard case .object(let fields) = item.value else { return broken(item.at) }
      func field(_ name: String) -> JSONNode? { fields.first(where: { $0.key == name })?.value }

      let matchField = field("match")
      let hostField = field("host")
      guard (matchField == nil) != (hostField == nil), let patternField = matchField ?? hostField
      else { return broken(item.at) }
      guard case .string(let source) = patternField.value else { return broken(patternField.at) }
      let parsed =
        matchField != nil ? RulePattern.parse(match: source) : RulePattern.parse(host: source)
      let pattern: RulePattern
      switch parsed {
      case .success(let value): pattern = value
      case .failure(let reason): return broken(patternField.at, reason)
      }

      if let kind = field("kind") {
        guard case .string(let text) = kind.value, text == "equals" else { return broken(kind.at) }
      }

      guard let profileField = field("profile"),
        case .string(let profile) = profileField.value, !profile.isEmpty
      else { return broken(field("profile")?.at ?? item.at) }
      rules.append(
        Rule(
          pattern: pattern, source: source, profile: profile, line: item.at.line,
          column: item.at.column))
    }
    return .rules(rules)
  }
}
