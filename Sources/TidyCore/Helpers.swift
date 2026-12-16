import Foundation

/// A program an app carries inside its bundle, with a bundle ID of its own by the same maker: Chrome's
/// GoogleUpdater (com.google.GoogleUpdater), deep in its framework. It can put files outside the app, named
/// after itself rather than the app (~/Library/Application Support/Google/GoogleUpdater, its launch agent),
/// which the app's own search can't find.
public struct Helper: Sendable, Equatable {
    public let path: String
    public let bundleID: String
    /// Every name it goes by, as `App.names`: folder name, CFBundleName, CFBundleDisplayName, executable.
    public let names: [String]

    /// Its folder name without the extension: "GoogleUpdater".
    public var name: String { ((path as NSString).lastPathComponent as NSString).deletingPathExtension }
}

/// The helpers inside an app (which), and their files outside it (where). Reads only.
public enum Helpers {
    /// How many folders deep inside the app a helper may be. Chrome's GoogleSoftwareUpdate.bundle is 10 deep.
    static let maxDepth = 12
    /// The kinds of bundle a helper can be.
    static let extensions: Set<String> = ["app", "xpc", "appex", "bundle"]

    /// The helpers inside `app`: every .app, .xpc, .appex and .bundle in it (frameworks included), at most
    /// `maxDepth` folders deep, symlinks not followed (Versions/Current), with a bundle ID in its
    /// Contents/Info.plist that's the same maker's (see `isHelperID`). One per bundle ID, sorted by path.
    public static func inside(_ app: App) -> [Helper] {
        // Apple's apps (Xcode: tens of thousands of folders) and apps without a maker aren't even walked.
        guard let appID = app.bundleID, maker(of: appID) != nil else { return [] }
        var seen = Set<String>()
        var found: [Helper] = []
        for path in bundles(in: app.path) {
            guard Paths.exists(path + "/Contents/Info.plist"), let bundle = AppFinder.load(path),
                  let id = bundle.bundleID, isHelperID(id, of: appID), seen.insert(id.lowercased()).inserted else { continue }
            found.append(Helper(path: path, bundleID: id, names: bundle.names))
        }
        return found
    }

    /// True when `id` is a helper's of the app with `appID`: three parts or more, starting with the first two
    /// parts of the app's (com.google. for com.google.Chrome), and not the app's own or one starting with it
    /// (com.google.Chrome.helper: the app's own search finds those). Never Apple's, and so never the parts of
    /// another maker an app ships (Sparkle's org.sparkle-project.*).
    static func isHelperID(_ id: String, of appID: String) -> Bool {
        let id = id.lowercased()
        guard let maker = maker(of: appID), maker == self.maker(of: id), id.split(separator: ".").count >= 3 else { return false }
        return !id.hasPrefix(appID.lowercased())
    }

    /// The first two parts of a bundle ID with a dot after them, in lower case: "com.google." for
    /// com.google.Chrome. Nil for Apple's and for an ID of fewer than two parts.
    static func maker(of bundleID: String) -> String? {
        let id = bundleID.lowercased()
        let parts = id.split(separator: ".")
        guard parts.count >= 2, !id.contains("com.apple.") else { return nil }
        let maker = "\(parts[0]).\(parts[1])."
        return maker == "com.apple." ? nil : maker
    }

    /// The bundle-shaped folders inside `root` (see `extensions`), at most `maxDepth` folders deep. Only real
    /// folders: a symlink is never followed, so the walk stays inside the app and can't loop.
    static func bundles(in root: String) -> [String] {
        var found: [String] = []
        func walk(_ folder: String, depth: Int) {
            guard depth <= maxDepth else { return }
            for entry in AppFinder.contents(of: folder) {
                let path = folder + "/" + entry
                guard AppFinder.isRealFolder(path) else { continue }
                if extensions.contains((entry as NSString).pathExtension.lowercased()) { found.append(path) }
                walk(path, depth: depth + 1)
            }
        }
        walk(root, depth: 1)
        return found
    }

    /// What `files` found: the helpers' files for the review list and the plan, and what stayed.
    public struct Files: Sendable, Equatable {
        /// All labelled `.helper`.
        public var leftovers: [Leftover] = []
        /// Each one's helper, shown next to it in the plan: "GoogleUpdater".
        public var notes: [String: String] = [:]
        /// What was kept and why, said after the list.
        public var kept: [String] = []

        /// `own` (the app's own search, a cask's zap list) with these files added. What's in `own` already
        /// keeps its label; only what stays a helper's file keeps its note.
        func added(to own: [Leftover]) -> (leftovers: [Leftover], notes: [String: String]) {
            let found = Set(own.map { Paths.normalize($0.path) })
            let merged = Leftovers.merge(own + leftovers.filter { !found.contains(Paths.normalize($0.path)) })
            let theirs = Set(merged.filter { $0.match == .helper }.map(\.path))
            return (merged, notes.filter { theirs.contains($0.key) })
        }
    }

