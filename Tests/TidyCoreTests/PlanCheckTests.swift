import Foundation
import Testing
@testable import TidyCore

// What's checked right before every move: is it still the item the plan was made for, and is it never the program
// that's running now. All on fixtures with fakes.

private func reset(_ app: String) -> RemovalPlan.PrivacyReset { .init(app: app, name: "Foo", bundleID: "com.example.foo") }

/// Another file with the same name in its place, with the first one kept so its inode can't be used again.
private func replace(_ path: String) throws {
    try FileManager.default.moveItem(atPath: path, toPath: path + ".old")
    try Data("new".utf8).write(to: URL(fileURLWithPath: path))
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
    #expect(t.events.isEmpty && Paths.exists(agent))
    let log = try String(contentsOfFile: fx.log.path, encoding: .utf8)
    #expect(log.split(separator: "\n").count == 1 && log.contains("\tfailed\t-\t\(agent)\tchanged since the plan was made; try again\t"))

    // A new plan, made after the change, is fine.
    #expect(run(RemovalPlan(paths: [agent], home: fx.home), in: fx, t).moved == 1)
}

@Test func aReplacedAppIsNotResetAndAVanishedItemIsReported() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let app = try makeApp(fx, "home/Applications/Foo.app", bundleID: "com.example.foo")
    let gone = try fx.file("home/gone")
    let plan = RemovalPlan(paths: [app, gone], privacy: [reset(app)], home: fx.home)
    try FileManager.default.moveItem(atPath: app, toPath: app + ".old")
    _ = try makeApp(fx, "home/Applications/Foo.app", bundleID: "com.example.foo")
    try FileManager.default.moveItem(atPath: gone, toPath: gone + ".old")
    let t = Transcript()
    t.answer = true

    #expect(run(plan, in: fx, t).failed == 2)
    #expect(t.questions.count == 2)  // the move and the reset, both with a yes
    #expect(t.lines.contains("    FAILED  Foo.app: changed since the plan was made; try again"))
    #expect(t.lines.contains("    FAILED  gone: gone since the plan was made"))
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
    t.answer = true

    let result = run(plan, in: fx, t)

    #expect(result.moved == 0 && result.failed == 2)
    #expect(t.events.isEmpty && Paths.exists(mine) && Paths.exists(link))
}

@Test func anItemReplacedWhileItsJobStopsStaysToo() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let agent = try fx.file("home/Library/LaunchAgents/com.example.foo.plist")
    let t = Transcript()
    t.answer = true
    let result = Remover.run(
        RemovalPlan(paths: [agent], home: fx.home), dryRun: false, say: t.say, ask: t.ask, choose: t.choose, log: fx.log,
        sudo: t.sudo, launchctl: { arguments in
            try? replace(agent)  // the second check, right before the move, must catch this
            return t.launchctl(arguments)
        }, tccutil: t.tccutil, trashItem: fx.trash)

    #expect(result.failed == 1 && result.moved == 0)
    #expect(t.lines.contains("    FAILED  com.example.foo.plist: changed since the plan was made; try again"))
    #expect(t.lines.contains("    stopped its launchd job"))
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
    let app = try makeApp(fx, "home/Applications/Foo.app", bundleID: "com.example.foo")
    try fx.file("home/Applications/Foo.app/Contents/MacOS/Foo")
    let tool = try fx.file("home/tools/taydic")
    let neighbour = try fx.file("home/tools/other")
    for (own, paths) in [
        (Paths.program(of: app + "/Contents/MacOS/Foo"),
         [app, app + "/Contents", app + "/Contents/Info.plist", app + "/Contents/MacOS/Foo", app.uppercased()]),
        (Paths.program(of: tool), [tool, fx.home + "/tools"]),
    ] {
        for path in paths {
            #expect(Denylist.reason(for: path, home: fx.home, own: own) != nil, "\(path) should be protected")
            // Even when a plan says it may go: refused right before the move.
            let forged = RemovalPlan(items: [.init(path: path, size: 1, status: .trash)], home: fx.home, own: own)
            let t = Transcript()
            t.answer = true
            #expect(run(forged, in: fx, t).moved == 0)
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
