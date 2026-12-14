import Foundation

/// The user's keep list: apps "quit all background apps" never touches.
/// Stored as JSON so the CLI and the menu-bar app share it.
public struct KeepList: Sendable {
    public let fileURL: URL

    public static var defaultURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Lingerless/keep-list.json")
    }

    public init(fileURL: URL = KeepList.defaultURL) {
        self.fileURL = fileURL
    }

    public func load() -> [String] {
        guard let data = try? Data(contentsOf: fileURL),
              let items = try? JSONDecoder().decode([String].self, from: data) else { return [] }
        return items
    }

    public func save(_ items: [String]) throws {
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        var seen = Set<String>()
        let unique = items.filter { seen.insert($0.lowercased()).inserted }
        let data = try JSONEncoder().encode(unique.sorted { $0.lowercased() < $1.lowercased() })
        try data.write(to: fileURL, options: .atomic)
    }

    @discardableResult
    public func add(_ item: String) throws -> [String] {
        var items = load()
        if !items.contains(where: { $0.caseInsensitiveCompare(item) == .orderedSame }) { items.append(item) }
        try save(items)
        return load()
    }

    @discardableResult
    public func remove(_ item: String) throws -> [String] {
        try save(load().filter { $0.caseInsensitiveCompare(item) != .orderedSame })
        return load()
    }

    /// True if the snapshot's bundle id or name is in `keep` (already lowercased).
    public static func matches(_ s: ProcessSnapshot, keep: Set<String>) -> Bool {
        if let id = s.bundleID?.lowercased(), keep.contains(id) { return true }
        return keep.contains(s.name.lowercased())
    }
}
