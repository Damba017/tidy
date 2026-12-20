import Foundation

package struct Leftover: Sendable, Equatable {
    /// How a leftover was matched to its app, strongest first.
    package enum Match: Int, Sendable, Comparable {
        /// `zap`: only the cask's zap list names it, and it isn't plainly the app's (see `ZapList`).
        /// `dotfile`: in the home folder's dot folders with the app's name as a whole word (see `dotfileMatches`).
        /// `helper`: named after a program inside the app (see `Helpers`); last, so the app's own matches win.
        case bundleID, pkgReceipt, bundleIDPrefix, name, fuzzy, zap, dotfile, helper

        package var label: String {
            switch self {
            case .bundleID: "bundle ID"
            case .pkgReceipt: "pkg receipt"
            case .bundleIDPrefix: "bundle ID prefix"
            case .name: "name"
            case .fuzzy: "fuzzy"
            case .zap: "zap list"
            case .dotfile: "dotfile"
            case .helper: "helper"
            }
        }

        package static func < (a: Match, b: Match) -> Bool { a.rawValue < b.rawValue }
    }

    package let path: String
    package let match: Match

    /// Fuzzy matches (the name only appears somewhere in it), doubtful zap-list items, dotfiles and the files of
    /// the app's helpers start unchecked.
    package var checkedByDefault: Bool { ![.fuzzy, .zap, .dotfile, .helper].contains(match) }
}

/// Finds what an app left behind in the Library folders and in its .pkg receipts.
public enum Leftovers {
    /// Every folder leftovers are looked for in, one level deep. `temp`: the user's own temp and cache
    /// folders (see `Paths.userTempFolders`).
    public static func locations(home: String = Paths.home, temp: [String] = Paths.userTempFolders) -> [String] {
        libraryLocations(home: home) + [home + "/Library"] + temp + [backgroundDownloads(home: home), recentDocuments(home: home)]
    }

    /// Where macOS's background-download service (nsurlsessiond) keeps a folder per app, named after the
    /// app's bundle ID (net.imput.helium), for the downloads it does on the app's behalf. Searched by the rules
    /// of the temp folders; Apple's own folders in there (com.apple.bird) only ever match by bundle ID.
    static func backgroundDownloads(home: String) -> String {
        home + "/Library/Caches/com.apple.nsurlsessiond/Downloads"
    }

    /// Where macOS keeps each app's list of recently opened documents (File > Open Recent), one file per app
    /// named after its bundle ID in lower case (com.coteditor.coteditor.sfl4). macOS never removes one when its
    /// app goes, and no program keeps them open (checked 2026-12-16), so moving one is safe. Searched by the
    /// rules of the temp folders. The lists all apps share (RecentApplications.sfl4, …) are one folder up: never searched.
    static func recentDocuments(home: String) -> String {
        home + "/Library/Application Support/com.apple.sharedfilelist/com.apple.LSSharedFileList.ApplicationRecentDocuments"
    }

    static func libraryLocations(home: String) -> [String] {
        let user = [
            "Application Support", "Caches", "Preferences", "Preferences/ByHost", "Containers", "Group Containers",
            "Saved Application State", "HTTPStorages", "WebKit", "Logs", "LaunchAgents", "Cookies", "Application Scripts",
        ]
        let system = [
            "Application Support", "Caches", "Preferences", "LaunchAgents", "LaunchDaemons", "PrivilegedHelperTools",
        ]
        return user.map { home + "/Library/" + $0 } + system.map { "/Library/" + $0 }
    }

    /// Everything that belongs to `app`, strongest match first, with the files of its helpers added (see
    /// `Helpers`): `notes` names each one's helper, `kept` says what of theirs stayed and why. Reads only.
    package static func find(for app: App) -> (leftovers: [Leftover], notes: [String: String], kept: [String]) {
        let others = otherApps(than: app)
        return find(for: app, home: Paths.home, temp: Paths.userTempFolders, toolFolders: macOSToolFolders, others: others,
                    pkg: pkgLeftovers(for: app, others: others), processes: RunningApps.processPaths())
    }

