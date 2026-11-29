import AppKit
import Foundation

/// The iTerm tab or tmux pane a running session lives in, found by its tty. Lets Agent Deck type a command
/// into that exact session, the same as if you typed it, and read what's on screen.
public struct SessionWindow: Sendable {
    public static let itermBundleId = "com.googlecode.iterm2"
    public let tty: String  // e.g. /dev/ttys012
    /// Set for a session inside tmux (any terminal): typed with `send-keys`, read with `capture-pane`.
    public var pane: String?

    public init(tty: String, pane: String? = nil) { (self.tty, self.pane) = (tty, pane) }

    public enum Failure: LocalizedError, Equatable {
        case unsupportedHost, notFound, notAllowed, script(String)
        public var errorDescription: String? {
            switch self {
            case .unsupportedHost:
                return "This session isn't in iTerm or tmux, so Agent Deck can't type into it. Type the command there yourself."
            case .notFound: return "Couldn't find this session's window."
            case .notAllowed:
                return "Agent Deck isn't allowed to control iTerm. Turn it on in System Settings → Privacy & Security → Automation."
            case .script(let msg): return msg
            }
        }
    }

    @MainActor
    public static func find(pid: Int32) throws -> SessionWindow {
        guard let tty = tty(of: pid) else { throw Failure.notFound }
        if let pane = Tmux.pane(tty: tty) { return SessionWindow(tty: tty, pane: pane) }
        guard ClaudeCLI.owningApp(pid: pid)?.bundleIdentifier == itermBundleId else { throw Failure.unsupportedHost }
        return SessionWindow(tty: tty)
    }

    static func tty(of pid: Int32) -> String? {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&mib, UInt32(mib.count), &info, &size, nil, 0) == 0, size > 0 else { return nil }
        let dev = info.kp_eproc.e_tdev
        guard dev != -1, dev != 0, let name = devname(dev, S_IFCHR) else { return nil }
        return "/dev/" + String(cString: name)
    }

    @MainActor public func type(_ text: String, enter: Bool = true) throws {
        if let pane {
            if !text.isEmpty { try Tmux.keys(pane, ["-l", "--", text]) }
            if enter { try Tmux.keys(pane, ["Enter"]) }
            return
        }
        try run(match: "tell s to write text \"\(esc(text))\" newline \(enter ? "YES" : "NO")")
    }

    @MainActor public func erase(_ count: Int) throws {
        guard count > 0 else { return }
        if let pane { try Tmux.keys(pane, Array(repeating: "BSpace", count: count)); return }
        try run(match: "tell s to write text (\(Array(repeating: "(ASCII character 127)", count: count).joined(separator: " & "))) newline NO")
    }

    /// Up arrow `count` times, then Return: picks a menu item above the default one.
    @MainActor public func chooseAbove(_ count: Int) throws {
        if let pane {
            try Tmux.keys(pane, Array(repeating: "Up", count: count))
            Thread.sleep(forTimeInterval: 0.4)
            try Tmux.keys(pane, ["Enter"])
            return
        }
        let ups = Array(repeating: "esc & \"[A\"", count: count).joined(separator: " & ")
        try run(match: """
        set esc to ASCII character 27
        tell s to write text (\(ups)) newline NO
        delay 0.4
        tell s to write text "" newline YES
        """)
    }

    @MainActor public func screen() throws -> String {
        if let pane { return try Tmux.capture(pane) }
        return try run(match: "return contents of s")
    }

    @MainActor public func focus() throws { try run(match: "activate\ntell w to select\ntell t to select\ntell s to select") }

    /// Text on the prompt line (`❯ text`). nil if no prompt is visible. May be a grey suggestion.
    public static func draft(in screen: String) -> String? {
        guard let line = screen.split(separator: "\n").last(where: { $0.trimmingCharacters(in: .whitespaces).hasPrefix("❯") }) else { return nil }
        return line.trimmingCharacters(in: .whitespaces).dropFirst().trimmingCharacters(in: .whitespaces)
    }

    /// Everything in the prompt box, without spaces, so text that wrapped onto more lines still
    /// compares equal to what was typed. The box ends at its bottom border line.
    public static func typed(in screen: String) -> String? {
        let lines = screen.split(separator: "\n", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
        guard let start = lines.lastIndex(where: { $0.hasPrefix("❯") }) else { return nil }
        let box = lines[start...].prefix { !$0.hasPrefix("─") }
        return String(box.joined().dropFirst().filter { !$0.isWhitespace })
    }

    @discardableResult
    @MainActor private func run(match body: String) throws -> String {
        let source = """
        tell application "iTerm"
            repeat with w in windows
                repeat with t in tabs of w
                    repeat with s in sessions of t
                        if tty of s is "\(esc(tty))" then
                            \(body)
                            return "ok"
                        end if
                    end repeat
                end repeat
            end repeat
        end tell
        return "__notfound__"
        """
        var error: NSDictionary?
        let result = NSAppleScript(source: source)?.executeAndReturnError(&error)
        if let error {
            if (error[NSAppleScript.errorNumber] as? Int) == -1743 { throw Failure.notAllowed }
            if (error[NSAppleScript.errorNumber] as? Int) == -1712 {
                throw Failure.script("iTerm didn't answer. If macOS is asking whether Agent Deck may control iTerm, click Allow, then try again.")
            }
            throw Failure.script(error[NSAppleScript.errorMessage] as? String ?? "AppleScript failed")
        }
        let out = result?.stringValue ?? ""
        if out == "__notfound__" { throw Failure.notFound }
        return out
    }

    private func esc(_ s: String) -> String { ClaudeCLI.appleScriptEscape(s) }
}

