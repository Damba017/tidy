import Foundation
import Testing
@testable import TidyCore

// The junk list and its plan (phase 18), the same for the command and a GUI, on fixtures with a fake home.

private func item(_ path: String, _ group: String, checked: Bool = false, note: String? = nil) -> JunkItem {
    JunkItem(path: path, label: "label", group: group, checked: checked, note: note)
}

private func junkList(_ items: [JunkItem], in fx: Fixture, leftOut: Int = 0) -> JunkList {
    JunkList(Junk.Found(items: items, largeLeftOut: leftOut), options: JunkOptions(), home: fx.home)
}

/// One item of every kind, found in another order than they're shown in.
private struct Full {
    let cache, dev, large, orphan, cacheOrphan: String
    let items: [JunkItem]

    init(_ fx: Fixture) throws {
        cache = try fx.file("home/Library/Caches/tool/x")
        dev = try fx.folder("home/code/node_modules")
        large = try fx.file("home/Movies/film.mov", bytes: 20_000)
        orphan = try fx.file("home/Library/Preferences/com.gone.app.plist")
        cacheOrphan = try fx.folder("C/com.gone.app")
        items = [
            item(cacheOrphan, Junk.groupOrphanCaches, note: "low confidence"),
            item(orphan, Junk.groupOrphans, note: "high confidence"),
            item(large, "Large & old · Movies"), item(dev, Junk.groupDev, checked: true),
            item(cache, Junk.groupCaches, checked: true),
        ]
    }
}

@Test func junkListHasItsGroupsInOrderWithWhatStartsTicked() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let full = try Full(fx)
    let missing = item(fx.home + "/Library/Caches/gone", Junk.groupCaches, checked: true)
    let keychains = item(try fx.folder("home/Library/Keychains"), Junk.groupCaches, checked: true)

    let list = junkList(full.items + [missing, keychains], in: fx, leftOut: 7)

    #expect(list.groups.map(\.title) == ["Caches & logs", "Dev junk", "Large & old · Movies", "Orphans", "Orphans · cache folder"])
    #expect(list.paths == [full.cache, full.dev, full.large, full.orphan, full.cacheOrphan])  // nothing protected or gone
    #expect(list.groups.flatMap { $0.items.map(\.checked) } == [true, true, false, false, false])
    #expect(list.groups[2].items[0].size >= 20_000)
    #expect(list.groups.map(\.detail) == [
        "apps rebuild these when needed", "rebuilt or re-downloaded when needed", "your own files, biggest first",
        "no installed app claims these; check each one",
        "caches no installed app claims, untouched for 21+ days; check each one",
    ])
    #expect(list.largeLeftOut == 7 && list.brewProblem == nil && list.privacyProtected.isEmpty && list.sipProtected.isEmpty)
}

@Test func junkPlanHasWhatIsTickedWithTheOrphansApart() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let full = try Full(fx)
    let mine = try fx.file("home/Documents/mine.txt")
    let list = junkList(full.items, in: fx)

    let plan = list.plan(for: [full.cache, full.orphan, full.cacheOrphan, mine])

    #expect(plan.sure.map(\.path) == [full.cache])
    #expect(plan.doubtful.map(\.doubt.many) == ["orphans"])
    #expect(plan.doubtful.first?.items.map(\.note) == ["high confidence", "low confidence"])
    #expect(plan.items.count == 3)  // not `mine`: it isn't in the list
    #expect(list.plan(for: []).items.isEmpty)
    #expect(list.plan(for: [full.dev]).doubtful.isEmpty)
}

@Test func aLargeFileInACacheThatGoesIsNoItemOfItsOwn() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let file = try fx.file("home/.cache/uv/big.whl")
    let cache = Paths.parent(file)
    let list = junkList([item(cache, Junk.groupDev, checked: true), item(file, "Large & old · .cache")], in: fx)

    #expect(list.plan(for: [cache, file]).items.map(\.path) == [cache])
    #expect(list.plan(for: [file]).items.map(\.path) == [file])  // so a GUI plans what's ticked, not everything
}

@Test func junkListMarksWhatNeedsRoot() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let cache = try fx.file("home/Library/Caches/tool/x")
    // A folder that can't be written to: moving what's in it takes root.
    let locked = try fx.file("home/Library/Logs/locked/tool.log")
    let orphan = try fx.file("home/Library/Logs/locked/com.gone.other")
    chmod(Paths.parent(locked), 0o555)
    defer { chmod(Paths.parent(locked), 0o755) }

    let list = junkList([item(cache, Junk.groupCaches, checked: true), item(locked, Junk.groupCaches, checked: true),
                         item(orphan, Junk.groupOrphans, note: "high confidence")], in: fx)

    #expect(list.groups.flatMap { $0.items.map(\.needsSudo) } == [false, true, true])
    let plan = list.plan(for: [cache, locked, orphan])
    #expect(plan.sure.map(\.path) == [cache] && plan.root.map(\.path) == [locked])
    #expect(plan.doubtful.first?.items.map(\.path) == [orphan])  // still a guess, so not with the sure ones
}

@Test func anAppIsOneLargeItem() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    try fx.file("home/Applications/Big.app/Contents/MacOS/Big", bytes: 90_000)
    try fx.file("home/Downloads/UPPER.APP/data", bytes: 60_000)
    try fx.file("home/Downloads/film.mov", bytes: 30_000)
    var options = JunkOptions()
    options.minSize = 20_000

    let walked = Junk.walk(home: fx.home, options: options, now: Date())

    // The app itself, not what's in it.
    #expect(walked.large.map { ($0.path as NSString).lastPathComponent } == ["Big.app", "UPPER.APP", "film.mov"])
}

@Test func withoutSudoNothingInTheListNeedsRoot() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let full = try Full(fx)
    // A folder that can't be written to: moving what's in it takes root.
    let locked = try fx.file("home/Library/Logs/locked/tool.log")
    let orphan = try fx.file("home/Library/Logs/locked/com.gone.other")
    chmod(Paths.parent(locked), 0o555)
    defer { chmod(Paths.parent(locked), 0o755) }
    let all = junkList(full.items + [item(locked, Junk.groupCaches, checked: true), item(orphan, "Large & old · only", note: "x")], in: fx)
    #expect(all.plan(for: all.paths).root.map(\.path) == [locked])

    let list = all.withoutSudo()

    #expect(list.paths == [full.cache, full.dev, full.large, full.orphan, full.cacheOrphan])
    #expect(list.sudoLeftOut == [locked, orphan])
    #expect(list.groups.count == 5)  // a group with nothing left goes too
    #expect(list.plan(for: all.paths).items.allSatisfy { $0.status == .trash })
}

@Test func appsCanBeLeftOutOfTheLargeFiles() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    try fx.file("home/Applications/Big.app/Contents/MacOS/Big", bytes: 50_000)
    try fx.file("home/Downloads/UPPER.APP/data", bytes: 50_000)
    try fx.file("home/Downloads/film.mov", bytes: 30_000)
    var options = JunkOptions()
    options.minSize = 20_000
    options.largeLimit = 1
    func names() -> ([String], Int) {
        let walked = Junk.walk(home: fx.home, options: options, now: Date())
        return (walked.large.map { ($0.path as NSString).lastPathComponent }, walked.largeLeftOut)
    }

    #expect(names().1 == 2)  // as the command has it: apps are in there
    options.includeApps = false
    // Not listed, not counted, nor looked into; and they take no place in the biggest ones.
    #expect(names() == (["film.mov"], 0))
}