    /// `find(for:)` with everything it reads from this Mac given: the home folder, the temp folders, macOS's tool
    /// folders, the other apps, what the app's .pkg receipts name (`pkg`) and the running programs (`processes`).
    static func find(for app: App, home: String, temp: [String], toolFolders: [String], others: [App], pkg: [Leftover],
                     processes: [String]) -> (leftovers: [Leftover], notes: [String: String], kept: [String]) {
        let own = merge(find(bundleID: app.bundleID, names: app.names, home: home, temp: temp, others: others)
            + pkg
            + dotfileMatches(names: app.names, home: home, toolFolders: toolFolders, others: others)
            + inMakersFolder(bundleID: app.bundleID, names: app.names, home: home, others: others))
        let helpers = Helpers.files(Helpers.inside(app), of: app, home: home, temp: temp, others: others, processes: processes)
        let all = helpers.added(to: own)
        return (all.leftovers, all.notes, helpers.kept)
    }

    /// What's named exactly after the app with `bundleID` (one of `names`, or the bundle ID itself, case ignored)
    /// in its maker's folder: a real folder named after the second part of the bundle ID (Google for
    /// com.google.Chrome, case ignored) directly in ~/Library or in one of the Library locations:
    /// Application Support/Google/Chrome, Chrome's profile. Labelled `.bundleID` or `.name`. Never the maker's
    /// folder itself or the rest in it (Google/GoogleUpdater, Google/RLZ, Google/Chrome Canary): other things may
    /// live there. Not for a maker's name that's short, generic or one of macOS's own ~/Library folders, not for
    /// Apple's names, and not what another app claims (as in `find`). Nothing without a bundle ID of three parts
    /// or more. Reads only.
    static func inMakersFolder(bundleID: String?, names: [String], home: String, others: [App]) -> [Leftover] {
        guard let bundleID else { return [] }
        let id = bundleID.lowercased()
        let parts = id.split(separator: ".")
        guard parts.count >= 3 else { return [] }
        let maker = String(parts[1])
        guard !usableNames([maker]).isEmpty, !macOSFolderNames.contains(maker) else { return [] }
        let names = usableNames(names)
        let theirIDs = others.compactMap(\.bundleID)
        let theirNames = usableNames(others.flatMap(\.names))
        var found: [Leftover] = []
        for location in [home + "/Library"] + libraryLocations(home: home) {
            for folder in AppFinder.contents(of: location) where folder.lowercased() == maker {
                let makers = location + "/" + folder
                guard AppFinder.isRealFolder(makers) else { continue }
                for entry in AppFinder.contents(of: makers) {
                    let lower = entry.lowercased()
                    guard lower == id || names.contains(lower), !lower.contains("com.apple.") else { continue }
                    let match: Leftover.Match = lower == id ? .bundleID : .name
                    if othersClaim(entry, match: match, ownID: bundleID, theirIDs: theirIDs, theirNames: theirNames) { continue }
                    found.append(Leftover(path: makers + "/" + entry, match: match))
                }
            }
        }
        return found
    }

    /// The Library and temp leftovers for something with this bundle ID (if any) and these names.
    /// `temp`: the user's temp and cache folders; nsurlsessiond's download folder and the recent-documents lists
    /// go by their rules too.
    /// `others`: the other apps on this Mac (see `otherApps`).
    package static func find(bundleID: String?, names: [String], home: String, temp: [String], others: [App]) -> [Leftover] {
        find(bundleID: bundleID, names: names, in: libraryLocations(home: home), strict: [home + "/Library"],
             temp: temp + [backgroundDownloads(home: home), recentDocuments(home: home)], others: others)
    }

