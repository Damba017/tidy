import Foundation

/// Removing for a GUI: it shows the plan, lets the user tick everything, asks once, and then calls `execute`.
extension Remover {
    /// What the user ticked. Nothing is ticked by itself.
    public struct Selection: Sendable, Equatable {
        /// The items to move, by their exact path in the plan. A launch agent's plist always has its launchd
        /// job stopped first (the plan says so), like in the command.
        public var paths: Set<String>
        /// The apps whose privacy permissions are reset too (`PrivacyReset.app`): a choice of its own, off by default.
        public var resetPrivacy: Set<String>

        public init(paths: Set<String> = [], resetPrivacy: Set<String> = []) {
            self.paths = paths
            self.resetPrivacy = resetPrivacy
        }
    }

    /// How every selected path went.
    public struct Report: Sendable {
        public enum Outcome: Sendable, Equatable {
            case moved(to: String)
            /// Only in a dry run.
            case wouldMove
            /// Never tried: it needs administrator rights, is protected, wasn't there, or its app stayed.
            case skipped(String)
            /// Tried, but it stayed; also when it changed since the plan was made.
            case failed(String)
            /// Never in the plan, so never touched.
            case refused(String)
        }

        public struct Item: Sendable, Equatable {
            public let path: String
            public let size: Int64
            public let outcome: Outcome
            /// How stopping its launchd job and resetting its privacy permissions went, for the items that have one.
            public var job: String?
            public var privacy: String?
        }

        /// Why nothing at all was done, or nil.
        public internal(set) var stopped: String?
        public internal(set) var items: [Item] = []
        /// Privacy resets that were ticked but couldn't be run or failed, and why.
        public internal(set) var privacyProblems: [String] = []
        /// Why the log couldn't be written, or nil.
        public internal(set) var logProblem: String?

        public var moved: [Item] { items.filter { if case .moved = $0.outcome { true } else { false } } }
        public var bytes: Int64 { moved.reduce(0) { $0 + $1.size } }
    }

    /// Moves what's `selected` in `plan` to the Trash, with the same steps per item as `run`, and asks nothing:
    /// the caller has shown the plan and got a yes. Only exact paths of items in the plan; any other path is
    /// refused and logged. Never uses sudo: what needs it is skipped, and so is a launch daemon's plist, whose job
    /// only root can stop. Does nothing at all when a sure item in the plan needs root, selected or not: that
    /// would be half an uninstall, so it's for `taydic` in Terminal (one plan per app, then). Nor while a selected
    /// app is still running, or when the home folder isn't the real one (a sandboxed app): the denylist would then
    /// protect the wrong folders.
    /// In the plan of an uninstall (`UninstallList`) a selected app goes first, and when it stays, for whatever
    /// reason, the rest of the plan is skipped: its leftovers never go without it.
    /// It blocks until it's done, so don't call it on the main thread.
    /// With `dryRun` it checks everything and changes nothing: nothing is moved, stopped, reset or logged.
    public static func execute(_ plan: RemovalPlan, selected: Selection, dryRun: Bool) -> Report {
        execute(plan, selected: selected, dryRun: dryRun, accountHome: Paths.accountHome, runningApps: RunningApps.bundles,
                processes: RunningApps.processPaths, log: .standard, launchctl: Launchctl.run, tccutil: Tccutil.run,
                trashItem: Trash.system)
    }