/// tmux, found where Homebrew and MacPorts put it (GUI apps get a bare PATH).
public enum Tmux {
    public static var installed: Bool { exe != nil }
    static var exe: String? { ["/opt/homebrew/bin/tmux", "/usr/local/bin/tmux", "/opt/local/bin/tmux", "/usr/bin/tmux"].first(where: FileManager.default.isExecutableFile(atPath:)) }

    static func run(_ args: [String]) -> String? {
        guard let exe, let r = try? Subprocess.run(URL(fileURLWithPath: exe), args, timeout: 3), !r.timedOut, r.status == 0 else { return nil }
        return String(decoding: r.output, as: UTF8.self)
    }

    /// The pane whose tty is this one, as tmux's id ("%3").
    static func pane(tty: String) -> String? {
        let rows = (run(["list-panes", "-a", "-F", "#{pane_tty} #{pane_id}"]) ?? "").split(separator: "\n")
        let hit = rows.map { $0.split(separator: " ") }.first { $0.count == 2 && $0[0] == tty }
        return hit.map { String($0[1]) }
    }

    static func keys(_ pane: String, _ keys: [String]) throws {
        guard run(["send-keys", "-t", pane] + keys) != nil else { throw SessionWindow.Failure.script("tmux didn't take the keys. Is the pane still open?") }
    }

    static func capture(_ pane: String) throws -> String {
        guard let out = run(["capture-pane", "-p", "-t", pane]) else { throw SessionWindow.Failure.notFound }
        return out
    }
}

/// Whether macOS lets Agent Deck control an app with Apple Events (Privacy & Security → Automation), without asking.
public enum Automation {
    /// nil when the app isn't running or macOS hasn't asked yet.
    public static func allowed(_ bundleId: String) -> Bool? {
        var target = AEAddressDesc()
        guard AECreateDesc(DescType(typeApplicationBundleID), bundleId, bundleId.utf8.count, &target) == noErr else { return nil }
        defer { AEDisposeDesc(&target) }
        switch AEDeterminePermissionToAutomateTarget(&target, AEEventClass(typeWildCard), AEEventID(typeWildCard), false) {
        case noErr: return true
        case OSStatus(errAEEventNotPermitted): return false
        default: return nil
        }
    }
}