    /// Looks one level deep in each of `locations`, `strict` and `temp`. In `strict` (~/Library itself, full of
    /// macOS's own folders) only a bundle ID or the exact name counts, never a fuzzy match. In `temp` (the user's
    /// temp and cache folders, full of every program's files, and nsurlsessiond's download folder) a fuzzy match
    /// counts only for a name shaped like a bundle ID (com.roblox.player.installer.lock), never for a plain one.
    /// Neither ever offers a name of macOS's own folders. What another app claims as well is left out: with a
    /// longer bundle ID it's that app's (com.google.Chrome.canary next to com.google.Chrome, com.foo.AppBeta next to com.foo.App),
    /// and what only looks like this app's is that of any app whose bundle ID it carries (see `othersClaim`);
    /// with the same bundle ID (a second copy, Xcode-beta next to Xcode) or by the same name
    /// (Firefox Nightly is "firefox" too, in the same Application Support/Firefox) it's shared.
    static func find(bundleID: String?, names: [String], in locations: [String], strict: [String] = [],
                     temp: [String] = [], others: [App]) -> [Leftover] {
        let names = usableNames(names)
        let theirIDs = others.compactMap(\.bundleID)
        let theirNames = usableNames(others.flatMap(\.names))
        var found: [Leftover] = []
        for location in locations + strict + temp {
            let isStrict = strict.contains(location)
            let isTemp = temp.contains(location)
            for entry in AppFinder.contents(of: location) {
                guard let match = match(entry, bundleID: bundleID, names: names) else { continue }
                if (isStrict || isTemp) && macOSFolderNames.contains(entry.lowercased()) { continue }
                if match == .fuzzy && (isStrict || (isTemp && Junk.bundleID(in: entry) == nil)) { continue }
                if othersClaim(entry, match: match, ownID: bundleID, theirIDs: theirIDs, theirNames: theirNames) { continue }
                found.append(Leftover(path: location + "/" + entry, match: match))
            }
        }
        return merge(found)
    }

    /// True when another app claims `entry` as well (see `find`): one of `theirIDs` (the other apps' bundle IDs)
    /// names it (see `claims`), or it's named after one of `theirNames` (their usable names) and `match`, how it
    /// matched this app, isn't this app's very bundle ID. When it matched this app's bundle ID (`ownID`) or its
    /// prefix, only an ID at least as long claims it: com.google.Chrome.canary's files next to com.google.Chrome,
    /// but com.foo.App never takes com.foo.AppBeta's own. When it only looks like this app's (a name, fuzzy, or
    /// not at all), any ID does: com.anthropic.claudefordesktop is Claude's, not Claude Code URL Handler's,
    /// although "claude" is in it (found 2026-12-16).
    static func othersClaim(_ entry: String, match: Leftover.Match?, ownID: String?, theirIDs: [String],
                            theirNames: [String]) -> Bool {
        let byOwnID = match == .bundleID || match == .bundleIDPrefix
        let ids = byOwnID ? theirIDs.filter { $0.count >= ownID?.count ?? 0 } : theirIDs
        return ids.contains { claims($0, entry) }
            || (match != .bundleID && Self.match(entry, bundleID: nil, names: theirNames) == .name)
    }

    /// True when `entry` is named after `bundleID`: that ID itself, or it with more after it (com.foo.AppBeta
    /// claims com.foo.AppBeta.plist and com.foo.AppBetaHelper).
    static func claims(_ bundleID: String, _ entry: String) -> Bool {
        let match = match(entry, bundleID: bundleID, names: [])
        return match == .bundleID || match == .bundleIDPrefix
    }

    /// Names of macOS's own folders in ~/Library (and in /System/Library). An app with one of these names
    /// never gets that folder: Apple's Developer app would otherwise take ~/Library/Developer (Xcode's
    /// simulators and build files), an app called Weather or Photos would take macOS's own.
    static let macOSFolderNames: Set<String> = {
        let library = [
            "Accessibility", "Accounts", "AppleMediaServices", "Application Scripts", "Application Support", "Assistant",
            "Assistants", "Audio", "Autosave Information", "Biome", "Caches", "Calendars", "CallServices", "CloudStorage",
            "ColorPickers", "ColorSync", "Colors", "Components", "Compositions", "Contacts", "ContainerManager",
            "Containers", "Cookies", "CoreData", "CoreFollowUp", "Daemon Containers", "DataAccess",
            "DataDeliveryServices", "Developer", "Dictionaries", "DoNotDisturb", "DuetExpertCenter", "Extensions",
            "Favorites", "FileProvider", "Filters", "Finance", "FinanceBackup", "FontCollections", "Fonts",
            "Fonts Disabled", "Frameworks", "FrontBoard", "GameController", "GameKit", "Group Containers",
            "GroupContainersAlias", "HTTPStorages", "HomeKit", "IdentityServices", "Image Capture", "Input Methods",
            "IntelligencePlatform", "Intents", "Internet Plug-Ins", "iTunes", "Keyboard", "Keyboard Layouts",
            "KeyboardServices", "Keychains", "LanguageModeling", "LaunchAgents", "LockdownMode", "Logs", "Mail", "Maps",
            "MediaAnalysis", "Messages", "Metadata", "Mobile Documents", "Music", "News", "Notes", "Passes", "PDF Services",
            "PersonalizationPortrait", "Photos", "PPM", "PreferencePanes", "Preferences", "Printers",
            "PrivateCloudCompute", "QuickLook", "Reminders", "ResponseKit", "Safari", "SafariSafeBrowsing",
            "Saved Application State", "Saved Searches", "Screen Savers", "Scripts", "Services", "Sharing", "Shortcuts",
            "Sounds", "Speech", "Spelling", "Spotlight", "StatusKit", "Stickers", "Suggestions", "SyncedPreferences",
            "Translation", "Trial", "UnifiedAssetFramework", "VoiceTrigger", "Weather", "WebKit", "Workflows",
        ]
        return Set((library + AppFinder.contents(of: "/System/Library")).map { $0.lowercased() })
    }()

