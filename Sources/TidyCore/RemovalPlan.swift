import Foundation

/// What would happen to a list of paths: Trash, Trash with sudo, protected, or not found.
/// Building a plan never changes anything on disk.
public struct RemovalPlan: Sendable {
    public enum Status: Equatable, Sendable {
        case trash
        case sudo
        case blocked(String)
        case missing
    }

    public struct Item: Sendable {
        public let path: String
        public let size: Int64
        public let status: Status
        /// Only a guess (a fuzzy match, a dotfile, a helper's file, an orphan): which of the plan's doubtful blocks it's in.
        /// Each block is shown and asked about separately.
        public internal(set) var doubt: Int?
        public var isDoubtful: Bool { doubt != nil }
        /// Shown next to a doubtful item, e.g. "high confidence".
        public internal(set) var note: String?
        /// Which file or folder this was when the plan was made; nil if there was nothing.
        let identity: Identity?

        init(path: String, size: Int64, status: Status, doubt: Int? = nil, note: String? = nil, identity: Identity? = nil) {
            self.path = path
            self.size = size
            self.status = status
            self.doubt = doubt
            self.note = note
            self.identity = identity ?? Identity(of: path)
        }

        /// Throws unless `path` (default: the item's own) is still the very item the plan was made for. It says
        /// nothing about what's inside a folder. What can't be checked counts as changed.
        func checkUnchanged(at path: String? = nil) throws {
            guard let now = Identity(of: path ?? self.path) else { throw TidyError("gone since the plan was made") }
            guard now == identity else { throw TidyError("changed since the plan was made; try again") }
        }
    }

    /// What makes a file or folder that one and no other, whatever its name: its volume and inode number.
    /// Of a symlink: the link's own, never its target's.
    struct Identity: Equatable, Sendable {
        let device: dev_t
        let inode: ino_t

        init(_ st: stat) {
            device = st.st_dev
            inode = st.st_ino
        }

        init?(of path: String) {
            var st = stat()
            guard lstat(path, &st) == 0 else { return nil }
            self.init(st)
        }
    }

    /// The items that are only a guess, and how to talk about them.
    public struct Doubtful: Sendable {
        public let paths: [String]
        let one: String
        /// "fuzzy matches", and why they're doubtful.
        public let many: String
        public let why: String
        let notes: [String: String]

        /// Uninstall leftovers that only matched because their name looks like the app's.
        package static func fuzzy(_ paths: [String]) -> Doubtful {
            Doubtful(paths: paths, one: "fuzzy match", many: "fuzzy matches", why: "only the name looks alike", notes: [:])
        }

        /// Brew leftovers when the cask's zap list names some that may not be the app's alone (`zap`, see
        /// `ZapList`): asked about together with the fuzzy matches. Each fuzzy one says so in its note; the
        /// zap-list ones get theirs from the plan's `notes`.
        package static func uncertain(fuzzy: [String], zap: [String]) -> Doubtful {
            Doubtful(paths: fuzzy + zap, one: "uncertain item", many: "uncertain items",
                     why: "they may belong to another app too",
                     notes: Dictionary(fuzzy.map { ($0, "fuzzy match") }, uniquingKeysWith: { first, _ in first }))
        }

        /// Files in the home folder's dot folders (~ itself, ~/.config, ~/.local/share, …) with the app's name
        /// in them as a whole word: outside ~/Library, where any program may use that word too.
        package static func dotfiles(_ paths: [String]) -> Doubtful {
            Doubtful(paths: paths, one: "dotfile", many: "dotfiles",
                     why: "outside ~/Library, named after the app; another program may use them too", notes: [:])
        }

        /// The exact dotfiles (`~/.config/<name>`, …) of the formulae brew autoremoves with a package (see `BrewFlow`).
        package static func autoremoved(_ paths: [String]) -> Doubtful {
            Doubtful(paths: paths, one: "dotfile", many: "dotfiles",
                     why: "named exactly after a formula brew removes as unneeded; another program may use them too",
                     notes: [:])
        }

        /// Files named after a program inside the app, like its updater (see `Helpers`); `notes` holds each one's
        /// helper. Another app of the same maker may use them too.
        package static func helpers(_ notes: [String: String]) -> Doubtful {
            Doubtful(paths: Array(notes.keys), one: "file of the app's helpers", many: "files of the app's helpers",
                     why: "named after a program inside the app, like its updater; another app of the same maker may use it too",
                     notes: notes)
        }

        /// Library items no installed app claims; `notes` holds each one's confidence.
        package static func orphans(_ notes: [String: String]) -> Doubtful {
            Doubtful(paths: Array(notes.keys), one: "orphan", many: "orphans", why: "no installed app claims them",
                     notes: notes)
        }

        /// "fuzzy match" / "2 fuzzy matches"
        func count(_ n: Int) -> String {
            n == 1 ? "1 \(one)" : "\(n) \(many)"
        }
    }

    /// An app's privacy permissions (see `Tccutil`), reset right before the app goes, after their own yes.
    public struct PrivacyReset: Sendable, Equatable {
        /// The app bundle.
        public let app: String
        public let name: String
        public let bundleID: String
    }

