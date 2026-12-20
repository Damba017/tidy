import Foundation
import Testing
@testable import TidyCore

// Remover.execute (a GUI's way in), the same-item check and the running program, all on fixtures with fakes.

/// Runs `execute` inside a fixture: fake Trash, launchctl and tccutil, log in the fixture, nothing running.
private func execute(_ plan: RemovalPlan, _ paths: [String], reset: Set<String> = [], in fx: Fixture, _ t: Transcript,
                     dryRun: Bool = false, home: String? = nil, apps: [(id: String, path: String)] = [],
                     processes: [String] = [], failing: Set<String> = []) -> Remover.Report {
    Remover.execute(
        plan, selected: .init(paths: Set(paths), resetPrivacy: reset), dryRun: dryRun, accountHome: home ?? fx.home,
        runningApps: { apps }, processes: { processes }, log: fx.log, launchctl: t.launchctl, tccutil: t.tccutil,
        trashItem: { path in
            t.events.append("trash " + path)
            if failing.contains(path) { throw TidyError("macOS said no") }
            return try fx.trash(path)
        })
}

private func logText(_ fx: Fixture) -> String {
    (try? String(contentsOfFile: fx.log.path, encoding: .utf8)) ?? ""
}

/// The log's second column, in order: "bootout", "reset", "moved", "failed".
private func logged(_ fx: Fixture) -> [String] {
    logText(fx).split(separator: "\n").map { String($0.split(separator: "\t")[1]) }
}

private func makeApp(_ fx: Fixture, _ relative: String = "home/Applications/Foo.app", id: String = "com.example.foo") throws -> String {
    let app = try fx.folder(relative)
    try fx.file(relative + "/Contents/MacOS/Foo")
    let info: NSDictionary = ["CFBundleIdentifier": id, "CFBundleExecutable": "Foo"]
    try info.write(to: URL(fileURLWithPath: app + "/Contents/Info.plist"))
    return app
}

private func reset(_ app: String) -> RemovalPlan.PrivacyReset { .init(app: app, name: "Foo", bundleID: "com.example.foo") }

/// Another file with the same name in its place, with the first one kept so its inode can't be used again.
private func replace(_ path: String) throws {
    try FileManager.default.moveItem(atPath: path, toPath: path + ".old")
    try Data("new".utf8).write(to: URL(fileURLWithPath: path))
}

// MARK: - execute

@Test func executeDoesTheStepsOfRunInItsOrder() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let app = try makeApp(fx)
    let agent = try fx.file("home/Library/LaunchAgents/com.example.foo.plist")
    let dotfile = try fx.file("home/.config/foo")
    let fuzzy = try fx.file("home/Library/Caches/foolike")
    func plan() -> RemovalPlan {
        RemovalPlan(paths: [dotfile, fuzzy, app, agent], doubtful: [.fuzzy([fuzzy]), .dotfiles([dotfile])],
                    privacy: [reset(app)], home: fx.home)
    }
    let t = Transcript()

    let report = execute(plan(), [app, agent, fuzzy, dotfile], reset: [app], in: fx, t)

    let expected = ["tccutil reset All com.example.foo", "trash \(app)",
                    "launchctl bootout gui/\(getuid()) \(agent)", "trash \(agent)", "trash \(fuzzy)", "trash \(dotfile)"]
    #expect(t.events == expected)
    #expect(report.stopped == nil && report.moved.count == 4 && report.items.count == 4)
    #expect(report.items[0].privacy == "reset   privacy permissions of Foo")
    #expect(report.items[1].job == "stopped its launchd job")
    #expect(logged(fx) == ["reset", "moved", "bootout", "moved", "moved", "moved"])
    #expect(t.questions.isEmpty && t.sudoCalls.isEmpty)

    // The command, with yes to everything, on the same files in another fixture: the very same steps.
    let other = try Fixture()
    defer { other.remove() }
    let paths = try [other.file("home/.config/foo"), other.file("home/Library/Caches/foolike"), makeApp(other),
                     other.file("home/Library/LaunchAgents/com.example.foo.plist")]
    let cli = Transcript()
    cli.answer = true
    cli.choices = [.all, .all]
    _ = run(RemovalPlan(paths: paths, doubtful: [.fuzzy([paths[1]]), .dotfiles([paths[0]])], privacy: [reset(paths[2])],
                        home: other.home), in: other, cli)
    #expect(cli.events.map { $0.replacingOccurrences(of: other.root, with: fx.root) } == expected)
}

