import Foundation

/// Paths taydic never offers to remove, whatever the matching says.
package enum Denylist {
    /// Why `path` may never be removed, or nil if it may be offered.
    /// `own`: the program that's running now (see `Paths.ownProgram`); it never removes itself.
    package static func reason(for path: String, home: String = Paths.home, own: [String] = Paths.ownProgram) -> String? {
        // Compare resolved paths only, or a symlink (/tmp → /private/tmp) slips past every rule.
        let path = Paths.normalize(path)
        let home = Paths.realPath(home) ?? home
        guard path.hasPrefix("/"), path != "/" else { return "root of the disk" }
        // And compare without case, like the disk does: ~/library is ~/Library.
        let lower = path.lowercased()
        if lower == home.lowercased() { return "your home folder" }

        for (tree, why) in trees(home: home) {
            let treeLower = tree.lowercased()
            if lower == treeLower || lower.hasPrefix(treeLower + "/") {
                if tree == "/usr" && (lower == "/usr/local" || lower.hasPrefix("/usr/local/")) { continue }
                // What's inside your own temp and cache folders may go; those two folders themselves stay.
                if tree == "/private/var", !path.split(separator: "/").contains(".."),
                   Paths.userTempFolders.contains(where: { lower.hasPrefix($0.lowercased() + "/") }) {
                    continue
                }
                return why
            }
            if treeLower.hasPrefix(lower + "/") { return "contains \(Paths.display(tree))" }
        }
        if folders(home: home).contains(where: { $0.lowercased() == lower }) {
            return "standard folder, only what's inside may go"
        }
        for program in own.map({ $0.lowercased() }) {
            if lower == program || lower.hasPrefix(program + "/") { return ownReason }
            if program.hasPrefix(lower + "/") { return "contains the program that's running now" }
        }

        if (path as NSString).lastPathComponent.hasPrefix(".") && isVolumeRoot(Paths.parent(path)) {
            return "hidden system item at the root of a volume"
        }
        // What macOS itself installed (see `macOSTemplate`). SIP's reason goes first: those get named after the list.
        let fromMacOS = macOSTemplate.contains(lower) ? macOSTemplateReason : nil
        var st = stat()
        guard lstat(path, &st) == 0 else { return fromMacOS }
        if isSIPProtected(flags: st.st_flags) { return sipReason }
        if isVolumeRoot(path) { return "mount point" }
        return fromMacOS
    }

    package static let sipReason = "protected by System Integrity Protection"
    static let ownReason = "the program that's running now"
    static let macOSTemplateReason = "macOS's own, installed with macOS"

    /// Every path macOS itself lays down outside the system volume, its "data template" (/Library/Application
    /// Support/BTServer, /Library/Preferences/Logging, /Library/Application Support/Mozilla with the Apple Passwords
    /// file for Firefox), in lowercase. macOS puts them back with its updates. Read once from that package's
    /// receipt (pkgutil, read-only); empty if that fails. Only these paths themselves: what an app put inside one
    /// of these folders (/Library/Fonts, /Library/Application Support/ProApps) may still go.
    static let macOSTemplate: Set<String> = Set(
        Leftovers.pkgutil(["--files", "com.apple.files.data-template"]).split(separator: "\n").map { "/" + $0.lowercased() })

    /// SIP's flags: `restricted` (the system), and `sunlnk` (can't be moved or deleted, e.g. the
    /// sandbox folders macOS makes in the temp folder, like `com.apple.WebKit.GPU+<bundle ID>`).
    static func isSIPProtected(flags: UInt32) -> Bool {
        flags & (UInt32(SF_RESTRICTED) | UInt32(SF_NOUNLINK)) != 0
    }

    /// Never removed, and nothing inside them either. Their parents are protected too.
    static func trees(home: String) -> [(String, String)] {
        [
            ("/System", "macOS system"),
            ("/bin", "macOS system"),
            ("/sbin", "macOS system"),
            ("/usr", "macOS system"),  // except /usr/local, see above
            ("/dev", "devices"),
            ("/private/etc", "system configuration"),
            ("/private/var/db", "system databases"),
            ("/private/var", "macOS system data"),  // root's home, logs, …; except inside your own temp and cache folders
            ("/Library/Apple", "Apple system files"),
            ("/Library/Keychains", "system keychains"),
            ("/Library/Preferences/SystemConfiguration", "network settings"),
            (home + "/Library/Keychains", "keychains"),
            (home + "/Library/Mail", "Mail"),
            (home + "/Library/Messages", "Messages"),
            (home + "/Library/Mobile Documents", "iCloud Drive"),
            (home + "/Pictures/Photos Library.photoslibrary", "Photos library"),
            (home + "/.ssh", "SSH keys"),
            (home + "/.gnupg", "GPG keys"),
            (home + "/.Trash", "already in the Trash"),
            (home + "/.local/state/taydic", "taydic's own log"),
            (home + "/.local/state/tidy", "taydic's old log, from when it was called tidy"),
        ]
    }

    /// Never removed themselves, but what's inside may go.
    static func folders(home: String) -> Set<String> {
        let homeFolders = [
            "Applications", "Desktop", "Documents", "Downloads", "Movies", "Music", "Pictures", "Public",
            "Library", ".config", ".cache", ".local", ".local/bin", ".local/share", ".local/state",
        ]
        let userLibrary = [
            "Application Support", "Caches", "Preferences", "Preferences/ByHost", "Containers",
            "Group Containers", "Saved Application State", "HTTPStorages", "WebKit", "Logs",
            "Logs/DiagnosticReports", "LaunchAgents", "Cookies", "Application Scripts",
            "Caches/com.apple.nsurlsessiond/Downloads",  // nsurlsessiond's, one folder per app inside
            // macOS's recent-documents lists, one file per app inside
            "Application Support/com.apple.sharedfilelist/com.apple.LSSharedFileList.ApplicationRecentDocuments",
            "Caches/Homebrew/Cask", "Caches/Homebrew/downloads",  // Homebrew's downloads and their links
        ]
        let systemLibrary = [
            "Application Support", "Caches", "Preferences", "LaunchAgents", "LaunchDaemons",
            "PrivilegedHelperTools",
        ]
        var set: Set<String> = [
            "/Applications", "/Applications/Utilities", "/Library", "/Users", "/Users/Shared", "/Volumes",
            "/opt", "/opt/homebrew", "/usr/local", "/private", "/private/tmp", "/private/var",
            "/etc", "/tmp", "/var",
        ]
        set.formUnion(homeFolders.map { home + "/" + $0 })
        set.formUnion(userLibrary.map { home + "/Library/" + $0 })
        set.formUnion(systemLibrary.map { "/Library/" + $0 })
        return set
    }

    /// True for "/" and for folders on a different filesystem than their parent.
    static func isVolumeRoot(_ path: String) -> Bool {
        if path == "/" { return true }
        var st = stat()
        var parent = stat()
        guard lstat(path, &st) == 0, lstat(Paths.parent(path), &parent) == 0 else { return false }
        return st.st_dev != parent.st_dev
    }
}