    public let items: [Item]
    let home: String
    /// The program that's running now, which never removes itself (see `Paths.ownProgram`).
    let own: [String]
    /// The doubtful blocks, in the order they're asked about.
    let doubts: [Doubtful]
    /// Only for apps that are in the plan and can be moved.
    public let privacy: [PrivacyReset]
    /// The app bundles this plan is the uninstall of (see `UninstallList`), in the plan or not; none for junk and
    /// loose leftovers. Only `Remover.execute` looks at them: when the app stays, so does the rest.
    let apps: [String]

    /// `doubtful`: the paths among `paths` that are only a guess, in blocks (fuzzy matches, dotfiles). Each
    /// block gets its own place in the plan and its own question, in this order, so they never go along on
    /// the same "y" as the sure ones, nor on each other's. A path in two blocks belongs to the first.
    /// `privacy`: apps among `paths` whose privacy permissions are offered for a reset.
    package init(paths: [String], doubtful: [Doubtful] = [], privacy: [PrivacyReset] = []) {
        self.init(paths: paths, doubtful: doubtful, privacy: privacy, home: Paths.home)
    }

    /// `notes`: shown next to those items, sure or doubtful, after the doubtful ones' own.
    init(paths: [String], doubtful: [Doubtful] = [], privacy: [PrivacyReset] = [], notes extra: [String: String] = [:],
         apps: [String] = [], home: String, own: [String] = Paths.ownProgram) {
        let notes = Dictionary((doubtful.flatMap { $0.notes.map { $0 } } + extra.map { $0 }).map { (Paths.normalize($0.key), $0.value) },
                               uniquingKeysWith: { a, _ in a })
        var guesses: [String: Int] = [:]
        for (index, doubt) in doubtful.enumerated() {
            for path in doubt.paths.map(Paths.normalize) where guesses[path] == nil { guesses[path] = index }
        }
        var seen = Set<String>()
        var items: [Item] = []
        for raw in paths {
            let path = Paths.normalize(raw)
            guard seen.insert(path).inserted else { continue }
            var item = Self.classify(path, home: home, own: own)
            item.doubt = guesses[path]
            item.note = notes[path]
            items.append(item)
        }
        // Anything inside a folder that's being removed goes along with that folder.
        let removing = Set(items.filter { $0.status == .trash || $0.status == .sudo }.map(\.path))
        items.removeAll { item in
            var ancestor = Paths.parent(item.path)
            while ancestor != "/" {
                if removing.contains(ancestor) { return true }
                ancestor = Paths.parent(ancestor)
            }
            return false
        }
        let movable = Set(items.filter { $0.status == .trash || $0.status == .sudo }.map(\.path))
        let resets = privacy.map { PrivacyReset(app: Paths.normalize($0.app), name: $0.name, bundleID: $0.bundleID) }
        self.init(items: items, home: home, own: own, doubts: doubtful, privacy: resets.filter { movable.contains($0.app) },
                  apps: apps.map(Paths.normalize))
    }

    init(items: [Item], home: String, own: [String] = Paths.ownProgram, doubts: [Doubtful] = [], privacy: [PrivacyReset] = [],
         apps: [String] = []) {
        self.items = items
        self.home = home
        self.own = own
        self.doubts = doubts
        self.privacy = privacy
        self.apps = apps
    }

    /// Throws when `item` may not go (the denylist), or isn't the same item any more as when the plan was made.
    func check(_ item: Item) throws {
        if let reason = Denylist.reason(for: item.path, home: home, own: own) { throw TidyError("refused (\(reason))") }
        try item.checkUnchanged()
    }

    public func items(_ status: Status) -> [Item] {
        items.filter { $0.status == status }
    }

    /// First question: sure items that can go to the Trash without root.
    public var sure: [Item] { Self.byFolder(items.filter { $0.status == .trash && !$0.isDoubtful }) }
    /// Then one question per doubtful block, in order: its items, with or without root. Empty blocks are left out.
    public var doubtful: [(doubt: Doubtful, items: [Item])] {
        let movable = items.filter { $0.status == .trash || $0.status == .sudo }
        let blocks = Set(movable.compactMap(\.doubt)).sorted()
        return blocks.map { index in
            (index < doubts.count ? doubts[index] : .fuzzy([]), Self.byFolder(movable.filter { $0.doubt == index }))
        }
    }
    /// Last question: sure items that need root.
    public var root: [Item] { Self.byFolder(items.filter { $0.status == .sudo && !$0.isDoubtful }) }

    /// `items` with the ones in the same folder together, the order the plan shows them in (and moves them in).
    static func byFolder(_ items: [Item]) -> [Item] {
        var folders: [String] = []
        var inFolder: [String: [Item]] = [:]
        for item in items {
            let folder = Paths.parent(item.path)
            if inFolder[folder] == nil { folders.append(folder) }
            inFolder[folder, default: []].append(item)
        }
        return folders.flatMap { inFolder[$0] ?? [] }
    }

