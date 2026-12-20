import Foundation
import Testing
@testable import TidyCore

// The uninstall list and its plan (phase 17), the same for the command and a GUI, on fixtures with a fake home.

/// The list for `apps` with everything read from the fixture: no .pkg receipts, no tools of macOS's.
private func list(_ apps: [App], in fx: Fixture, others: [App] = [], processes: [String] = []) -> UninstallList {
    UninstallList(apps: apps, home: fx.home) { app in
        Leftovers.find(for: app, home: fx.home, temp: [fx.root + "/T", fx.root + "/C"], toolFolders: [],
                       others: others, pkg: [], processes: processes)
    }
}

/// A list of one app with exactly these leftovers.
private func list(_ app: App, _ leftovers: [Leftover], in fx: Fixture) -> UninstallList {
    UninstallList(apps: [app], home: fx.home) { _ in (leftovers, [:], []) }
}

private func load(_ fx: Fixture, _ name: String, _ id: String) throws -> App {
    try #require(AppFinder.load(try makeApp(fx, "home/Applications/\(name).app", bundleID: id)))
}

/// TidyApp with a leftover of every kind, and a helper (TidyUpdater) with a file of its own.
private struct Full {
    let app: App
    let prefs, fuzzy, dotfile, helper: String

    init(_ fx: Fixture) throws {
        let path = try makeApp(fx, "home/Applications/TidyApp.app", bundleID: "com.tidymaker.TidyApp")
        try makeApp(fx, "home/Applications/TidyApp.app/Contents/Helpers/TidyUpdater.app", bundleID: "com.tidymaker.TidyUpdater")
        app = try #require(AppFinder.load(path))
        prefs = try fx.file("home/Library/Preferences/com.tidymaker.TidyApp.plist")
        fuzzy = try fx.file("home/Library/Caches/mytidyappthing")
        dotfile = try fx.file("home/.config/tidyapp/config")
        helper = try fx.file("home/Library/Caches/com.tidymaker.TidyUpdater")
    }

    var dotfolder: String { Paths.parent(dotfile) }
}

@Test func uninstallListHasTheAppAndItsLeftoversWithLabels() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let full = try Full(fx)

    let found = list([full.app], in: fx)

    let group = try #require(found.groups.first)
    #expect(found.groups.count == 1 && group.title == "TidyApp")
    #expect(group.detail == "manual · \(Paths.display(full.app.path))")
    #expect(group.items.map(\.path) == [full.app.path, full.prefs, full.fuzzy, full.dotfolder, full.helper])
    #expect(group.items.map(\.label) == ["app", "bundle ID", "fuzzy", "dotfile", "helper"])
    #expect(group.items.map(\.checked) == [true, true, false, false, false])  // a guess never starts ticked
    #expect(found.paths == group.items.map(\.path))
    #expect(found.kept.isEmpty && found.privacyProtected.isEmpty && found.sipProtected.isEmpty)
}

@Test func uninstallPlanPutsEveryGuessInABlockOfItsOwn() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let full = try Full(fx)
    let found = list([full.app], in: fx)

    let plan = found.plan(for: found.paths, others: { _ in [] })

    #expect(plan.sure.map(\.path) == [full.app.path, full.prefs])
    #expect(plan.doubtful.map(\.doubt.many) == ["fuzzy matches", "dotfiles", "files of the app's helpers"])
    #expect(plan.doubtful.map { $0.items.map(\.path) } == [[full.fuzzy], [full.dotfolder], [full.helper]])
    #expect(plan.doubtful.last?.items.first?.note == "TidyUpdater")
    #expect(plan.root.isEmpty)
    #expect(plan.privacy == [.init(app: full.app.path, name: "TidyApp", bundleID: "com.tidymaker.TidyApp")])
}

@Test func uninstallPlanHasOnlyWhatIsSelected() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let full = try Full(fx)
    let found = list([full.app], in: fx)

    let ticked = found.plan(for: ReviewList(groups: found.groups).selectedPaths, others: { _ in [] })
    #expect(ticked.items.map(\.path) == [full.app.path, full.prefs])
    #expect(ticked.doubtful.isEmpty && ticked.privacy.count == 1)

    // Without the app itself its permissions stay; a ticked guess is still a guess.
    let some = found.plan(for: [full.prefs, full.helper], others: { _ in [] })
    #expect(some.sure.map(\.path) == [full.prefs])
    #expect(some.doubtful.map(\.doubt.many) == ["files of the app's helpers"])
    #expect(some.privacy.isEmpty)
}

@Test func uninstallPlanKeepsThePermissionsOfAnAppWithACopy() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let one = try load(fx, "TidyOne", "com.tidymaker.TidyOne")
    let two = try load(fx, "TidyTwo", "com.tidymaker.TidyTwo")
    let copy = try load(fx, "TidyOne copy", "com.tidymaker.TidyOne")
    let found = list([one, two], in: fx)

    let plan = found.plan(for: found.paths, others: { app in [one, two, copy].filter { $0 != app } })

    #expect(plan.privacy.map(\.name) == ["TidyTwo"])
}