    /// Same, with everything it touches passed in. No defaults on purpose: tests must name their fakes.
    static func execute(
        _ plan: RemovalPlan,
        selected: Selection,
        dryRun: Bool,
        accountHome: String?,
        runningApps: () -> [(id: String, path: String)],
        processes: () -> [String],
        log: Log,
        launchctl: ([String]) -> (status: Int32, message: String),
        tccutil: ([String]) -> (status: Int32, message: String),
        trashItem: (String) throws -> String
    ) -> Report {
        var report = Report()
        func record(_ write: () throws -> Void) {
            guard !dryRun else { return }
            do { try write() } catch { report.logProblem = report.logProblem ?? "\(error)" }
        }
        guard let accountHome, Paths.normalize(accountHome) == Paths.normalize(plan.home) else {
            report.stopped = "the home folder is \(plan.home), not the one of your account; is App Sandbox on?"
            return report
        }

        let planned = Set(plan.items.map(\.path))
        for path in selected.paths.subtracting(planned).sorted() {
            report.items.append(.init(path: path, size: 0, outcome: .refused("not in the plan")))
            record { try log.failed(path, error: "refused (not in the plan)", sudo: false) }
        }
        let resets = Set(plan.privacy.map(\.app)).intersection(selected.paths)
        for app in selected.resetPrivacy.subtracting(resets).sorted() {
            report.privacyProblems.append("\(app): refused (no reset in the plan, or the app itself isn't selected)")
            record { try log.failed(app, error: "privacy permissions: refused (no reset in the plan, or the app isn't selected)", sudo: false) }
        }

        // Never half an uninstall. Whatever is selected: leaving the root item out of it doesn't make it whole.
        // A doubtful item that needs root is only a guess: it doesn't count, and is skipped below.
        let root = plan.root
        guard root.isEmpty else {
            report.stopped = "\(root.map { Paths.display($0.path) }.joined(separator: ", ")) "
                + "\(root.count == 1 ? "needs" : "need") administrator rights (sudo); use taydic in Terminal"
            return report
        }

        /// Whether an app that this plan uninstalls goes with `path`: the app itself, or a folder it's in.
        func takesApp(_ path: String) -> Bool { plan.apps.contains { $0 == path || $0.hasPrefix(path + "/") } }
        // The app first, then in the order of `run`: the sure items, then each doubtful block; then what only gets a reason.
        var seen = Set<String>()
        let ordered = (plan.sure + plan.doubtful.flatMap(\.items) + plan.items)
            .filter { selected.paths.contains($0.path) && seen.insert($0.path).inserted }
        let items = ordered.filter { takesApp($0.path) } + ordered.filter { !takesApp($0.path) }
        // Also an app that itself would be skipped (root): its other files may be in the selection.
        let running = runningNames(of: items.map(\.path), runningApps: runningApps(), processes: processes())
        guard running.isEmpty else {
            report.stopped = "\(running.joined(separator: ", ")) \(running.count == 1 ? "is" : "are") still running"
            return report
        }

        // The selected app that stays; nothing more is tried then. One that was refused above stays too.
        var stayed = plan.apps.first { selected.paths.contains($0) && !planned.contains($0) }
        for item in items {
            func add(_ outcome: Report.Outcome, _ step: Step = Step()) {
                report.items.append(.init(path: item.path, size: item.size, outcome: outcome,
                                          job: step.job?.trimmingCharacters(in: .whitespaces),
                                          privacy: step.reset?.line.trimmingCharacters(in: .whitespaces)))
                switch outcome {
                case .moved, .wouldMove: break
                case .skipped, .failed, .refused: if stayed == nil, takesApp(item.path) { stayed = item.path }
                }
            }
            switch item.status {
            case .sudo:
                add(.skipped("needs administrator rights"))
            case .blocked(let reason):
                add(.skipped("protected: \(reason)"))
            case .missing:
                add(.skipped("not found"))
            case .trash where Launchctl.domain(of: item.path) == .system:
                add(.skipped("only an administrator can stop its launchd job"))
            case .trash where stayed != nil:
                add(.skipped("\(((stayed ?? "") as NSString).lastPathComponent) itself can't be moved"))
            case .trash where dryRun:
                do {
                    try plan.check(item)
                    add(.wouldMove)
                } catch {
                    add(.failed("\(error)"))
                }
            case .trash:
                let step = trashOne(item, of: plan, resetPrivacy: selected.resetPrivacy.contains(item.path), log: log,
                                    launchctl: launchctl, tccutil: tccutil, trashItem: trashItem, record: record)
                if let reset = step.reset, !reset.ok {
                    report.privacyProblems.append("\(item.path): \(reset.line.trimmingCharacters(in: .whitespaces))")
                }
                if let destination = step.destination {
                    record { try log.moved(item.path, size: item.size, to: destination, sudo: false) }
                    add(.moved(to: destination), step)
                } else {
                    let error = step.error ?? TidyError("not moved")
                    record { try log.failed(item.path, error: error.detail ?? error.description, sudo: false) }
                    add(.failed(error.description), step)
                }
            }
        }
        return report
    }

    /// The names of the apps among `paths` that are still running: opened from there, or another copy with the
    /// same bundle ID (it uses the same files), or the app's own executable as a plain process.
    static func runningNames(of paths: [String], runningApps: [(id: String, path: String)], processes: [String]) -> [String] {
        let openPaths = Set(runningApps.map { Paths.normalize($0.path) })
        let openIDs = Set(runningApps.map { $0.id.lowercased() })
        let programs = Set(processes.map(Paths.normalize))
        return paths.filter { path in
            if openPaths.contains(path) { return true }  // whatever its Info.plist says, if it has one
            guard AppFinder.isAppBundle(path), let app = AppFinder.load(path) else { return false }
            return app.bundleID.map { openIDs.contains($0.lowercased()) } ?? false
                || app.executable.map { programs.contains(path + "/Contents/MacOS/" + $0) } ?? false
        }.map { (($0 as NSString).lastPathComponent as NSString).deletingPathExtension }
    }
}