@Test func executeMovesOnlyWhatIsSelected() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let a = try fx.file("home/a")
    let b = try fx.file("home/b")
    let plan = RemovalPlan(paths: [a, b], home: fx.home)

    #expect(execute(plan, [], in: fx, Transcript()).items.isEmpty)
    #expect(Paths.exists(a) && Paths.exists(b))
    #expect(execute(plan, [a], in: fx, Transcript()).moved.map(\.path) == [a])
    #expect(Paths.exists(b) && fx.trashed() == ["a"])
}

@Test func noPrivacyResetUnlessItWasTickedForAnAppThatGoes() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let app = try makeApp(fx)
    let other = try fx.file("home/other")
    let plan = RemovalPlan(paths: [app, other], privacy: [reset(app)], home: fx.home)
    let t = Transcript()

    // Ticked for an app that isn't selected, and for something that has no reset: neither runs, both are logged.
    let refused = execute(plan, [other], reset: [app, other], in: fx, t)
    #expect(refused.privacyProblems.count == 2)
    #expect(logged(fx) == ["failed", "failed", "moved"])
    // Not ticked: the app goes without it.
    #expect(execute(plan, [app], in: fx, t).moved.count == 1)
    #expect(t.tccutilCalls.isEmpty)
}

@Test func aPathOutsideThePlanIsRefusedAndLogged() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let folder = try fx.folder("home/folder")
    let child = try fx.file("home/folder/child")
    let outside = try fx.file("home/outside")
    let t = Transcript()
    let plan = RemovalPlan(paths: [folder], home: fx.home)

    // Not even something inside a planned folder, its parent, or another spelling of the planned path.
    let paths = [child, outside, fx.home, folder + "/", folder + "/../folder"]
    let report = execute(plan, paths, in: fx, t)

    #expect(report.items.count == paths.count)
    #expect(report.items.allSatisfy { $0.outcome == .refused("not in the plan") })
    #expect(t.events.isEmpty && Paths.exists(child) && Paths.exists(outside))
    #expect(logged(fx) == paths.map { _ in "failed" } && logText(fx).contains("\t\(outside)\trefused (not in the plan)\t"))
}

@Test func executeSkipsWhatNeedsRootIsProtectedOrIsMissing() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let root = try fx.file("home/locked/root-owned")
    chmod(fx.home + "/locked", 0o555)
    defer { chmod(fx.home + "/locked", 0o755) }
    let daemon = try fx.file("home/Library/LaunchDaemons/com.example.plist")
    let keychains = try fx.folder("home/Library/Keychains")
    let gone = fx.home + "/gone"
    let fine = try fx.file("home/fine")
    let t = Transcript()

    // The root item is only a guess here; a sure one stops everything, see below.
    let report = execute(RemovalPlan(paths: [root, daemon, keychains, gone, fine], doubtful: [.fuzzy([root])], home: fx.home),
                         [root, daemon, keychains, gone, fine], in: fx, t)

    let outcomes = Dictionary(uniqueKeysWithValues: report.items.map { ($0.path, $0.outcome) })
    #expect(outcomes[root] == .skipped("needs administrator rights"))
    #expect(outcomes[daemon] == .skipped("only an administrator can stop its launchd job"))
    #expect(outcomes[keychains] == .skipped("protected: keychains"))
    #expect(outcomes[gone] == .skipped("not found"))
    #expect(t.events == ["trash \(fine)"])
    #expect([root, daemon, keychains].allSatisfy(Paths.exists))
}

