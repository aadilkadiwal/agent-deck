import Foundation

/// Deletes from the last day, so they can be put back after the Undo banner is gone.
/// Kept in ~/.claude/agent-deck/deleted.json; an entry whose files have left the Trash is dropped.
public struct DeletedItem: Codable, Identifiable, Equatable, Sendable {
    public var id = UUID()
    public let title: String
    public let cwd: String
    public let at: Date
    /// Where each file was and where it is in the Trash.
    public let moved: [[String]]

    public init(title: String, cwd: String, at: Date = Date(), moved: [Leftovers.Moved]) {
        (self.title, self.cwd, self.at) = (title, cwd, at)
        self.moved = moved.map { [$0.from.path, $0.to.path] }
    }

    public var pairs: [Leftovers.Moved] { moved.compactMap { $0.count == 2 ? (URL(fileURLWithPath: $0[0]), URL(fileURLWithPath: $0[1])) : nil } }
    public var stillInTrash: Bool { pairs.contains { FileManager.default.fileExists(atPath: $0.to.path) } }
}

public struct RecentlyDeleted: Sendable {
    let url: URL
    static let keep: TimeInterval = 86400

    public init(paths: ClaudePaths) { url = paths.appDir.appendingPathComponent("deleted.json") }

    public func load() -> [DeletedItem] {
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .secondsSince1970
        let all = (try? Data(contentsOf: url)).flatMap { try? dec.decode([DeletedItem].self, from: $0) } ?? []
        return all.filter { Date().timeIntervalSince($0.at) < Self.keep && $0.stillInTrash }
    }

    public func save(_ items: [DeletedItem]) {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .secondsSince1970
        try? enc.encode(items).write(to: url, options: .atomic)
    }
}
