import Foundation

/// The download Homebrew keeps of a cask after it's uninstalled: brew stores it as
/// ~/Library/Caches/Homebrew/downloads/<hash>--<file>, with a link to it in ~/Library/Caches/Homebrew/Cask/
/// named <token>--<version>.<extension> (seen with Vivaldi, 2026-12-16; in Homebrew's own code:
/// `symlink_location` in abstract_file_download_strategy.rb). A plain `brew cleanup` keeps it until there's
/// a newer version or it's 120 days old. Only casks (bottles of formulae are laid out alike, but not checked
/// on a real one yet) and only brew's default cache folder. Reads only.
public enum BrewDownload {
    static func folder(home: String) -> String { home + "/Library/Caches/Homebrew" }

    /// The cask `token`'s links in Cask/ and the files in downloads/ they point to; only what exists. A link
    /// pointing anywhere but straight into downloads/, or to a file another cask's link points to as well,
    /// keeps its file out of the list.
    public static func cask(_ token: String, home: String = Paths.home) -> [String] {
        let token = token.lowercased()
        guard !token.isEmpty, !token.contains("/") else { return [] }
        let cask = folder(home: home) + "/Cask"
        let downloads = folder(home: home) + "/downloads"
        var own: [(link: String, file: String?)] = []
        var theirs = Set<String>()
        for entry in AppFinder.contents(of: cask) {
            let link = cask + "/" + entry
            guard let target = linkTarget(link) else { continue }
            let file = Paths.parent(target) == downloads && isFile(target) ? target : nil
            if owner(of: entry) == token {
                own.append((link, file))
            } else if let file {
                theirs.insert(file)
            }
        }
        return own.flatMap { link, file in [link] + [file].compactMap { $0 }.filter { !theirs.contains($0) } }
    }

    /// The cask a link in Cask/ belongs to: "vivaldi" for "vivaldi--8.3.4191.57.tar.xz"; nil without "--".
    static func owner(of entry: String) -> String? {
        guard let range = entry.range(of: "--"), range.lowerBound != entry.startIndex else { return nil }
        return entry[..<range.lowerBound].lowercased()
    }

    /// Where the symbolic link `path` points, as a full path with `.` and `..` worked out (without following
    /// any other link); nil when `path` isn't a symbolic link.
    static func linkTarget(_ path: String) -> String? {
        var st = stat()
        guard lstat(path, &st) == 0, st.st_mode & S_IFMT == S_IFLNK,
              let destination = try? FileManager.default.destinationOfSymbolicLink(atPath: path) else { return nil }
        let full = destination.hasPrefix("/") ? destination : Paths.parent(path) + "/" + destination
        var parts: [Substring] = []
        for part in full.split(separator: "/") {
            switch part {
            case ".": continue
            case "..": _ = parts.popLast()
            default: parts.append(part)
            }
        }
        return "/" + parts.joined(separator: "/")
    }

    /// True for a regular file (not a folder, not a link).
    static func isFile(_ path: String) -> Bool {
        var st = stat()
        return lstat(path, &st) == 0 && st.st_mode & S_IFMT == S_IFREG
    }
}
