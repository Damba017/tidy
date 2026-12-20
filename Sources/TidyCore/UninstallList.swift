import Foundation

/// What `uninstall` offers for one or more apps, and the plan for what's chosen from it: the same for the
/// command and a GUI. Finding and planning only read. Quit the apps first: an app that quits rewrites its
/// settings file, and the plan would then be about the old one.
public struct UninstallList: Sendable {
    public let apps: [App]
    /// Per app: its bundle plus everything it left behind, with each item's label and whether it starts ticked.
    public let groups: [ReviewList.Group]
    /// Not in the list: macOS privacy protection keeps taydic out of these (no Full Disk Access).
    public let privacyProtected: [String]
    /// Not in the list: System Integrity Protection, nothing can move these.
    public let sipProtected: [String]
    /// What of the helpers' files stayed, and why (see `Helpers`): whole sentences.
    public let kept: [String]
    /// Not in the list: what taydic doesn't remove itself, and why (see `find(for:)` with candidates): whole sentences.
    public private(set) var refused: [String] = []
    /// The helper of each of its helpers' files, by path.
    let helperNotes: [String: String]
    let home: String

    /// Looks for what the apps among `candidates` left behind on this Mac. Homebrew's packages and an app that may
    /// be Homebrew's (`.unknown`) are refused: nothing of them is in the list, nor in its plan.
    public static func find(for candidates: [Candidate]) -> UninstallList {
        find(for: candidates, home: Paths.home, find: Leftovers.find(for:))
    }

    static func find(for candidates: [Candidate], home: String,
                     find: (App) -> (leftovers: [Leftover], notes: [String: String], kept: [String])) -> UninstallList {
        var list = UninstallList(apps: candidates.filter { $0.refusal == nil }.compactMap(\.app), home: home, find: find)
        list.refused = candidates.compactMap(\.refusal)
        return list
    }

    /// Same, with the home folder and the search passed in. No defaults on purpose, for the tests.
    init(apps: [App], home: String, find: (App) -> (leftovers: [Leftover], notes: [String: String], kept: [String])) {
        var groups: [ReviewList.Group] = []
        var privacyProtected: [String] = []
        var sipProtected: [String] = []
        var kept: [String] = []
        var notes: [String: String] = [:]
        for app in apps {
            let found = find(app)
            let one = ReviewList.group(
                title: app.name, detail: "\(app.source.rawValue) · \(Paths.display(app.path))",
                entries: [(app.path, "app", true)] + found.leftovers.map { ($0.path, $0.match.label, $0.checkedByDefault) },
                home: home)
            groups.append(one.group)
            privacyProtected += one.privacyProtected
            sipProtected += one.sipProtected
            kept += found.kept
            notes.merge(found.notes) { first, _ in first }
        }
        self.apps = apps
        self.groups = groups
        self.privacyProtected = privacyProtected
        self.sipProtected = sipProtected
        self.kept = kept
        helperNotes = notes
        self.home = home
    }

    /// Every path in the list, ticked or not.
    public var paths: [String] { groups.flatMap { $0.items.map(\.path) } }

    /// The plan for `selected`, paths from the list. The command plans only what's ticked; a GUI plans all of
    /// `paths`, shows that plan and passes what's ticked to `Remover.execute`.
    /// The fuzzy matches, the dotfiles and the helpers' files get a block and a question each, and so does
    /// resetting the privacy permissions of each app that goes (the plan drops the others).
    public func plan(for selected: [String]) -> RemovalPlan {
        plan(for: selected, others: { Leftovers.otherApps(than: $0) })
    }

    /// Same, with the other apps on this Mac passed in.
    func plan(for selected: [String], others: (App) -> [App]) -> RemovalPlan {
        func labelled(_ match: Leftover.Match) -> [String] {
            groups.flatMap { $0.items.filter { $0.label == match.label }.map(\.path) }
        }
        let helpers = Set(labelled(.helper))
        let notes = Dictionary(helperNotes.map { (Paths.normalize($0.key), $0.value) }) { first, _ in first }
            .filter { helpers.contains($0.key) }
        return RemovalPlan(paths: selected,
                           doubtful: [.fuzzy(labelled(.fuzzy)), .dotfiles(labelled(.dotfile)), .helpers(notes)],
                           privacy: apps.compactMap { Tccutil.reset(for: $0, others: others($0)) },
                           apps: apps.map(\.path), home: home)
    }
}

extension Candidate {
    /// Why taydic never removes this itself, or nil when it's an app it can.
    public var refusal: String? {
        switch source {
        case .brewCask, .brewFormula: "\(name) is Homebrew's (\(package?.name ?? name)): brew removes it."
        case .unknown: "\(name) can't be uninstalled now: it may be Homebrew's. " + (unknownReason ?? "")
        case .appStore, .manual: nil
        }
    }
}