    /// The files of `helpers` (read from `app` before anything was removed): per helper, where taydic looks for
    /// an app (`Leftovers.find`), by its bundle ID and exact names, never fuzzy; plus the entry named after it in
    /// its maker's folder (`inMakersFolder`). Labelled `.helper`, each with its helper's name as note.
    /// Nothing is offered when another app of the same maker is on this Mac (`others`, installed or running:
    /// the helper may serve that one too); a copy of one of the helpers isn't another app. Items a running
    /// program lives in (`processes`) stay. Both get a line in `kept`, the first only when there were files.
    static func files(_ helpers: [Helper], of app: App, home: String, temp: [String], others: [App],
                      processes: [String]) -> Files {
        // GoogleUpdater running from Application Support/Google/GoogleUpdater is a copy of Chrome's own.
        let others = others.filter { other in !helpers.contains { isCopy(other, of: $0) } }
        var found: [Leftover] = []
        var notes: [String: String] = [:]
        for helper in helpers {
            let own = Leftovers.find(bundleID: helper.bundleID, names: helper.names, home: home, temp: temp, others: others)
                .filter { $0.match != .fuzzy }
            for leftover in own + inMakersFolder(helper, home: home, others: others) {
                found.append(Leftover(path: leftover.path, match: .helper))
                if notes[leftover.path] == nil { notes[leftover.path] = helper.name }
            }
        }
        var leftovers = Leftovers.merge(found)
        guard !leftovers.isEmpty else { return Files() }

        let makers = Set(helpers.compactMap { maker(of: $0.bundleID) })
        let sameMaker = others.filter { other in makers.contains { other.bundleID?.lowercased().hasPrefix($0) ?? false } }
        if !sameMaker.isEmpty {
            let whose = helpers.map(\.name).filter { name in leftovers.contains { notes[$0.path] == name } }
            var seen = Set<String>()
            let apps = sameMaker.map(\.name).filter { seen.insert($0).inserted }
            return Files(kept: ["Kept the files of \(list(whose)) (inside \(app.name)): \(list(apps)), by the same maker, "
                + "may use them too."])
        }

        var kept: [String] = []
        leftovers.removeAll { leftover in
            let path = Paths.normalize(leftover.path)
            guard let running = processes.first(where: { $0 == path || $0.hasPrefix(path + "/") }) else { return false }
            kept.append("Kept \(Paths.display(leftover.path)): \((running as NSString).lastPathComponent) is running (\(running)).")
            return true
        }
        let paths = Set(leftovers.map(\.path))
        return Files(leftovers: leftovers, notes: notes.filter { paths.contains($0.key) }, kept: kept)
    }

    /// True when `other` is a copy of `helper`: its bundle ID, or one with more after it
    /// (com.google.Keystone.Agent, the agent inside GoogleSoftwareUpdate).
    static func isCopy(_ other: App, of helper: Helper) -> Bool {
        guard let id = other.bundleID?.lowercased() else { return false }
        let own = helper.bundleID.lowercased()
        return id == own || id.hasPrefix(own + ".")
    }

    /// What's named exactly after `helper` (one of its names, or its bundle ID) in its maker's folder: a real
    /// folder named after the second part of its bundle ID (Google for com.google.GoogleUpdater, case ignored)
    /// directly in ~/Library or in one of the Library locations: Application Support/Google/GoogleUpdater,
    /// ~/Library/Google/GoogleSoftwareUpdate. Never the maker's folder itself or the rest in it (Google/RLZ):
    /// other things may live there. Not for a maker's name that's short, generic or one of macOS's own
    /// ~/Library folders, and not what another app claims (as in `Leftovers.find`).
    static func inMakersFolder(_ helper: Helper, home: String, others: [App]) -> [Leftover] {
        let parts = helper.bundleID.lowercased().split(separator: ".")
        guard parts.count >= 3 else { return [] }
        let maker = String(parts[1])
        guard !Leftovers.usableNames([maker]).isEmpty, !Leftovers.macOSFolderNames.contains(maker) else { return [] }
        let id = helper.bundleID.lowercased()
        let names = Leftovers.usableNames(helper.names)
        let theirIDs = others.compactMap(\.bundleID)
        let theirNames = Leftovers.usableNames(others.flatMap(\.names))
        var found: [Leftover] = []
        for location in [home + "/Library"] + Leftovers.libraryLocations(home: home) {
            for folder in AppFinder.contents(of: location) where folder.lowercased() == maker {
                let makers = location + "/" + folder
                guard AppFinder.isRealFolder(makers) else { continue }
                for entry in AppFinder.contents(of: makers) {
                    let lower = entry.lowercased()
                    guard lower == id || names.contains(lower), !lower.contains("com.apple.") else { continue }
                    let match: Leftover.Match = lower == id ? .bundleID : .name
                    if Leftovers.othersClaim(entry, match: match, ownID: helper.bundleID, theirIDs: theirIDs,
                                             theirNames: theirNames) { continue }
                    found.append(Leftover(path: makers + "/" + entry, match: .helper))
                }
            }
        }
        return found
    }

    /// "A", "A and B", "A, B and C"
    static func list(_ names: [String]) -> String {
        guard names.count > 1 else { return names.first ?? "" }
        return names.dropLast().joined(separator: ", ") + " and " + names[names.count - 1]
    }
}