@Test func executeNeverDoesHalfAnUninstall() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    // An app that's root's (like one from the App Store), and an ordinary app with a root leftover.
    let app = try makeApp(fx, "home/Store/Foo.app")
    let cache = try fx.file("home/Library/Caches/com.example.foo")
    let mine = try makeApp(fx, "home/Applications/Bar.app", id: "com.example.bar")
    let daemon = try fx.file("home/locked/com.example.bar.plist")
    for folder in ["/Store", "/locked"] { chmod(fx.home + folder, 0o555) }
    defer { for folder in ["/Store", "/locked"] { chmod(fx.home + folder, 0o755) } }
    let t = Transcript()

    for (paths, root) in [([app, cache], app), ([mine, daemon], daemon)] {
        let plan = RemovalPlan(paths: paths, privacy: [reset(paths[0])], home: fx.home)
        #expect(plan.root.map(\.path) == [root])
        // Also when the root item itself isn't selected, and in a dry run.
        for selected in [paths, paths.filter { $0 != root }] {
            for dryRun in [true, false] {
                let report = execute(plan, selected, reset: [], in: fx, t, dryRun: dryRun)
                #expect(report.stopped == "\(Paths.display(root)) needs administrator rights (sudo); use taydic in Terminal")
                #expect(report.items.isEmpty)
            }
        }
    }
    #expect(t.events.isEmpty && fx.trashed().isEmpty && [app, cache, mine, daemon].allSatisfy(Paths.exists))
}

@Test func executeRefusesProtectedPathsEvenIfThePlanSaysOtherwise() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let keychains = try fx.folder("home/Library/Keychains")
    let t = Transcript()

    let report = execute(RemovalPlan(items: [.init(path: keychains, size: 1, status: .trash)], home: fx.home), [keychains], in: fx, t)

    #expect(report.items.map(\.outcome) == [.failed("refused (keychains)")])
    #expect(t.events.isEmpty && Paths.exists(keychains))
}

@Test func executeDryRunChangesNothing() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let app = try makeApp(fx)
    let agent = try fx.file("home/Library/LaunchAgents/com.example.foo.plist")
    let changed = try fx.file("home/changed")
    let plan = RemovalPlan(paths: [app, agent, changed], privacy: [reset(app)], home: fx.home)
    try replace(changed)
    let t = Transcript()

    let report = execute(plan, [app, agent, changed, fx.home + "/outside"], reset: [app], in: fx, t, dryRun: true)

    #expect(report.items.filter { $0.outcome == .wouldMove }.count == 2)
    #expect(report.items.contains { $0.path == changed && $0.outcome == .failed("changed since the plan was made; try again") })
    #expect(t.events.isEmpty && Paths.exists(app) && Paths.exists(agent) && !Paths.exists(fx.log.path))
}

@Test func executeDoesNothingWhileASelectedAppRuns() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let app = try makeApp(fx)
    let cache = try fx.file("home/Library/Caches/com.example.foo")
    let plan = RemovalPlan(paths: [app, cache], home: fx.home)
    let t = Transcript()

    let reports = [
        execute(plan, [app, cache], in: fx, t, apps: [("com.other", app)]),                       // from there
        execute(plan, [app, cache], in: fx, t, apps: [("com.Example.Foo", "/elsewhere/Foo.app")]),  // another copy
        execute(plan, [app, cache], in: fx, t, processes: [app + "/Contents/MacOS/Foo"]),
    ]
    #expect(reports.allSatisfy { $0.stopped == "Foo is still running" && $0.items.isEmpty })
    #expect(t.events.isEmpty && Paths.exists(app) && Paths.exists(cache))

    // Without an Info.plist too, when it was opened from there.
    let bare = try fx.folder("home/Applications/Bare.app")
    #expect(execute(RemovalPlan(paths: [bare], home: fx.home), [bare], in: fx, t, apps: [("com.bare", bare)]).stopped != nil)

    // Another app running doesn't matter.
    #expect(execute(plan, [app, cache], in: fx, t, apps: [("com.other", "/x/Other.app")], processes: ["/bin/zsh"]).moved.count == 2)
}

@Test func executeDoesNothingWithTheWrongHome() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let file = try fx.file("home/a")
    let plan = RemovalPlan(paths: [file], home: fx.home)
    let t = Transcript()

    #expect(execute(plan, [file], in: fx, t, home: fx.root + "/real-home").stopped != nil)
    #expect(t.events.isEmpty && Paths.exists(file))
    #expect(Paths.accountHome.map(Paths.normalize) == Paths.normalize(Paths.home))  // not sandboxed here
}

