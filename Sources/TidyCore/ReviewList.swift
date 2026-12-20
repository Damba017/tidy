import Foundation

/// The grouped, checkable list shown before anything is removed (shared by uninstall and junk).
/// Pure state: the terminal UI draws it and feeds it keys.
public struct ReviewList: Sendable {
    public struct Item: Sendable {
        public let path: String
        public let size: Int64
        /// Why it's in the list, e.g. "bundle ID", "fuzzy", "app".
        public let label: String
        public let needsSudo: Bool
        public var checked: Bool

        public init(path: String, size: Int64, label: String, needsSudo: Bool, checked: Bool) {
            self.path = path
            self.size = size
            self.label = label
            self.needsSudo = needsSudo
            self.checked = checked
        }
    }

    public struct Group: Sendable {
        public let title: String
        public let detail: String
        public var items: [Item]
        public var expanded: Bool

        public init(title: String, detail: String, items: [Item]) {
            self.title = title
            self.detail = detail
            self.items = items
            expanded = items.count <= 5  // small groups start open
        }

        public enum State { case all, some, none }

        public var state: State {
            let checked = items.filter(\.checked).count
            return checked == items.count ? .all : checked == 0 ? .none : .some
        }

        public var checkedSize: Int64 { items.filter(\.checked).reduce(0) { $0 + $1.size } }
        public var needsSudo: Bool { items.contains(where: \.needsSudo) }
    }

    public enum Row: Equatable, Sendable {
        case group(Int)
        case item(Int, Int)
    }

    public private(set) var groups: [Group]
    public private(set) var cursor = 0
    /// `/` search: only matching items (and their groups, opened) are shown. Checks are kept.
    public private(set) var search = ""

    public init(groups: [Group]) {
        self.groups = groups.filter { !$0.items.isEmpty }
    }

    /// What's on screen: each group header, followed by its items when it's expanded.
    /// While searching: only groups with matches, opened, with just the matching items.
    public var rows: [Row] {
        groups.indices.flatMap { g -> [Row] in
            if search.isEmpty {
                return [Row.group(g)] + (groups[g].expanded ? groups[g].items.indices.map { Row.item(g, $0) } : [])
            }
            let hits = matches(in: g)
            return hits.isEmpty ? [] : [Row.group(g)] + hits.map { Row.item(g, $0) }
        }
    }

    /// Items of group `g` the search matches (on path, label or the group's name), all of them when not searching.
    public func matches(in g: Int) -> [Int] {
        guard !search.isEmpty else { return Array(groups[g].items.indices) }
        if groups[g].title.localizedCaseInsensitiveContains(search) { return Array(groups[g].items.indices) }
        return groups[g].items.indices.filter {
            groups[g].items[$0].path.localizedCaseInsensitiveContains(search)
                || groups[g].items[$0].label.localizedCaseInsensitiveContains(search)
        }
    }

    public var matchCount: Int { groups.indices.reduce(0) { $0 + matches(in: $1).count } }

    /// Changes the search; the cursor stays on the same row when it's still shown.
    public mutating func setSearch(_ text: String) {
        let row = current
        search = text
        cursor = row.flatMap { rows.firstIndex(of: $0) } ?? 0
    }

    /// Tab / ⇧Tab: the next or previous group's header, going round at the ends.
    /// From an item, ⇧Tab goes to its own header first.
    public mutating func jumpToGroup(forward: Bool) {
        let headers = rows.indices.filter { if case .group = rows[$0] { true } else { false } }
        guard let first = headers.first, let last = headers.last else { return }
        cursor = forward ? headers.first { $0 > cursor } ?? first : headers.last { $0 < cursor } ?? last
    }

    public var current: Row? { rows.indices.contains(cursor) ? rows[cursor] : nil }

    public var selectedPaths: [String] {
        groups.flatMap { $0.items.filter(\.checked).map(\.path) }
    }

    public var selectedSize: Int64 { groups.reduce(0) { $0 + $1.checkedSize } }

    public mutating func move(by offset: Int) {
        cursor = max(0, min(rows.count - 1, cursor + offset))
    }

