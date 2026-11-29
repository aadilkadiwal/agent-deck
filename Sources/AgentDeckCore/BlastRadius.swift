import Foundation

/// "What will this do?" for a risky command, worked out on this Mac without running it: how much a delete
/// would remove and whether git could bring it back, or what a hard reset or clean would throw away.
public enum BlastRadius {
    public static func explain(_ command: String, cwd: String) -> String? {
        for segment in segments(command) {
            let words = tokens(segment)
            guard let i = words.firstIndex(where: { ($0 as NSString).lastPathComponent == "rm" }) else {
                if let git = gitEffect(words, cwd: cwd) { return git }
                continue
            }
            let args = Array(words[(i + 1)...])
            guard args.contains(where: { $0.hasPrefix("-") && !$0.hasPrefix("--") && $0.contains(where: { $0 == "r" || $0 == "R" }) || $0 == "--recursive" })
            else { continue }
            return deletes(args.filter { !$0.hasPrefix("-") }, cwd: cwd)
        }
        return nil
    }

    static func deletes(_ targets: [String], cwd: String) -> String? {
        let paths = targets.flatMap { expand($0, cwd: cwd) }
        guard !paths.isEmpty else { return nil }
        let root = normalized(cwd)
        let outside = paths.filter { $0 != root && !$0.hasPrefix(root + "/") }
        let existing = paths.filter { FileManager.default.fileExists(atPath: $0) }
        if existing.isEmpty { return "Nothing there yet, so it deletes nothing right now." }
        var files = 0, bytes: Int64 = 0, capped = false
        for p in existing { count(p, &files, &bytes, &capped) }
        let amount = "\(capped ? "over " : "")\(files.formatted()) \(files == 1 ? "file" : "files") (\(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)))"
        var parts = ["Deletes \(amount)" + (outside.isEmpty ? " inside this project." : ".")]
        if !outside.isEmpty {
            parts.append("Outside this project: \(outside.prefix(3).map(short).joined(separator: ", ")).")
        }
        let tracked = existing.reduce(0) { $0 + trackedFiles($1, cwd: cwd) }
        parts.append(tracked == 0 ? "None are tracked by git, so git can't bring them back."
                     : "\(tracked.formatted()) \(tracked == 1 ? "is" : "are") tracked by git, so git can bring \(tracked == 1 ? "it" : "those") back.")
        return parts.joined(separator: " ")
    }

    private static func gitEffect(_ w: [String], cwd: String) -> String? {
        guard let g = w.firstIndex(of: "git"), g + 1 < w.count else { return nil }
        let sub = w[g + 1], rest = Array(w[(g + 2)...])
        if sub == "reset", rest.contains("--hard") {
            let n = changedFiles(cwd)
            return n == 0 ? "No uncommitted changes, so it only moves the branch." : "Throws away uncommitted changes to \(n.formatted()) \(n == 1 ? "file" : "files"). Git can't bring them back."
        }
        if sub == "clean", rest.contains(where: { $0.hasPrefix("-") && $0.contains("f") }) {
            let dirs = rest.contains { $0.hasPrefix("-") && $0.contains("d") }
            let n = git(["clean", dirs ? "-nd" : "-n"], cwd: cwd)?.split(separator: "\n").count ?? 0
            return n == 0 ? "No untracked files, so it deletes nothing right now." : "Deletes \(n.formatted()) untracked \(n == 1 ? "file" : "items"). Git can't bring them back."
        }
        if (sub == "checkout" || sub == "restore"), rest.last == "." {
            let n = changedFiles(cwd)
            return n == 0 ? "No uncommitted changes to lose." : "Throws away uncommitted changes to \(n.formatted()) \(n == 1 ? "file" : "files")."
        }
        return nil
    }

    private static func changedFiles(_ cwd: String) -> Int {
        (git(["status", "--porcelain", "--untracked-files=no"], cwd: cwd) ?? "").split(separator: "\n").count
    }

    // ponytail: stops counting at 200,000 files so a huge node_modules can't stall the card; says "over" past that.
    private static func count(_ path: String, _ files: inout Int, _ bytes: inout Int64, _ capped: inout Bool) {
        var isDir: ObjCBool = false
        FileManager.default.fileExists(atPath: path, isDirectory: &isDir)
        guard isDir.boolValue else {
            files += 1
            bytes += Int64((try? FileManager.default.attributesOfItem(atPath: path)[.size] as? NSNumber)?.int64Value ?? 0)
            return
        }
        let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey]
        guard let e = FileManager.default.enumerator(at: URL(fileURLWithPath: path), includingPropertiesForKeys: keys) else { return }
        for case let url as URL in e {
            guard let v = try? url.resourceValues(forKeys: Set(keys)), v.isRegularFile == true else { continue }
            files += 1
            bytes += Int64(v.fileSize ?? 0)
            if files >= 200_000 { capped = true; return }
        }
    }

    private static func trackedFiles(_ path: String, cwd: String) -> Int {
        (git(["ls-files", "--", path], cwd: cwd) ?? "").split(separator: "\n").count
    }

    private static func git(_ args: [String], cwd: String) -> String? {
        guard let r = try? Subprocess.run(URL(fileURLWithPath: "/usr/bin/git"), ["-C", cwd] + args, timeout: 5), r.status == 0, !r.timedOut else { return nil }
        return String(decoding: r.output, as: UTF8.self)
    }

    /// `~`, relative paths and globs, the way the shell would see them. Variables are left alone (unknown).
    static func expand(_ word: String, cwd: String) -> [String] {
        guard !word.contains("$") else { return [] }
        var w = word
        if w == "~" || w.hasPrefix("~/") { w = FileManager.default.homeDirectoryForCurrentUser.path + w.dropFirst() }
        if !w.hasPrefix("/") { w = (cwd as NSString).appendingPathComponent(w) }
        guard w.contains(where: { "*?[".contains($0) }) else { return [normalized(w)] }
        var g = glob_t()
        defer { globfree(&g) }
        guard glob(w, 0, nil, &g) == 0 else { return [] }
        return (0..<Int(g.gl_matchc)).compactMap { g.gl_pathv[$0].map { normalized(String(cString: $0)) } }
    }

    /// standardizingPath drops "/private" from /private/tmp only when the path exists, so do it always.
    static func normalized(_ p: String) -> String {
        let s = (p as NSString).standardizingPath
        return s.hasPrefix("/private/tmp/") || s.hasPrefix("/private/var/") ? String(s.dropFirst(8)) : s
    }

    private static func short(_ p: String) -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return p == home ? "~" : p.hasPrefix(home + "/") ? "~" + p.dropFirst(home.count) : p
    }

    static func segments(_ command: String) -> [String] {
        command.components(separatedBy: CharacterSet(charactersIn: ";&|\n")).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    static func tokens(_ s: String) -> [String] {
        var out: [String] = [], cur = "", quote: Character?
        for c in s {
            if let q = quote { if c == q { quote = nil } else { cur.append(c) } }
            else if c == "'" || c == "\"" { quote = c }
            else if c == " " || c == "\t" { if !cur.isEmpty { out.append(cur); cur = "" } }
            else { cur.append(c) }
        }
        if !cur.isEmpty { out.append(cur) }
        return out
    }
}
