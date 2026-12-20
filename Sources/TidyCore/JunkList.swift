import Foundation

/// What `junk` offers, grouped and measured, and the plan for what's chosen from it: the same for the command and
/// a GUI. Finding and planning only read.
public struct JunkList: Sendable {
    /// Caches & logs, Dev junk, Large & old per folder, Orphans; each item with its label and whether it starts ticked.
    public private(set) var groups: [ReviewList.Group]
    /// Not in the list: macOS privacy protection keeps taydic out of these (no Full Disk Access).
    public let privacyProtected: [String]
    /// Not in the list: System Integrity Protection, nothing can move these.
    public let sipProtected: [String]
    /// How many large files aren't in the list: it has the biggest ones (`JunkOptions.largeLimit`).
    public let largeLeftOut: Int
    /// Why Homebrew's answer is missing or incomplete, or nil: then no orphan has high confidence.
    public let brewProblem: String?
    /// What `withoutSudo` took out of the list.
    public private(set) var sudoLeftOut: [String] = []
    /// The orphans and their confidence, by path.
    let orphans: [String: String]
    let home: String

    /// Looks for junk in `categories`, and measures it. It reads the whole home folder for `.large` and `.dev`.
    public static func find(_ categories: Set<JunkCategory>, options: JunkOptions) -> JunkList {
        JunkList(Junk.find(categories, options: options), options: options)
    }

    /// Measures what `Junk.find` found, for the command, which says so in between.
    package init(_ found: Junk.Found, options: JunkOptions) {
        self.init(found, options: options, home: Paths.home)
    }

    init(_ found: Junk.Found, options: JunkOptions, home: String) {
        var order: [String] = []
        var items: [String: [ReviewList.Item]] = [:]
        var privacyProtected: [String] = []
        var sipProtected: [String] = []
        var orphans: [String: String] = [:]
        for junk in found.items {
            guard let planned = RemovalPlan(paths: [junk.path], home: home).items.first else { continue }
            switch planned.status {
            case .trash, .sudo:
                if items[junk.group] == nil { order.append(junk.group) }
                items[junk.group, default: []].append(ReviewList.Item(
                    path: planned.path, size: planned.size, label: junk.label, needsSudo: planned.status == .sudo,
                    checked: junk.checked))
                if let note = junk.note { orphans[planned.path] = note }
            case .blocked(RemovalPlan.privacyReason):
                privacyProtected.append(planned.path)
            case .blocked(Denylist.sipReason):
                sipProtected.append(planned.path)
            case .blocked, .missing:
                break
            }
        }
        groups = order.sorted { (Junk.rank($0), $0) < (Junk.rank($1), $1) }.map { title in
            ReviewList.Group(title: title, detail: Junk.detail(for: title, options: options), items: items[title] ?? [])
        }
        self.privacyProtected = privacyProtected
        self.sipProtected = sipProtected
        largeLeftOut = found.largeLeftOut
        brewProblem = found.brewProblem
        self.orphans = orphans
        self.home = home
    }

    /// Every path in the list, ticked or not.
    public var paths: [String] { groups.flatMap { $0.items.map(\.path) } }

    /// The same list without what needs administrator rights (named in `sudoLeftOut`), for a GUI: one sure item that
    /// needs root, and `Remover.execute` refuses the whole plan.
    public func withoutSudo() -> JunkList {
        var list = self
        list.sudoLeftOut += groups.flatMap { $0.items.filter(\.needsSudo).map(\.path) }
        list.groups = groups.map { group in
            ReviewList.Group(title: group.title, detail: group.detail, items: group.items.filter { !$0.needsSudo })
        }.filter { !$0.items.isEmpty }
        return list
    }

    /// The plan for `selected`: what's ticked, also in a GUI. Anything else is left out. Not for all of `paths`, as
    /// with `UninstallList`: a large file can lie in a cache folder that's in the list too, and goes along with it.
    /// The orphans get a block and a question of their own.
    public func plan(for selected: [String]) -> RemovalPlan {
        let known = Set(paths)
        let chosen = selected.filter(known.contains)
        return RemovalPlan(paths: chosen, doubtful: [.orphans(orphans.filter { chosen.contains($0.key) })], home: home)
    }
}
