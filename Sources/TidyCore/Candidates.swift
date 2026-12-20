import Foundation

/// One thing `taydic uninstall` can remove, with how it was installed. The tool decides the source,
/// never the user: a .app that belongs to a cask is one candidate, labelled Homebrew cask.
public struct Candidate: Sendable, Equatable {
    public enum Source: String, Sendable {
        case appStore = "App Store"
        case manual = "manual"
        case brewCask = "Homebrew cask"
        case brewFormula = "Homebrew formula"
        /// Maybe Homebrew's, but taydic couldn't find out (see `unknownReason`): never removed.
        case unknown = "unknown"
    }

    public let source: Source
    public let app: App?
    public let package: BrewPackage?
    /// Only for `.unknown`: why taydic can't tell whether a cask installed it, in whole sentences.
    public let unknownReason: String?

    public var name: String { app?.name ?? package?.name ?? "" }
    public var path: String { app?.path ?? package.map(Brew.location) ?? "" }

    /// Every name it goes by: the app's names plus the brew package name.
    public var names: [String] {
        var seen = Set<String>()
        return ((app?.names ?? []) + [package?.name].compactMap { $0 }).filter { seen.insert($0.lowercased()).inserted }
    }

    init(app: App) {
        self.init(app: app, unknownReason: nil)
    }

    /// An app no cask is known to have installed. With an `unknownReason` one may have all the same, unless it has
    /// an App Store receipt.
    init(app: App, unknownReason: String?) {
        let fromAppStore = app.source == .appStore
        source = fromAppStore ? .appStore : unknownReason == nil ? .manual : .unknown
        self.unknownReason = fromAppStore ? nil : unknownReason
        self.app = app
        package = nil
    }

    init(package: BrewPackage, app: App? = nil) {
        source = package.kind == .cask ? .brewCask : .brewFormula
        self.app = app
        self.package = package
        unknownReason = nil
    }
}

public enum Candidates {
    /// Everything `uninstall` knows about, and what Homebrew didn't tell.
    public struct Found: Sendable {
        /// Apps and packages, by name. Every app of a cask is one of these, with the same `package`.
        public let list: [Candidate]
        /// Why brew's answer is missing or incomplete, or nil. Always nil without Homebrew.
        public let brewProblem: String?
        /// Why the apps that aren't known to be a cask's are `.unknown`, or nil: brew's answer about its casks is
        /// missing or incomplete, or a cask has an installer of its own and its app can't be found.
        public let unknownReason: String?
        /// Why brew's formulae aren't in the list, or nil.
        public let formulaeProblem: String?
        let packages: [BrewPackage]

        /// The other apps of the cask `candidate` belongs to: brew removes them along with it.
        package func others(with candidate: Candidate) -> [App] {
            guard let package = candidate.package else { return [] }
            return list.filter { $0.package == package && $0.app != candidate.app }.compactMap(\.app)
        }
    }

    /// Installed apps plus, when brew is there, its formulae and casks (read-only queries).
    public static func all() -> Found {
        find(apps: AppFinder.installedApps(), brew: Brew.inventory(), home: Paths.home, pkgutil: Leftovers.pkgutil)
    }

    /// Same, with the apps, brew's answer and `pkgutil` passed in.
    static func find(apps: [App], brew: BrewInventory, home: String, pkgutil: ([String]) -> String) -> Found {
        var list: [Candidate] = []
        var caskApps = Set<String>()
        var unclear: [String] = []
        for package in brew.packages {
            let found = CaskApps.find(package, among: apps, byName: true, home: home, pkgutil: pkgutil)
            if !found.complete { unclear.append(package.name) }
            let own = found.apps.filter { caskApps.insert($0.path).inserted }
            list += own.isEmpty ? [Candidate(package: package)] : own.map { Candidate(package: package, app: $0) }
        }
        let noApp = unclear.isEmpty ? nil
            : "The \(unclear.count == 1 ? "cask" : "casks") \(unclear.joined(separator: ", ")) (Homebrew) "
                + "\(unclear.count == 1 ? "has an installer of its own" : "have installers of their own"), "
                + "and taydic can't find which app \(unclear.count == 1 ? "it" : "they") installed."
        let reasons = [brew.casksProblem, noApp].compactMap { $0 }
        let reason = reasons.isEmpty ? nil : reasons.joined(separator: " ")
        list += apps.filter { !caskApps.contains($0.path) }.map { Candidate(app: $0, unknownReason: reason) }
        return Found(list: list.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending },
                     brewProblem: brew.problem, unknownReason: reason, formulaeProblem: brew.formulaeProblem, packages: brew.packages)
    }

    /// What a path to an app bundle (e.g. one outside /Applications) stands for: the cask that owns it,
    /// or else the app itself, `.unknown` when it may be a cask's. Nil for anything that isn't an app bundle.
    package static func app(at path: String, in found: Found) -> Candidate? {
        app(at: path, in: found, home: Paths.home, pkgutil: Leftovers.pkgutil)
    }

    static func app(at path: String, in found: Found, home: String, pkgutil: ([String]) -> String) -> Candidate? {
        let path = Paths.normalize(path)
        guard AppFinder.isAppBundle(path), let app = AppFinder.load(path) else { return nil }
        if let known = found.list.first(where: { $0.app?.path == app.path }) { return known }
        // A cask may have put it outside the folders taydic looks in (brew's --appdir). Only at the very path brew
        // gives: another copy by that name (a download, say) isn't the cask's.
        for package in found.packages where !found.list.contains(where: { $0.package == package && $0.app != nil }) {
            if !CaskApps.find(package, among: [app], byName: false, home: home, pkgutil: pkgutil).apps.isEmpty {
                return Candidate(package: package, app: app)
            }
        }
        return Candidate(app: app, unknownReason: found.unknownReason)
    }

    /// Candidates that match `query`, ignoring case: exact name or bundle ID matches if there are any,
    /// otherwise every candidate with `query` somewhere in one of its names. The apps of one cask are one match:
    /// brew removes them together.
    package static func matches(_ query: String, in candidates: [Candidate]) -> [Candidate] {
        let query = query.lowercased()
        let exact = candidates.filter { candidate in
            candidate.names.contains { $0.lowercased() == query } || candidate.app?.bundleID?.lowercased() == query
        }
        let found = exact.isEmpty
            ? candidates.filter { candidate in candidate.names.contains { $0.lowercased().contains(query) } } : exact
        var seen: [BrewPackage] = []
        return found.filter { candidate in
            guard let package = candidate.package else { return true }
            if seen.contains(package) { return false }
            seen.append(package)
            return true
        }
    }
}
