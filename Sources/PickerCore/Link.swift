import Foundation

/// A link the app accepts: a plain http or https string, or an opened file (C-4, D-12).
/// The exact string received is the only thing passed on (R-3); everything else is for display and rule matching.
public struct Link: Equatable {
    /// The exact string passed on to Chrome, byte for byte.
    public let exactString: String
    /// The host shown in the header; for a file link, the file name. Empty when there is none.
    public let headerHost: String
    /// The header's second line: the rest of the link, or the folder of a file.
    public let headerDetail: String
    /// The file's name for a file link, otherwise nil.
    public let fileName: String?
    /// The host as written, present only when it may match a rule (D-14).
    public let ruleHost: String?
    /// The path as written, present only with a rule host; `/` when empty; nil when any segment is a dot segment (D-24, TH-3).
    public let rulePath: String?

    public init?(urlString: String) {
        let lower = urlString.lowercased()
        guard lower.hasPrefix("http:") || lower.hasPrefix("https:") else { return nil }
        guard !Link.holdsRefusedScalar(urlString, refusingSpecials: true) else { return nil }
        self.exactString = urlString
        self.fileName = nil
        guard let parts = URLComponents(string: urlString) else {
            self.headerHost = ""
            self.headerDetail = urlString
            self.ruleHost = nil
            self.rulePath = nil
            return
        }
        let written = parts.percentEncodedHost
        var shown = parts.host ?? ""
        if Link.holdsRefusedScalar(shown, refusingSpecials: true) {
            shown = written ?? ""
        }
        self.headerHost = shown
        if shown.isEmpty {
            self.headerDetail = urlString
        } else {
            var rest = parts.percentEncodedPath
            if let q = parts.percentEncodedQuery { rest += "?" + q }
            if let f = parts.percentEncodedFragment { rest += "#" + f }
            self.headerDetail = rest
        }
        if parts.user == nil, parts.password == nil, !Link.authorityHoldsAt(urlString),
           let w = written, !w.isEmpty, w.unicodeScalars.allSatisfy(Link.isRuleScalar) {
            self.ruleHost = w
            let path = parts.percentEncodedPath
            self.rulePath = Link.holdsDotSegment(path) ? nil : (path.isEmpty ? "/" : path)
        } else {
            self.ruleHost = nil
            self.rulePath = nil
        }
    }

    public init(filePath: String) {
        let url = URL(fileURLWithPath: filePath)
        self.exactString = url.absoluteString
        self.fileName = url.lastPathComponent
        self.headerHost = url.lastPathComponent
        self.headerDetail = url.deletingLastPathComponent().path
        self.ruleHost = nil
        self.rulePath = nil
    }

    private static func holdsDotSegment(_ path: String) -> Bool {
        path.split(separator: "/", omittingEmptySubsequences: false).contains { segment in
            let s = segment.lowercased().replacingOccurrences(of: "%2e", with: ".")
            return s == "." || s == ".."
        }
    }

    /// True when the text between `//` and the first `/`, `?` or `#` holds an `@`.
    private static func authorityHoldsAt(_ string: String) -> Bool {
        guard let r = string.range(of: "//") else { return false }
        let rest = string[r.upperBound...]
        let end = rest.firstIndex(where: { $0 == "/" || $0 == "?" || $0 == "#" }) ?? rest.endIndex
        return rest[..<end].contains("@")
    }

    private static func isRuleScalar(_ s: Unicode.Scalar) -> Bool {
        switch s.value {
        case 0x30...0x39, 0x41...0x5A, 0x61...0x7A, 0x2D, 0x2E: return true
        default: return false
        }
    }

    private static func holdsRefusedScalar(_ string: String, refusingSpecials: Bool) -> Bool {
        for s in string.unicodeScalars {
            if refusingSpecials, s == " " || s == "\\" { return true }
            switch s.properties.generalCategory {
            case .control, .format, .lineSeparator, .paragraphSeparator, .spaceSeparator:
                return true
            default:
                continue
            }
        }
        return false
    }
}