@Test func executeSaysWhenTheLogCantBeWritten() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let file = try fx.file("home/a")
    try fx.folder("log")  // a folder where the log should be
    let report = execute(RemovalPlan(paths: [file], home: fx.home), [file], in: fx, Transcript())
    #expect(report.moved.count == 1 && report.logProblem != nil)
}

@Test func executeReportsAFailedMoveAndAFailedReset() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let app = try makeApp(fx)
    let t = Transcript()
    t.tccutilResult = (1, "tccutil: No such bundle identifier")
    let report = Remover.execute(
        RemovalPlan(paths: [app], privacy: [reset(app)], home: fx.home), selected: .init(paths: [app], resetPrivacy: [app]),
        dryRun: false, accountHome: fx.home, runningApps: { [] }, processes: { [] }, log: fx.log, launchctl: t.launchctl,
        tccutil: t.tccutil, trashItem: { _ in throw TidyError("short", detail: "the long story") })

    #expect(report.items.map(\.outcome) == [.failed("short")])
    #expect(report.privacyProblems.count == 1)
    #expect(logText(fx).contains("the long story") && report.moved.isEmpty && Paths.exists(app))
}

// MARK: - The app stays, so the rest stays

/// Foo.app with a launch agent, a cache, a fuzzy match and a dotfile, in a plan that uninstalls it; the app is last in it.
private struct Uninstall {
    let app, agent, cache, fuzzy, dotfile: String
    let home: String
    var rest: [String] { [agent, cache, fuzzy, dotfile] }
    var all: [String] { rest + [app] }
    /// What every leftover that's skipped for the app says.
    let reason = Remover.Report.Outcome.skipped("Foo.app itself can't be moved")

    init(_ fx: Fixture) throws {
        agent = try fx.file("home/Library/LaunchAgents/com.example.foo.plist")
        cache = try fx.file("home/Library/Caches/com.example.foo")
        fuzzy = try fx.file("home/Library/Caches/foolike")
        dotfile = try fx.file("home/.config/foo")
        app = try makeApp(fx)
        home = fx.home
    }

    func plan(_ paths: [String]? = nil) -> RemovalPlan {
        RemovalPlan(paths: paths ?? all, doubtful: [.fuzzy([fuzzy]), .dotfiles([dotfile])], privacy: [reset(app)],
                    apps: [app], home: home)
    }
}

@Test func theAppGoesBeforeItsLeftovers() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let foo = try Uninstall(fx)
    let t = Transcript()

    let dry = execute(foo.plan(), foo.all, in: fx, t, dryRun: true)
    #expect(dry.items.map(\.path) == [foo.app] + foo.rest && dry.items.allSatisfy { $0.outcome == .wouldMove })

    let report = execute(foo.plan(), foo.all, in: fx, t)
    #expect(report.moved.map(\.path) == [foo.app] + foo.rest)
    #expect(t.events.first == "trash \(foo.app)")
}

@Test func whenTheAppCantBeMovedNothingElseIsTouched() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let foo = try Uninstall(fx)
    let t = Transcript()

    let report = execute(foo.plan(), foo.all, in: fx, t, failing: [foo.app])

    #expect(report.stopped == nil && report.moved.isEmpty)
    #expect(report.items.map(\.path) == [foo.app] + foo.rest)
    #expect(report.items.map(\.outcome) == [.failed("macOS said no")] + foo.rest.map { _ in foo.reason })
    #expect(t.events == ["trash \(foo.app)"])  // no launchd job stopped either
    #expect(logged(fx) == ["failed"] && fx.trashed().isEmpty && foo.all.allSatisfy(Paths.exists))
}

@Test func whenTheAppChangedOrWentSinceThePlanNothingElseIsTouched() throws {
    for (replaced, why) in [(true, "changed since the plan was made; try again"), (false, "gone since the plan was made")] {
        let fx = try Fixture()
        defer { fx.remove() }
        let foo = try Uninstall(fx)
        let plan = foo.plan()
        try FileManager.default.moveItem(atPath: foo.app, toPath: foo.app + ".old")
        if replaced { _ = try makeApp(fx) }
        let t = Transcript()

        // A dry run says the same.
        for dryRun in [true, false] {
            let report = execute(plan, foo.all, reset: [foo.app], in: fx, t, dryRun: dryRun)
            #expect(report.items.map(\.path) == [foo.app] + foo.rest)
            #expect(report.items.map(\.outcome) == [.failed(why)] + foo.rest.map { _ in foo.reason })
        }
        #expect(t.events.isEmpty && foo.rest.allSatisfy(Paths.exists))
    }
}