    /// Folders among `folders` taydic can't look in, with why (mostly macOS privacy protection, e.g.
    /// ~/Library/Cookies without Full Disk Access). Leftovers in there can't be found, so the user hears
    /// about the folder instead. Folders that aren't there don't count.
    public static func unreadable(_ folders: [String]) -> [(path: String, reason: String)] {
        folders.compactMap { folder in
            if let dir = opendir(folder) {
                closedir(dir)
                return nil
            }
            let error = errno
            if error == ENOENT || error == ENOTDIR { return nil }
            return (folder, error == EPERM ? RemovalPlan.privacyReason : String(cString: strerror(error)))
        }
    }

    /// The other apps on this Mac, installed or running. Reads only.
    package static func otherApps(than app: App?) -> [App] {
        let installed = AppFinder.installedApps()
        let paths = Set(installed.map(\.path))
        let running = RunningApps.bundles().filter { !paths.contains($0.path) }.map { id, path in
            let info = AppFinder.load(path)
            return App(path: path, bundleID: id, bundleName: info?.bundleName, displayName: info?.displayName,
                       executable: info?.executable, source: .manual)
        }
        return otherApps(than: app, among: installed + running)
    }

    /// `apps` minus `app` itself and its helpers, which live inside its bundle.
    static func otherApps(than app: App?, among apps: [App]) -> [App] {
        guard let app else { return apps }
        return apps.filter { $0.path != app.path && !$0.path.hasPrefix(app.path + "/") }
    }

    /// What a command-line tool leaves in the home folder: ~/.config/<name>, ~/.cache/<name>,
    /// ~/.local/share/<name>, ~/.local/state/<name>, ~/.<name> and ~/.<name>rc. Only the ones that exist.
    package static func dotfiles(for name: String, home: String = Paths.home) -> [Leftover] {
        guard !name.isEmpty, !name.contains("/") else { return [] }
        let paths = [".config/", ".cache/", ".local/share/", ".local/state/", "."].map { home + "/" + $0 + name }
            + [home + "/." + name + "rc"]
        return merge(paths.filter(Paths.exists).map { Leftover(path: $0, match: .name) })
    }

    /// The folders `dotfileMatches` looks in, one level deep: the home folder itself (only names that start
    /// with a dot there) and the dot folders programs keep their files in.
    static func dotfileFolders(home: String) -> [String] {
        [home] + [".config", ".cache", ".local/share", ".local/state"].map { home + "/" + $0 }
    }

    /// What's in the home folder's dot folders (`dotfileFolders`) with one of `names` in it as a whole word
    /// (~/.local/share/.vivaldi_reporting_data for Vivaldi). Outside ~/Library any program may use that word
    /// too, so these are all `.dotfile`: unticked and asked separately. Not for a name macOS has a tool of
    /// (in `toolFolders`: zsh, vim and git share their dotfiles with it), not what one of the other apps'
    /// names (`others`) matches as well, and never Apple's names. Reads only.
    static func dotfileMatches(names: [String], home: String, toolFolders: [String], others: [App]) -> [Leftover] {
        let names = usableNames(names).filter { macOSTool($0, in: toolFolders) == nil }
        guard !names.isEmpty else { return [] }
        let theirNames = usableNames(others.flatMap(\.names))
        var found: [Leftover] = []
        for folder in dotfileFolders(home: home) {
            for entry in AppFinder.contents(of: folder) where folder != home || entry.hasPrefix(".") {
                guard wholeWord(entry, names), !wholeWord(entry, theirNames) else { continue }
                found.append(Leftover(path: folder + "/" + entry, match: .dotfile))
            }
        }
        return merge(found)
    }

