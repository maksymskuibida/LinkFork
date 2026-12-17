import Foundation

/// The single-instance message Chrome's own launcher sends to a running Chrome (D-40, C-22, TH-15).
/// A pure value: no I/O, no system call (D-6).
public enum SingletonMessage {
    /// The largest message built, below Chrome's 32 KB limit.
    public static let maxBytes = 32_000

    /// `START`, NUL, the folder, NUL, the program, then NUL and each argument, in UTF-8 with no NUL at the end.
    /// Nil for an empty argument list, for U+0000 in any string (it would split into more arguments, TH-15),
    /// and for a result over `maxBytes`.
    public static func encode(program: String, currentDirectory: String, arguments: [String]) -> Data? {
        guard !arguments.isEmpty else { return nil }
        let parts = [currentDirectory, program] + arguments
        for part in parts where part.unicodeScalars.contains(where: { $0.value == 0 }) {
            return nil
        }
        var bytes = Data("START".utf8)
        for part in parts {
            bytes.append(0)
            bytes.append(contentsOf: Array(part.utf8))
        }
        return bytes.count > maxBytes ? nil : bytes
    }

    /// True only when the reply starts with the three bytes `ACK`.
    public static func isAcknowledgement(_ reply: Data) -> Bool {
        reply.starts(with: Array("ACK".utf8))
    }
}