@Test func whenTheAppIsProtectedMissingOrNotInThePlanNothingElseIsTouched() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let foo = try Uninstall(fx)
    let t = Transcript()
    func check(_ plan: RemovalPlan, _ outcome: Remover.Report.Outcome) {
        for dryRun in [true, false] {
            let report = execute(plan, foo.all, in: fx, t, dryRun: dryRun)
            #expect(report.items.map(\.path) == [foo.app] + foo.rest)
            #expect(report.items.map(\.outcome) == [outcome] + foo.rest.map { _ in foo.reason })
        }
    }

    check(foo.plan(foo.rest), .refused("not in the plan"))
    chflags(foo.app, UInt32(UF_IMMUTABLE))
    check(foo.plan(), .skipped("protected: locked"))
    chflags(foo.app, 0)
    try FileManager.default.moveItem(atPath: foo.app, toPath: foo.app + ".old")
    check(foo.plan(), .skipped("not found"))
    #expect(t.events.isEmpty && foo.rest.allSatisfy(Paths.exists))
}

@Test func aLeftoverSkippedForItsOwnReasonKeepsIt() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let foo = try Uninstall(fx)
    let keychains = try fx.folder("home/Library/Keychains")
    let plan = foo.plan([foo.cache, keychains, foo.app])

    let report = execute(plan, [foo.cache, keychains, foo.app], in: fx, Transcript(), failing: [foo.app])

    #expect(report.items.map(\.outcome) == [.failed("macOS said no"), foo.reason, .skipped("protected: keychains")])
}

@Test func aFolderWithTheAppInItCountsAsTheApp() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let app = try makeApp(fx, "home/Library/Application Support/Foo/Foo.app")
    let folder = Paths.parent(app)
    let cache = try fx.file("home/Library/Caches/com.example.foo")
    let plan = RemovalPlan(paths: [cache, app, folder], apps: [app], home: fx.home)
    #expect(plan.items.map(\.path) == [cache, folder])

    let report = execute(plan, [cache, folder], in: fx, Transcript(), failing: [folder])

    #expect(report.items.map(\.path) == [folder, cache])
    #expect(report.items.map(\.outcome) == [.failed("macOS said no"), .skipped("Foo itself can't be moved")])
    #expect(Paths.exists(cache))
}

@Test func somethingNamedAlmostLikeTheAppIsntTheApp() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let app = try makeApp(fx)
    let beside = try fx.folder("home/Applications/Foo")  // the start of the app's path, but not a folder it's in
    let plan = RemovalPlan(paths: [beside, app], apps: [app], home: fx.home)

    let report = execute(plan, [beside, app], in: fx, Transcript(), failing: [beside])

    #expect(report.items.map(\.path) == [app, beside] && report.moved.map(\.path) == [app])
    #expect(execute(RemovalPlan(paths: [beside], apps: [app], home: fx.home), [beside], in: fx, Transcript()).moved.count == 1)
}

@Test func aFailureOfSomethingElseStopsNothing() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let foo = try Uninstall(fx)
    let t = Transcript()

    // The app isn't ticked: only its leftovers go, whatever happens to one of them.
    let without = execute(foo.plan(), [foo.agent, foo.cache, foo.fuzzy], in: fx, t, failing: [foo.agent])
    #expect(without.moved.map(\.path) == [foo.cache, foo.fuzzy] && Paths.exists(foo.app))
    // The app is gone already when the next one fails.
    let with = execute(foo.plan(), [foo.app, foo.agent, foo.dotfile], in: fx, t, failing: [foo.agent])
    #expect(with.moved.map(\.path) == [foo.app, foo.dotfile])
}