    /// True when one of `names` (in lower case) is in `entry` as a whole word: its words in that order, with
    /// anything but letters and digits around them (".vivaldi_reporting_data" has "vivaldi", "prism-launcher"
    /// has "prism launcher"), or written as one word ("prismlauncher"). Never Apple's names.
    static func wholeWord(_ entry: String, _ names: [String]) -> Bool {
        let lower = entry.lowercased()
        guard !lower.contains("com.apple.") else { return false }
        let words = words(lower)
        return names.contains { name in
            let parts = Self.words(name)
            guard !parts.isEmpty else { return false }
            if words.contains(parts.joined()) { return true }
            guard words.count >= parts.count else { return false }
            return (0...(words.count - parts.count)).contains { Array(words[$0 ..< $0 + parts.count]) == parts }
        }
    }

    /// "a.b_c d" → ["a", "b", "c", "d"]
    static func words(_ text: String) -> [String] {
        text.split { !($0.isLetter || $0.isNumber) }.map(String.init)
    }

    /// Where macOS keeps its own command-line tools.
    package static let macOSToolFolders = ["/bin", "/usr/bin", "/usr/sbin"]

    /// Formulae whose macOS tool goes by another name but reads the same dotfiles: sqlite → sqlite3 (`~/.sqliterc`,
    /// `man sqlite3`), cups → lpoptions (`~/.cups/lpoptions`, `man lpoptions`). The only two found when all of
    /// Homebrew's formula names were held against the dotfiles macOS's tools read (2026-12-18, his choice).
    static let macOSToolAliases = ["sqlite": "sqlite3", "cups": "lpoptions"]

    /// macOS's own tool called `name` (/bin/zsh, /usr/bin/vim), or its alias above (/usr/bin/sqlite3 for sqlite),
    /// if there is one. It reads the same dotfiles as the Homebrew one, so those aren't leftovers.
    package static func macOSTool(_ name: String, in folders: [String]) -> String? {
        guard !name.isEmpty, !name.contains("/") else { return nil }
        let tools = [name] + [macOSToolAliases[name.lowercased()]].compactMap { $0 }
        return tools.flatMap { tool in folders.map { $0 + "/" + tool } }.first(where: Paths.exists)
    }

    /// How `entry` (a file or folder name) relates to the app, if at all.
    static func match(_ entry: String, bundleID: String?, names: [String]) -> Leftover.Match? {
        let lower = entry.lowercased()
        var base = lower
        for suffix in [".plist", ".savedstate", ".binarycookies"] where base.hasSuffix(suffix) {
            base.removeLast(suffix.count)
        }
        if let id = bundleID?.lowercased(), !id.isEmpty {
            // com.hnc.Discord, com.hnc.Discord.ShipIt, 53Q6R32WPB.com.hnc.Discord, group.com.hnc.Discord, ByHost plists
            if base == id || base.hasPrefix(id + ".") || base.hasSuffix("." + id) || base.contains("." + id + ".") {
                return .bundleID
            }
            // WebKit's temp folders for the app: com.apple.WebKit.WebContent+com.roblox.RobloxPlayer. Only the
            // part after the + counts.
            if lower.hasPrefix("com.apple.webkit."), let plus = lower.firstIndex(of: "+"),
               match(String(lower[lower.index(after: plus)...]), bundleID: id, names: []) == .bundleID {
                return .bundleID
            }
            // com.roblox.RobloxPlayerChannel: the bundle ID with more letters or digits right after it. That can
            // be another app of the same maker (com.hnc.DiscordPTB), so it gets its own label. Never for Apple's
            // names (com.apple.RemoteDesktopAgent is macOS's, not Remote Desktop's), and only for a bundle ID of
            // three parts or more (com.foo + "bar" would be another maker).
            if !lower.contains("com.apple."), id.split(separator: ".").count >= 3, base.hasPrefix(id),
               let next = base.dropFirst(id.count).first, next.isASCII && (next.isLetter || next.isNumber) {
                return .bundleIDPrefix
            }
        }
        // Apple's own files only ever match through the app's bundle ID, also the ones that don't start with
        // com.apple. (group.com.apple.notes, 2BUA8C4S2C.com.apple.…).
        if lower.contains("com.apple.") { return nil }
        if names.contains(base) || names.contains(lower) { return .name }
        if names.contains(where: { $0.count >= 4 && lower.contains($0) }) { return .fuzzy }
        return nil
    }

