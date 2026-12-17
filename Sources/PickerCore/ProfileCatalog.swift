import Foundation

public struct Profile: Equatable, Sendable {
    public var directory: String
    public var name: String
    public var colorARGB: UInt32?
    public var pictureFileName: String?

    public init(directory: String, name: String, colorARGB: UInt32?, pictureFileName: String?) {
        self.directory = directory
        self.name = name
        self.colorARGB = colorARGB
        self.pictureFileName = pictureFileName
    }
}

/// Why Local State could not be read: macOS denied access (EPERM, D-25), or anything else (C-6 classifies).
public enum LocalStateReadError: Error, Equatable, Sendable {
    case denied
    case other
}

/// C-2: the profiles of Chrome's Local State, or unreadable, or denied. No I/O.
public enum ProfileCatalog: Equatable, Sendable {
    case profiles([Profile])
    case unreadable
    case denied

    public static func parse(_ result: Result<Data, LocalStateReadError>) -> ProfileCatalog {
        if case .failure(.denied) = result { return .denied }
        guard case .success(let data) = result,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let profile = root["profile"] as? [String: Any],
              let cache = profile["info_cache"] as? [String: Any]
        else { return .unreadable }

        var found: [Profile] = []
        for (directory, value) in cache {
            let entry = value as? [String: Any] ?? [:]
            let name = (entry["name"] as? String) ?? directory
            var picture: String?
            if let file = entry["gaia_picture_file_name"] as? String, !file.isEmpty, !file.contains("/") {
                picture = file
            }
            found.append(Profile(directory: directory, name: name,
                                 colorARGB: ProfileColor.argb(in: entry), pictureFileName: picture))
        }

        var ordered: [Profile] = []
        var used = Set<String>()
        if let order = profile["profiles_order"] as? [Any] {
            for case let dir as String in order {
                if !used.contains(dir), let p = found.first(where: { $0.directory == dir }) {
                    ordered.append(p)
                    used.insert(dir)
                }
            }
        }
        let rest = found.filter { !used.contains($0.directory) }.sorted {
            let c = $0.name.caseInsensitiveCompare($1.name)
            return c == .orderedSame ? $0.directory < $1.directory : c == .orderedAscending
        }
        return .profiles(ordered + rest)
    }

    /// The profile with this directory, when the catalog holds profiles.
    public func profile(directory: String) -> Profile? {
        guard case .profiles(let list) = self else { return nil }
        return list.first { $0.directory == directory }
    }

    /// The profiles whose display name is exactly this name.
    public func profiles(named name: String) -> [Profile] {
        guard case .profiles(let list) = self else { return [] }
        return list.filter { $0.name == name }
    }
}