@Test func aJunkPlanGoesOnAfterAFailureInItsOwnOrder() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let cache = try fx.file("home/Library/Caches/junk")
    let app = try makeApp(fx)  // `junk large` can list an app: there it's an item like any other
    let last = try fx.file("home/Downloads/large")
    let items = [cache, app, last].map { JunkItem(path: $0, label: "large", group: "Large & old", checked: true, note: nil) }
    let plan = JunkList(.init(items: items), options: JunkOptions(), home: fx.home).plan(for: [cache, app, last])

    let report = execute(plan, [cache, app, last], in: fx, Transcript(), failing: [cache, app])

    #expect(report.items.map(\.path) == [cache, app, last])
    #expect(report.items.map(\.outcome).prefix(2) == [.failed("macOS said no"), .failed("macOS said no")])
    #expect(report.moved.map(\.path) == [last])
}

/// The command is as it was: in the plan's order, and on after an app that stays.
@Test func runDoesntLookAtThePlansApps() throws {
    var seen: [[String]] = []
    for named in [true, false] {
        let fx = try Fixture()
        defer { fx.remove() }
        let foo = try Uninstall(fx)
        let plan = RemovalPlan(paths: foo.all, apps: named ? [foo.app] : [], home: fx.home)
        try FileManager.default.moveItem(atPath: foo.app, toPath: foo.app + ".old")
        _ = try makeApp(fx)
        let t = Transcript()
        t.answer = true
        let result = run(plan, in: fx, t)
        #expect(result.moved == 4 && result.failed == 1)
        seen.append((t.lines + t.events).map { $0.replacingOccurrences(of: fx.root, with: "") })
    }
    #expect(seen[0] == seen[1])
}

// MARK: - The same item as in the plan

@Test func aReplacedItemStaysAndItsJobKeepsRunning() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let agent = try fx.file("home/Library/LaunchAgents/com.example.foo.plist")
    let plan = RemovalPlan(paths: [agent], home: fx.home)
    try replace(agent)

    let t = Transcript()
    t.answer = true
    #expect(run(plan, in: fx, t).failed == 1)
    #expect(t.lines.contains("    FAILED  com.example.foo.plist: changed since the plan was made; try again"))
    #expect(execute(plan, [agent], in: fx, t).items.map(\.outcome) == [.failed("changed since the plan was made; try again")])
    #expect(t.events.isEmpty && Paths.exists(agent))
    #expect(logged(fx) == ["failed", "failed"])

    // A new plan, made after the change, is fine.
    #expect(run(RemovalPlan(paths: [agent], home: fx.home), in: fx, t).moved == 1)
}

@Test func aReplacedAppIsNotResetAndAVanishedItemIsReported() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let app = try makeApp(fx)
    let gone = try fx.file("home/gone")
    let plan = RemovalPlan(paths: [app, gone], privacy: [reset(app)], home: fx.home)
    try FileManager.default.moveItem(atPath: app, toPath: app + ".old")
    _ = try makeApp(fx)
    try FileManager.default.moveItem(atPath: gone, toPath: gone + ".old")
    let t = Transcript()
    t.answer = true

    #expect(run(plan, in: fx, t).failed == 2)
    let report = execute(plan, [app, gone], reset: [app], in: fx, t)
    #expect(report.items.map(\.outcome) == [.failed("changed since the plan was made; try again"), .failed("gone since the plan was made")])
    #expect(t.events.isEmpty && Paths.exists(app))
}

@Test func aSymlinkSwappedForAnotherOrInAParentFolderStays() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let files = FileManager.default
    let mine = try fx.file("home/mine/keep")
    let link = fx.home + "/link"
    try files.createSymbolicLink(atPath: link, withDestinationPath: mine)
    let cache = try fx.file("home/cache/keep")
    let plan = RemovalPlan(paths: [link, cache], home: fx.home)
    // The link now is another link, and the folder around the other item now is a link to a folder with the same name in it.
    try files.moveItem(atPath: link, toPath: link + ".old")
    try files.createSymbolicLink(atPath: link, withDestinationPath: fx.home + "/mine")
    try files.moveItem(atPath: fx.home + "/cache", toPath: fx.home + "/cache.old")
    try files.createSymbolicLink(atPath: fx.home + "/cache", withDestinationPath: fx.home + "/mine")
    let t = Transcript()

    let report = execute(plan, [link, cache], in: fx, t)

    #expect(report.moved.isEmpty && report.items.count == 2)
    #expect(t.events.isEmpty && Paths.exists(mine) && Paths.exists(link))
}