    /// Space: one item, or the whole group when on its header.
    public mutating func toggle() {
        switch current {
        case .group(let g): toggleGroup(g)
        case .item(let g, let i): groups[g].items[i].checked.toggle()
        case nil: break
        }
    }

    /// `a`: all items of the group the cursor is in, from the header or from any item.
    public mutating func toggleAllInGroup() {
        switch current {
        case .group(let g), .item(let g, _): toggleGroup(g)
        case nil: break
        }
    }

    /// →
    public mutating func expand() {
        switch current {
        case .group(let g), .item(let g, _): groups[g].expanded = true
        case nil: break
        }
    }

    /// ←: collapses the group, or from an item jumps to its header first.
    public mutating func collapse() {
        switch current {
        case .group(let g):
            groups[g].expanded = false
            cursor = min(cursor, rows.count - 1)
        case .item(let g, _):
            if let header = rows.firstIndex(of: .group(g)) { cursor = header }
        case nil: break
        }
    }

    /// All checked → none, otherwise → all. While searching, only the matching items:
    /// what you can't see never changes.
    private mutating func toggleGroup(_ g: Int) {
        let shown = matches(in: g)
        let check = !shown.allSatisfy { groups[g].items[$0].checked }
        for i in shown { groups[g].items[i].checked = check }
    }
}

extension ReviewList {
    /// One group of the list from these paths (shared by uninstall and leftovers).
    /// Protected or missing paths never make it into the list; the ones macOS privacy protection
    /// keeps taydic out of, and the ones SIP protects, are returned separately so the user hears about them.
    package static func group(title: String, detail: String, entries: [(path: String, label: String, checked: Bool)])
        -> (group: Group, privacyProtected: [String], sipProtected: [String]) {
        group(title: title, detail: detail, entries: entries, home: Paths.home)
    }

    static func group(title: String, detail: String, entries: [(path: String, label: String, checked: Bool)], home: String)
        -> (group: Group, privacyProtected: [String], sipProtected: [String]) {
        var items: [Item] = []
        var privacyProtected: [String] = []
        var sipProtected: [String] = []
        for (path, label, checked) in entries {
            guard let planned = RemovalPlan(paths: [path], home: home).items.first else { continue }
            switch planned.status {
            case .trash, .sudo:
                items.append(Item(path: planned.path, size: planned.size, label: label,
                                  needsSudo: planned.status == .sudo, checked: checked))
            case .blocked(RemovalPlan.privacyReason):
                privacyProtected.append(planned.path)
            case .blocked(Denylist.sipReason):
                sipProtected.append(planned.path)
            case .blocked, .missing:
                break
            }
        }
        return (Group(title: title, detail: detail, items: items), privacyProtected, sipProtected)
    }
}

/// The list for `taydic uninstall` without names (apps and brew packages): type to filter, space to select.
public struct AppPicker: Sendable {
    public let candidates: [Candidate]
    public private(set) var filter = ""
    public private(set) var selected = Set<String>()  // candidate paths; kept while the filter changes
    public private(set) var cursor = 0

    public init(candidates: [Candidate]) {
        self.candidates = candidates
    }

    public var visible: [Candidate] {
        guard !filter.isEmpty else { return candidates }
        return candidates.filter { candidate in candidate.names.contains { $0.localizedCaseInsensitiveContains(filter) } }
    }

    public mutating func type(_ character: Character) {
        filter.append(character)
        cursor = 0
    }

    public mutating func backspace() {
        if !filter.isEmpty { filter.removeLast() }
        cursor = 0
    }

    public mutating func move(by offset: Int) {
        cursor = max(0, min(visible.count - 1, cursor + offset))
    }

    public mutating func toggle() {
        let shown = visible
        guard shown.indices.contains(cursor) else { return }
        let path = shown[cursor].path
        if selected.remove(path) == nil { selected.insert(path) }
    }

    /// What Enter means: the selected ones, or the highlighted one when nothing is selected.
    public var chosen: [Candidate] {
        if !selected.isEmpty { return candidates.filter { selected.contains($0.path) } }
        let shown = visible
        return shown.indices.contains(cursor) ? [shown[cursor]] : []
    }
}
