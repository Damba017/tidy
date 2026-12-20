import Foundation

/// The downloads Homebrew keeps in its cache after an uninstall. Brew stores each one as
/// ~/Library/Caches/Homebrew/downloads/<hash>--<file>, with a link to it named <name>--<version><extension>
/// (Homebrew's `symlink_location` in abstract_file_download_strategy.rb):
/// - a cask's in Cask/: `vivaldi--8.3.4191.57.tar.xz` (seen with Vivaldi, 2026-12-16);
/// - a formula's bottle and its manifest in the cache folder itself: `fastfetch--2.73.0` →
///   `downloads/<hash>--fastfetch--2.73.0.arm64_golden_gate.bottle.tar.gz` and `fastfetch_bottle_manifest--2.73.0` →
///   `downloads/<hash>--fastfetch-2.73.0.bottle_manifest.json` (seen after his `brew upgrade`, 2026-12-18; a bottle that
///   was rebuilt ends in `.bottle.1.tar.gz`, from Homebrew's bottle.rb, not seen on a real one).
/// A plain `brew cleanup` keeps them until there's a newer version or they're 120 days old. Only brew's default
/// cache folder. Reads only.
package enum BrewDownload {
    static func folder(home: String) -> String { home + "/Library/Caches/Homebrew" }

    /// The cask `token`'s links in Cask/ and the files in downloads/ they point to; only what exists. A link
    /// pointing anywhere but straight into downloads/, or to a file another link points to as well (another
    /// cask's, or a formula's in the cache folder), keeps its file out of the list.
    package static func cask(_ token: String, home: String = Paths.home) -> [String] {
        let token = token.lowercased()
        guard !token.isEmpty, !token.contains("/") else { return [] }
        let downloads = folder(home: home) + "/downloads"
        var own: [(link: String, file: String?)] = []
        var theirs = Set<FileID>()
        for (entry, link, target) in links(in: folder(home: home) + "/Cask") {
            if owner(of: entry) == token {
                own.append((link, Paths.parent(target) == downloads && isFile(target) ? target : nil))
            } else if let id = FileID(target) {
                theirs.insert(id)
            }
        }
        links(in: folder(home: home)).compactMap { FileID($0.target) }.forEach { theirs.insert($0) }
        return own.flatMap { link, file in [link] + [file].compactMap { $0 }.filter { FileID($0).map(theirs.contains) != true } }
    }

    /// The formula `name`'s links in the cache folder itself, every version, with the files they point to: the
    /// bottle `<name>--<version>` and its manifest `<name>_bottle_manifest--<version>`. A link counts only when it
    /// points straight into downloads/ to a regular file named after the same name and version (see `isBottle`):
    /// any other link (a source download, a `--git` checkout, one pointing elsewhere) stays, with its file. A file
    /// another link points to as well (in the cache folder or in Cask/) stays too; its link alone is offered.
    package static func formula(_ name: String, home: String = Paths.home) -> [String] {
        let name = name.lowercased()
        guard !name.isEmpty, !name.contains("/") else { return [] }
        let downloads = folder(home: home) + "/downloads"
        var own: [(link: String, file: String)] = []
        var theirs = Set<FileID>()
        for (entry, link, target) in links(in: folder(home: home)) {
            if Paths.parent(target) == downloads, isFile(target),
               isBottle(entry, file: (target as NSString).lastPathComponent, of: name) {
                own.append((link, target))
            } else if let id = FileID(target) {
                theirs.insert(id)
            }
        }
        links(in: folder(home: home) + "/Cask").compactMap { FileID($0.target) }.forEach { theirs.insert($0) }
        return own.flatMap { link, file in [link] + (FileID(file).map(theirs.contains) == true ? [] : [file]) }
    }

    /// True when the link `entry` in the cache folder, pointing to `file` in downloads/, is a bottle or a bottle
    /// manifest of formula `name` (lower case): `<name>--<version>` → `<64 hex>--<name>--<version>.<tag>.bottle.tar.gz`
    /// (or `.bottle.<rebuild>.tar.gz`), `<name>_bottle_manifest--<version>` → `<64 hex>--<name>-<version>.bottle_manifest.json`.
    static func isBottle(_ entry: String, file: String, of name: String) -> Bool {
        guard let linkSeparator = entry.range(of: "--"), let fileSeparator = file.range(of: "--") else { return false }
        let owner = entry[..<linkSeparator.lowerBound], version = entry[linkSeparator.upperBound...]
        let hash = file[..<fileSeparator.lowerBound], rest = file[fileSeparator.upperBound...]
        guard !version.isEmpty, hash.count == 64, hash.allSatisfy({ "0123456789abcdef".contains($0) }) else { return false }
        if owner == name + "_bottle_manifest" {
            return rest == "\(name)-\(version).bottle_manifest.json"
        }
        let start = "\(name)--\(version)."
        guard owner == name, rest.hasPrefix(start) else { return false }
        // What's left: "<tag>.bottle.tar.gz" or "<tag>.bottle.<rebuild>.tar.gz"; a tag is like arm64_golden_gate or all.
        let parts = rest.dropFirst(start.count).split(separator: ".", omittingEmptySubsequences: false)
        guard let tag = parts.first, tag.first?.isLetter == true,
              tag.allSatisfy({ $0.isASCII && ($0.isLowercase || $0.isNumber || $0 == "_") }) else { return false }
        switch parts.count {
        case 4: return Array(parts[1...]) == ["bottle", "tar", "gz"]
        case 5: return parts[1] == "bottle" && !parts[2].isEmpty && parts[2].allSatisfy { $0.isASCII && $0.isNumber }
            && Array(parts[3...]) == ["tar", "gz"]
        default: return false
        }
    }

    /// The package a link in Cask/ or in the cache folder belongs to: "vivaldi" for "vivaldi--8.3.4191.57.tar.xz",
    /// "fastfetch_bottle_manifest" for "fastfetch_bottle_manifest--2.73.0"; lower case; nil without "--".
    static func owner(of entry: String) -> String? {
        guard let range = entry.range(of: "--"), range.lowerBound != entry.startIndex else { return nil }
        return entry[..<range.lowerBound].lowercased()
    }

    /// The symbolic links straight inside `folder`, by name, with where each points (see `linkTarget`).
    static func links(in folder: String) -> [(entry: String, link: String, target: String)] {
        AppFinder.contents(of: folder).compactMap { entry in
            let link = folder + "/" + entry
            return linkTarget(link).map { (entry, link, $0) }
        }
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

    /// The file a path ends at, following every link: two links to the same file give the same one, however
    /// they spell its path. Nil when nothing's there.
    struct FileID: Hashable {
        let device: dev_t
        let inode: ino_t

        init?(_ path: String) {
            var st = stat()
            guard stat(path, &st) == 0 else { return nil }
            device = st.st_dev
            inode = st.st_ino
        }
    }
}
