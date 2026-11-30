import Foundation

/// A new session waiting for the usage limit to reset. Kept in UserDefaults so a restart doesn't lose it.
public struct QueuedStart: Codable, Equatable, Identifiable, Sendable {
    public var id = UUID()
    public let folder: String
    public let name: String
    public let prompt: String
    public let worktree: Bool
    public let phone: Bool
    public let at: Date
    /// Holds off idle sleep until it has started, or a sleeping Mac would miss the reset.
    public let keepAwake: Bool

    public init(folder: String, name: String, prompt: String, worktree: Bool, phone: Bool, at: Date, keepAwake: Bool) {
        (self.folder, self.name, self.prompt, self.worktree, self.phone, self.at, self.keepAwake) = (folder, name, prompt, worktree, phone, at, keepAwake)
    }

    static let key = "queuedStarts"

    public static func load() -> [QueuedStart] {
        (UserDefaults.standard.data(forKey: key)).flatMap { try? JSONDecoder().decode([QueuedStart].self, from: $0) } ?? []
    }

    public static func save(_ all: [QueuedStart]) {
        UserDefaults.standard.set(try? JSONEncoder().encode(all), forKey: key)
    }
}