@Test func uninstallListOfMoreAppsKeepsThemApartAndAddsTheRestUp() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let one = try load(fx, "TidyOne", "com.tidymaker.TidyOne")
    let two = try load(fx, "TidyTwo", "com.tidymaker.TidyTwo")
    let a = try fx.file("home/Library/Caches/a")
    let b = try fx.file("home/Library/Caches/b")

    let found = UninstallList(apps: [one, two], home: fx.home) { app in
        app == one ? ([Leftover(path: a, match: .helper)], [a: "UpdaterA"], ["Kept A."])
            : ([Leftover(path: b, match: .helper)], [b: "UpdaterB"], ["Kept B."])
    }

    #expect(found.groups.map(\.title) == ["TidyOne", "TidyTwo"])
    #expect(found.groups.map { $0.items.map(\.path) } == [[one.path, a], [two.path, b]])
    #expect(found.kept == ["Kept A.", "Kept B."])
    let plan = found.plan(for: found.paths, others: { _ in [] })
    #expect(plan.doubtful.first?.items.map(\.note) == ["UpdaterA", "UpdaterB"])
    #expect(plan.privacy.map(\.name) == ["TidyOne", "TidyTwo"])
}

@Test func uninstallListSaysWhyTheHelpersFilesStay() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let full = try Full(fx)
    let sibling = try load(fx, "Sibling", "com.tidymaker.Sibling")

    let found = list([full.app], in: fx, others: [sibling])

    #expect(!found.paths.contains(full.helper))
    #expect(found.kept.count == 1 && found.kept[0].contains("TidyUpdater") && found.kept[0].contains("Sibling"))
}

@Test func uninstallListNamesWhatIsProtectedAndDropsWhatIsGone() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let app = try load(fx, "TidyApp", "com.tidymaker.TidyApp")
    let locked = try fx.file("home/Library/Caches/locked/com.tidymaker.TidyApp")
    let folder = Paths.parent(locked)
    chflags(folder, UInt32(UF_IMMUTABLE))  // access() then says EPERM, like privacy protection
    defer { chflags(folder, 0) }
    let sip = "/Library/Frameworks"  // only read here; the denylist refuses it anyway
    #expect(Denylist.reason(for: sip, home: fx.home) == Denylist.sipReason)
    let keychains = try fx.folder("home/Library/Keychains")

    let found = list(app, [locked, sip, keychains, fx.home + "/Library/Caches/gone"]
        .map { Leftover(path: $0, match: .bundleID) }, in: fx)

    #expect(found.paths == [app.path])
    #expect(found.privacyProtected == [locked])
    #expect(found.sipProtected == [sip])
}

@Test func uninstallListMarksWhatNeedsRoot() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let app = try load(fx, "TidyApp", "com.tidymaker.TidyApp")
    let root = try fx.file("home/rootfolder/com.tidymaker.TidyApp")
    chmod(Paths.parent(root), 0o555)
    defer { chmod(Paths.parent(root), 0o755) }

    let found = list(app, [Leftover(path: root, match: .bundleID)], in: fx)

    #expect(found.groups[0].items.map(\.needsSudo) == [false, true])
    #expect(found.plan(for: found.paths, others: { _ in [] }).root.map(\.path) == [root])  // a GUI refuses this app
}

/// The command's whole way: the list, the plan of what's ticked in it, and then only that goes.
@Test func onlyTheTickedPartOfTheListGoes() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let full = try Full(fx)
    let found = list([full.app], in: fx)
    let plan = found.plan(for: ReviewList(groups: found.groups).selectedPaths + [full.helper], others: { _ in [] })
    let t = Transcript()
    t.answers = [true, false]  // the sure items: yes, the privacy reset: no
    t.choices = [.all]         // the helper's file

    let result = run(plan, in: fx, t)

    #expect(result.moved == 3 && result.failed == 0)
    #expect(t.events == [full.app.path, full.prefs, full.helper].map { "trash " + $0 })
    #expect(Paths.exists(full.fuzzy) && Paths.exists(full.dotfile))
}

/// A GUI's whole way: the list, the plan of all of it, and then only what's ticked goes.
@Test func executeMovesOnlyTheTickedPartOfTheWholeUninstallPlan() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let full = try Full(fx)
    let found = list([full.app], in: fx)
    let plan = found.plan(for: found.paths, others: { _ in [] })
    let ticked = Set(ReviewList(groups: found.groups).selectedPaths + [full.helper])
    let t = Transcript()

    let report = Remover.execute(
        plan, selected: .init(paths: ticked), dryRun: false, accountHome: fx.home, runningApps: { [] }, processes: { [] },
        log: fx.log, launchctl: t.launchctl, tccutil: t.tccutil, trashItem: fx.trash)

    #expect(report.stopped == nil)
    #expect(report.moved.map(\.path) == [full.app.path, full.prefs, full.helper])
    #expect(Paths.exists(full.fuzzy) && Paths.exists(full.dotfile))
    #expect(t.tccutilCalls.isEmpty)  // the reset wasn't ticked
}

@Test func executeLeavesEverythingWhenTheAppOfTheListCantBeMoved() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let full = try Full(fx)
    let found = list([full.app], in: fx)
    let plan = found.plan(for: found.paths, others: { _ in [] })
    let t = Transcript()

    let report = Remover.execute(
        plan, selected: .init(paths: Set(found.paths)), dryRun: false, accountHome: fx.home, runningApps: { [] },
        processes: { [] }, log: fx.log, launchctl: t.launchctl, tccutil: t.tccutil,
        trashItem: { path in
            if path == full.app.path { throw TidyError("macOS said no") }
            return try fx.trash(path)
        })

    #expect(report.items.map(\.path) == [full.app.path, full.prefs, full.fuzzy, full.dotfolder, full.helper])
    #expect(report.items.first?.outcome == .failed("macOS said no"))
    #expect(report.items.dropFirst().allSatisfy { $0.outcome == .skipped("TidyApp.app itself can't be moved") })
    #expect(fx.trashed().isEmpty && found.paths.allSatisfy(Paths.exists))
}