    /// Names in lowercase, minus ones too short or too generic to match on.
    static func usableNames(_ names: [String]) -> [String] {
        let generic: Set<String> = [
            "app", "application", "applications", "helper", "electron", "launcher", "updater", "update", "installer", "setup",
            "service", "agent", "client", "data", "cache", "caches", "library", "support", "preferences",
            "apple", "mac", "macos", "main", "default",
        ]
        return names.map { $0.lowercased() }.filter { $0.count >= 3 && !generic.contains($0) }
    }

    /// Files a .pkg installed for this app, found with pkgutil (read-only). `others`: the other apps on this Mac.
    static func pkgLeftovers(for app: App, others: [App]) -> [Leftover] {
        let names = usableNames(app.names)
        let packages = pkgutil(["--pkgs"]).split(separator: "\n").map(String.init).filter {
            match($0, bundleID: app.bundleID, names: names) == .bundleID
        }
        return packages.flatMap { id -> [Leftover] in
            let root = receiptRoot(id, pkgutil: pkgutil)
            let files = pkgutil(["--files", id, "--only-files"]).split(separator: "\n").map(String.init)
            return pkgPaths(files: files, root: root, app: app, others: others)
        }
    }

    /// Where the files of receipt `id` are relative to: "volume: /" and "location: Applications" → /Applications.
    static func receiptRoot(_ id: String, pkgutil: ([String]) -> String) -> String {
        var volume = "/"
        var location = ""
        for line in pkgutil(["--pkg-info", id]).split(separator: "\n") {
            let parts = line.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count == 2 else { continue }
            if parts[0] == "volume" { volume = parts[1] }
            if parts[0] == "location" { location = parts[1] }
        }
        return (volume as NSString).appendingPathComponent(location)
    }

    /// Turns a receipt's file list into leftovers: each file that still exists outside the app bundle,
    /// or the highest folder above it that's named after the app (so a whole support folder is one item).
    /// What lies inside another app is that app's, and a folder that holds another app never goes whole
    /// (one .pkg can install several apps).
    static func pkgPaths(files: [String], root: String, app: App, others: [App]) -> [Leftover] {
        let names = usableNames(app.names)
        let bundles = [app.path] + others.map(\.path)
        var result = Set<String>()
        for file in files {
            let path = Paths.normalize((root as NSString).appendingPathComponent(file))
            guard Paths.exists(path), !bundles.contains(where: { path == $0 || path.hasPrefix($0 + "/") }) else { continue }
            var keep = path
            var folder = Paths.parent(path)
            while folder != "/" && folder.count > 1 {
                let name = (folder as NSString).lastPathComponent
                if let match = match(name, bundleID: app.bundleID, names: names), match == .bundleID || match == .name,
                   !others.contains(where: { $0.path.hasPrefix(folder + "/") }) {
                    keep = folder
                }
                folder = Paths.parent(folder)
            }
            result.insert(keep)
        }
        return result.sorted().map { Leftover(path: $0, match: .pkgReceipt) }
    }

    /// One entry per path (the strongest match), protected paths dropped, items inside other items dropped.
    /// Except what SIP protects (`com.apple.WebKit.GPU+<bundle ID>` in the temp folder): nothing can move that,
    /// but it stays so the user hears it was left alone. The plan never moves it (the denylist again).
    static func merge(_ leftovers: [Leftover]) -> [Leftover] {
        var best: [String: Leftover.Match] = [:]
        for leftover in leftovers {
            if let reason = Denylist.reason(for: leftover.path), reason != Denylist.sipReason { continue }
            best[leftover.path] = min(best[leftover.path] ?? leftover.match, leftover.match)
        }
        let paths = Set(best.keys)
        return best.filter { path, _ in
            var parent = Paths.parent(path)
            while parent != "/" {
                if paths.contains(parent) { return false }
                parent = Paths.parent(parent)
            }
            return true
        }
        .map { Leftover(path: $0.key, match: $0.value) }
        .sorted { ($0.match, $0.path) < ($1.match, $1.path) }
    }

    /// What `pkgutil` (read-only queries only) prints, or "" when it fails.
    static func pkgutil(_ arguments: [String]) -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/pkgutil")
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return "" }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }
}
