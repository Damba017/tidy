import Foundation

/// Append-only record of every removal, one tab-separated line each:
/// `time  moved|failed  size  original path  where it went (or the error)  sudo=yes|no`.
/// Items moved with sudo have no Finder "Put Back", so this is how to find where they came from.
/// A privacy reset gets a line too: `time  reset  -  the app  privacy permissions: tccutil reset All <id>  sudo=no`.
/// And so does every launchd job stopped before its plist goes, whatever launchctl answered:
/// `time  bootout  -  the plist  launchctl bootout gui/<uid>: exit <status>[: its message]  sudo=no`
/// (a daemon: `sudo -n /bin/launchctl bootout system: exit <status>  sudo=yes`; its message went to the terminal).
package struct Log: Sendable {
    package let path: String
    package static let standard = Log(path: Paths.logFile)

    package init(path: String) {
        self.path = path
    }

    func moved(_ original: String, size: Int64, to destination: String, sudo: Bool) throws {
        try append(["moved", Size.format(size), original, destination, "sudo=\(sudo ? "yes" : "no")"])
    }

    func failed(_ original: String, error: String, sudo: Bool) throws {
        try append(["failed", "-", original, error, "sudo=\(sudo ? "yes" : "no")"])
    }

    /// The app's privacy permissions were reset (revoked): `what` says how.
    func reset(_ app: String, _ what: String) throws {
        try append(["reset", "-", app, what, "sudo=no"])
    }

    /// The launchd job of `plist` was booted out: `what` is the command and how it went, as launchctl said it.
    /// Never "failed": a job that wasn't loaded fails too, and that's no failure of the removal.
    func bootout(_ plist: String, _ what: String, sudo: Bool) throws {
        try append(["bootout", "-", plist, what, "sudo=\(sudo ? "yes" : "no")"])
    }

    private func append(_ fields: [String]) throws {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss Z"
        let line = ([formatter.string(from: Date())] + fields.map(Self.escape)).joined(separator: "\t") + "\n"
        try FileManager.default.createDirectory(atPath: Paths.parent(path), withIntermediateDirectories: true)
        guard let file = fopen(path, "a") else {
            throw TidyError("can't open the log \(Paths.display(path)): \(String(cString: strerror(errno)))")
        }
        defer { fclose(file) }
        fputs(line, file)
    }

    /// A tab or newline in a path would break its line apart: they're written as \t and \n (and \ as \\).
    static func escape(_ field: String) -> String {
        field.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\t", with: "\\t")
            .replacingOccurrences(of: "\n", with: "\\n")
            .replacingOccurrences(of: "\r", with: "\\r")
    }
}