@Test func anItemReplacedWhileItsJobStopsStaysToo() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let agent = try fx.file("home/Library/LaunchAgents/com.example.foo.plist")
    let t = Transcript()
    let report = Remover.execute(
        RemovalPlan(paths: [agent], home: fx.home), selected: .init(paths: [agent]), dryRun: false, accountHome: fx.home,
        runningApps: { [] }, processes: { [] }, log: fx.log,
        launchctl: { arguments in
            try? replace(agent)  // the second check, right before the move, must catch this
            return t.launchctl(arguments)
        }, tccutil: t.tccutil, trashItem: fx.trash)

    #expect(report.items.map(\.outcome) == [.failed("changed since the plan was made; try again")])
    #expect(report.items.first?.job == "stopped its launchd job")
    #expect(Paths.exists(agent) && fx.trashed().isEmpty)
}

@Test func sudoNeverMovesAReplacedItem() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let daemon = try fx.file("home/Library/LaunchDaemons/com.example.plist")
    let late = try fx.file("home/Library/LaunchDaemons/com.example.late.plist")
    try fx.folder("home/.Trash")
    let plan = RemovalPlan(items: [daemon, late].map { .init(path: $0, size: 1, status: .sudo) }, home: fx.home)
    try replace(daemon)
    let t = Transcript()
    t.answer = true
    let sudo: ([String]) -> Int32 = { arguments in
        if arguments.contains("bootout") { try? replace(late) }  // replaced between the two checks
        return t.sudo(arguments)
    }

    let result = Remover.run(plan, dryRun: false, say: t.say, ask: t.ask, choose: t.choose, log: fx.log, sudo: sudo,
                             launchctl: t.launchctl, tccutil: t.tccutil, trashItem: fx.trash)

    #expect(result.failed == 2 && result.moved == 0)
    #expect(t.sudoCalls == [["-v"], ["-n", "/bin/launchctl", "bootout", "system", late]])  // no mv at all
}

// MARK: - The program that's running now

@Test func aProgramNeverRemovesItself() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let app = try makeApp(fx)
    let tool = try fx.file("home/tools/taydic")
    let neighbour = try fx.file("home/tools/other")
    for (own, paths) in [
        (Paths.program(of: app + "/Contents/MacOS/Foo"),
         [app, app + "/Contents", app + "/Contents/Info.plist", app + "/Contents/MacOS/Foo", app.uppercased()]),
        (Paths.program(of: tool), [tool, fx.home + "/tools"]),
    ] {
        for path in paths {
            #expect(Denylist.reason(for: path, home: fx.home, own: own) != nil, "\(path) should be protected")
            // Even when a plan says it may go: refused right before the move, by both ways in.
            let forged = RemovalPlan(items: [.init(path: path, size: 1, status: .trash)], home: fx.home, own: own)
            let t = Transcript()
            t.answer = true
            #expect(run(forged, in: fx, t).moved == 0)
            #expect(execute(forged, [path], in: fx, t).moved.isEmpty)
            #expect(t.events.isEmpty && Paths.exists(path))
        }
    }
    let plan = RemovalPlan(paths: [tool, neighbour], home: fx.home, own: Paths.program(of: tool))
    #expect(plan.items.map(\.status) == [.blocked(Denylist.ownReason), .trash])
}

@Test func theRunningProgramIsItsExecutableAndTheAppAroundIt() throws {
    #expect(Paths.program(of: "/x/tidy-test/bin/taydic") == ["/x/tidy-test/bin/taydic"])
    let nested = "/x/tidy-test/Foo.app/Contents/Helpers/Bar.app/Contents/MacOS/Bar"
    #expect(Paths.program(of: nested) == [nested, "/x/tidy-test/Foo.app"])
    // The real one, here the test runner: known, and refused without naming it anywhere.
    let own = try #require(Paths.ownProgram.first)
    #expect(Paths.exists(own) && Denylist.reason(for: own) != nil)
}