    /// Every item with its full location (its folder, then its name), grouped by what will happen to it,
    /// in the order of the questions.
    public func render() -> [String] {
        var lines: [String] = []
        let blocked = Self.byFolder(items.filter { if case .blocked = $0.status { true } else { false } })
        let groups = [("Move to the Trash", sure)]
            + doubtful.map { doubt, items in
                (doubt.many.prefix(1).uppercased() + doubt.many.dropFirst() + ", asked separately (\(doubt.why))", items)
            }
            + [("Needs administrator rights (sudo)", root)]
        for (title, group) in groups where !group.isEmpty {
            lines.append("\(title): \(Self.describe(group))")
            lines += Self.listed(group) { item, name in
                var note = Launchctl.domain(of: item.path) == nil ? "" : "  (stops its launchd job first)"
                if item.isDoubtful && item.status == .sudo { note += "  (needs sudo)" }
                if let extra = item.note { note += "  (\(extra))" }
                return "    " + Self.pad(Size.format(item.size)) + "  " + name + note
            }
            lines.append("")
        }
        if !privacy.isEmpty {
            lines.append("Privacy permissions, asked separately (macOS forgets what the app may access): "
                + (privacy.count == 1 ? "1 app" : "\(privacy.count) apps"))
            lines += privacy.map { "    " + Self.pad("") + "  " + $0.name + "  (tccutil reset All \($0.bundleID))" }
            lines.append("")
        }
        if !blocked.isEmpty {
            lines.append("Protected, will not be touched: \(Self.count(blocked.count))")
            lines += Self.listed(blocked) { item, name in
                guard case .blocked(let reason) = item.status else { return "" }
                return "    " + Self.pad("") + "  " + name + "  (\(reason))"
            }
            lines.append("")
        }
        let missing = Self.byFolder(items(.missing))
        if !missing.isEmpty {
            lines.append("Not found, skipped: \(Self.count(missing.count))")
            lines += Self.listed(missing) { _, name in "    " + Self.pad("") + "  " + name }
            lines.append("")
        }
        return lines
    }

    /// `items` per folder (see `Output.grouped`), one `line(item, name)` each.
    static func listed(_ items: [Item], _ line: (Item, String) -> String) -> [String] {
        let byPath = Dictionary(items.map { ($0.path, $0) }, uniquingKeysWith: { first, _ in first })
        return Output.grouped(items.map(\.path)) { path, name in byPath[path].map { line($0, name) } ?? "" }
    }

    static func classify(_ path: String, home: String, own: [String]) -> Item {
        if let reason = Denylist.reason(for: path, home: home, own: own) {
            return Item(path: path, size: 0, status: .blocked(reason))
        }
        var st = stat()
        guard lstat(path, &st) == 0 else {
            let error = errno
            if error == ENOENT || error == ENOTDIR { return Item(path: path, size: 0, status: .missing) }
            return Item(path: path, size: 0, status: .blocked(String(cString: strerror(error))))
        }
        switch permission(path, st) {
        case .user: return Item(path: path, size: Size.allocated(path), status: .trash, identity: Identity(st))
        case .root: return Item(path: path, size: Size.allocated(path), status: .sudo, identity: Identity(st))
        case .nobody(let reason): return Item(path: path, size: 0, status: .blocked(reason))
        }
    }

    public static let privacyReason = "macOS privacy protection; needs Full Disk Access for your terminal"

    enum Permission: Equatable {
        case user
        case root
        case nobody(String)
    }

    /// Who may move `path` out of its folder.
    static func permission(_ path: String, _ st: stat) -> Permission {
        if st.st_flags & (UInt32(UF_IMMUTABLE) | UInt32(SF_IMMUTABLE)) != 0 { return .nobody("locked") }
        let parent = Paths.parent(path)
        // Moving a folder rewrites its ".." entry, so the folder itself must be writable too.
        let targets = (st.st_mode & S_IFMT) == S_IFDIR ? [parent, path] : [parent]
        for target in targets where access(target, W_OK) != 0 {
            return permission(forAccessError: errno)
        }
        // In a sticky folder (like /tmp) only the owner of the item or of the folder may move it.
        var parentStat = stat()
        if lstat(parent, &parentStat) == 0, parentStat.st_mode & S_ISVTX != 0,
           st.st_uid != getuid(), parentStat.st_uid != getuid() {
            return .root
        }
        return .user
    }

    /// What a failed `access(W_OK)` means. EACCES: the file permissions say no, which root gets past.
    /// EPERM: macOS itself says no (privacy protection or a lock), and EROFS: a read-only volume
    /// (a mounted .dmg); sudo from a terminal gets past neither.
    static func permission(forAccessError error: Int32) -> Permission {
        switch error {
        case EPERM: .nobody(privacyReason)
        case EROFS: .nobody("read-only volume")
        default: .root
        }
    }

    /// "3 items, 1.2 MB"
    static func describe(_ items: [Item]) -> String {
        "\(count(items.count)), \(Size.format(items.reduce(0) { $0 + $1.size }))"
    }

    static func count(_ n: Int) -> String {
        n == 1 ? "1 item" : "\(n) items"
    }

    private static func pad(_ text: String) -> String {
        String(repeating: " ", count: max(0, 8 - text.count)) + text
    }
}
