import Foundation
import Testing
@testable import TidyCore

/// Records everything the remover says and asks, in order.
final class Transcript {
    var lines: [String] = []
    var questions: [String] = []
    var sudoCalls: [[String]] = []
    var launchctlCalls: [[String]] = []
    /// launchctl and sudo calls in the order they happened.
    var events: [String] = []
    var answer = false
    /// Answers per question, in order; once used up, `answer` is given.
    var answers: [Bool] = []
    /// Answers to the all / one by one / none question, in order; once used up, `.none`.
    var choices: [Remover.Choice] = []
    var sudoStatus: Int32 = 0

    func say(_ line: String) { lines.append(line) }

    func ask(_ question: String) -> Bool {
        questions.append(question)
        lines.append("? " + question)
        return answers.isEmpty ? answer : answers.removeFirst()
    }

    func choose(_ question: String) -> Remover.Choice {
        questions.append(question)
        lines.append("?? " + question)
        return choices.isEmpty ? .none : choices.removeFirst()
    }

    /// Stands in for sudo: records the command and runs nothing.
    func sudo(_ arguments: [String]) -> Int32 {
        sudoCalls.append(arguments)
        events.append("sudo " + arguments.joined(separator: " "))
        return sudoStatus
    }

    var launchctlResult: (status: Int32, message: String) = (0, "")

    /// Stands in for launchctl: records the command and runs nothing.
    func launchctl(_ arguments: [String]) -> (status: Int32, message: String) {
        launchctlCalls.append(arguments)
        events.append("launchctl " + arguments.joined(separator: " "))
        return launchctlResult
    }

    var tccutilCalls: [[String]] = []
    var tccutilResult: (status: Int32, message: String) = (0, "")

    /// Stands in for tccutil: records the command and runs nothing.
    func tccutil(_ arguments: [String]) -> (status: Int32, message: String) {
        tccutilCalls.append(arguments)
        events.append("tccutil " + arguments.joined(separator: " "))
        return tccutilResult
    }
}

/// Runs the remover inside a fixture: fake Trash, fake sudo, fake launchctl and tccutil, log in the fixture.
func run(_ plan: RemovalPlan, in fx: Fixture, _ t: Transcript, dryRun: Bool = false) -> RemovalResult {
    Remover.run(
        plan, dryRun: dryRun, say: t.say, ask: t.ask, choose: t.choose, log: fx.log, sudo: t.sudo, launchctl: t.launchctl,
        tccutil: t.tccutil, trashItem: { path in
            t.events.append("trash " + path)
            return try fx.trash(path)
        })
}

@Test func planSortsPathsByWhatWillHappen() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let file = try fx.file("home/.config/thing/config.toml", bytes: 5000)
    let folder = fx.home + "/.config/thing"
    try fx.folder("home/Library/Keychains")
    try FileManager.default.createSymbolicLink(atPath: fx.home + "/link", withDestinationPath: file)

    let plan = RemovalPlan(
        paths: [folder, folder + "/", file, fx.home + "/link", fx.home + "/nope", fx.home + "/Library/Keychains"],
        home: fx.home)

    #expect(plan.items.map(\.path) == [folder, fx.home + "/link", fx.home + "/nope", fx.home + "/Library/Keychains"])
    #expect(plan.items.map(\.status) == [.trash, .trash, .missing, .blocked("keychains")])
    #expect(plan.items[0].size >= 5000)
    #expect(plan.items[1].size < 5000)  // the symlink itself, not its target
}

@Test func lockedItemsAreProtectedNotSudo() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let file = try fx.file("home/locked.txt")
    chflags(file, UInt32(UF_IMMUTABLE))
    defer { chflags(file, 0) }
    let readOnlyFolder = try fx.folder("home/readonly")
    try fx.file("home/readonly/inside.txt")
    chmod(readOnlyFolder, 0o555)
    defer { chmod(readOnlyFolder, 0o755) }

    let plan = RemovalPlan(paths: [file, readOnlyFolder, readOnlyFolder + "/inside.txt"], home: fx.home)

    #expect(plan.items.map(\.status) == [.blocked("locked"), .sudo])  // EPERM: nobody; EACCES: root
}

@Test func onlyFilePermissionsAskForSudo() {
    // A read-only volume (a mounted .dmg) can't be written by root either: never ask for the password there.
    #expect(RemovalPlan.permission(forAccessError: EACCES) == .root)
    #expect(RemovalPlan.permission(forAccessError: EROFS) == .nobody("read-only volume"))
    #expect(RemovalPlan.permission(forAccessError: EPERM) == .nobody(RemovalPlan.privacyReason))
}

@Test func renderShowsEveryPathWithWhatHappensToIt() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let file = try fx.file("home/a.txt", bytes: 2000)
    try fx.folder("home/Library/Keychains")
    let plan = RemovalPlan(paths: [file, fx.home + "/Library/Keychains", fx.home + "/gone"], home: fx.home)
    let text = plan.render().joined(separator: "\n")

    // Each block per folder: the folder once, then the names in it.
    let blank = String(repeating: " ", count: 8)
    #expect(text.contains("Move to the Trash: 1 item, ") && text.contains("\n\(Output.folderLine(fx.home))\n    "))
    #expect(text.contains("  a.txt\n"))
    #expect(text.contains("Protected, will not be touched: 1 item\n\(Output.folderLine(fx.home + "/Library"))\n"
        + "    \(blank)  Keychains  (keychains)\n"))
    #expect(text.contains("Not found, skipped: 1 item\n\(Output.folderLine(fx.home))\n    \(blank)  gone\n"))
}

@Test func planListsEachFolderOnceAndMovesInThatOrder() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let a = try fx.file("home/Caches/a")
    let x = try fx.file("home/Logs/x")
    let b = try fx.file("home/Caches/b")
    let plan = RemovalPlan(paths: [a, x, b], home: fx.home)

    let folders = plan.render().filter { $0.hasPrefix("  ") && !$0.hasPrefix("   ") }
    #expect(folders == [Output.folderLine(fx.home + "/Caches"), Output.folderLine(fx.home + "/Logs")])
    #expect(plan.sure.map(\.path) == [a, b, x])  // the order they're shown in is the order they go in
}

@Test func dryRunShowsThePlanAndChangesNothing() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let file = try fx.file("home/a.txt")
    let t = Transcript()
    t.answer = true

    let result = run(RemovalPlan(paths: [file], home: fx.home), in: fx, t, dryRun: true)

    #expect(result.moved == 0)
    #expect(t.questions.isEmpty)
    #expect(t.sudoCalls.isEmpty)
    #expect(t.lines.contains(Output.folderLine(fx.home)) && t.lines.contains { $0.hasSuffix("  a.txt") })
    #expect(t.lines.last == "--dry-run: nothing was changed.")
    #expect(Paths.exists(file))
    #expect(fx.trashed().isEmpty)
    #expect(!Paths.exists(fx.log.path))
}

@Test func answeringNoChangesNothing() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let a = try fx.file("home/a.txt")
    let b = try fx.file("home/b.txt")
    let t = Transcript()

    let result = run(RemovalPlan(paths: [a, b], home: fx.home), in: fx, t)

    #expect(result.moved == 0)
    #expect(t.questions.count == 1)
    #expect(t.questions[0].hasPrefix("Move 2 items"))
    #expect(Paths.exists(a) && Paths.exists(b))
    #expect(fx.trashed().isEmpty)
    #expect(!Paths.exists(fx.log.path))
}

@Test func thePlanIsAlwaysShownBeforeTheQuestion() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let file = try fx.file("home/a.txt")
    let t = Transcript()

    _ = run(RemovalPlan(paths: [file], home: fx.home), in: fx, t)

    let shown = try #require(t.lines.firstIndex { $0.hasSuffix("  " + (file as NSString).lastPathComponent) })
    let asked = try #require(t.lines.firstIndex { $0.hasPrefix("? ") })
    #expect(shown < asked)
}

@Test func answeringYesMovesEverythingAndLogsIt() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let a = try fx.file("home/a.txt")
    let folder = fx.home + "/stuff"
    try fx.file("home/stuff/b.txt")
    let t = Transcript()
    t.answer = true

    let result = run(RemovalPlan(paths: [a, folder], home: fx.home), in: fx, t)

    #expect(result.moved == 2)
    #expect(result.failed == 0)
    #expect(t.sudoCalls.isEmpty)
    #expect(!Paths.exists(a) && !Paths.exists(folder))
    #expect(fx.trashed().sorted() == ["a.txt", "stuff"])
    let lines = try String(contentsOfFile: fx.log.path, encoding: .utf8).split(separator: "\n")
    #expect(lines.count == 2)
    #expect(lines.allSatisfy { $0.contains("\tmoved\t") && $0.hasSuffix("\tsudo=no") })
    #expect(lines[0].contains("\t\(a)\t\(fx.trashFolder)/a.txt\t"))
}

@Test func resultsComeRightUnderTheAnswerPerFolder() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let a = try fx.file("home/Scripts/a")
    let b = try fx.file("home/Scripts/b")
    let c = try fx.file("home/Containers/c")
    let f1 = try fx.file("home/Scripts/f1")
    let f2 = try fx.file("home/Scripts/f2")
    try fx.file("trash/b")  // the Trash has a "b" already, so this one becomes "b 2"
    let t = Transcript()
    t.answers = [true]
    t.choices = [.all]

    _ = run(RemovalPlan(paths: [a, b, c, f1, f2], doubtful: [.fuzzy([f1, f2])], home: fx.home), in: fx, t)

    // Right under the answer, per folder; where it went only when the name changed.
    let asked = try #require(t.lines.firstIndex { $0.hasPrefix("? Move 3 items") })
    #expect(Array(t.lines[(asked + 1)...(asked + 6)]) == [
        Output.folderLine(fx.home + "/Scripts"),
        "    moved   a",
        "    moved   b  →  \(fx.trashFolder)/b 2",
        Output.folderLine(fx.home + "/Containers"),
        "    moved   c",
        "",
    ])
    // The doubtful ones once more, a blank line, their question, and the results right under it.
    let again = try #require(t.lines.firstIndex { $0.hasPrefix("Asked separately: 2 fuzzy matches") })
    #expect(Array(t.lines[(again + 1)...(again + 4)]) == [Output.folderLine(fx.home + "/Scripts"), "      f1", "      f2", ""])
    #expect(t.lines[again + 5].hasPrefix("?? Move the 2 fuzzy matches"))
    #expect(Array(t.lines[(again + 6)...(again + 8)]) == [Output.folderLine(fx.home + "/Scripts"), "    moved   f1", "    moved   f2"])
    #expect(t.lines.contains { $0.hasPrefix("Done: 5 items") })
    #expect(t.lines.last == "Log: \(fx.log.path)")
}

@Test func aFailedMoveSaysWhyInShortAndLogsMacOSsOwnWords() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let container = try fx.folder("home/Containers/com.example.app")
    let t = Transcript()
    t.answer = true
    let denied = NSError(domain: NSCocoaErrorDomain, code: NSFileWriteNoPermissionError, userInfo: [
        NSLocalizedDescriptionKey: "“Example” couldn’t be moved to the trash because you don’t have permission to access it.",
    ])

    let result = Remover.run(
        RemovalPlan(paths: [container], home: fx.home), dryRun: false, say: t.say, ask: t.ask, choose: t.choose,
        log: fx.log, sudo: t.sudo, launchctl: t.launchctl, tccutil: t.tccutil, trashItem: { _ in throw denied })

    #expect(result.failed == 1)
    #expect(t.lines.contains("    FAILED  com.example.app: no permission (macOS protects it; Full Disk Access may help)"))
    #expect(t.lines.contains("Done: nothing moved, 1 failed (see above)."))
    let log = try String(contentsOfFile: fx.log.path, encoding: .utf8)
    #expect(log.contains("\tfailed\t") && log.contains("couldn’t be moved to the trash because"))
    #expect(Paths.exists(container))
}

@Test func shortReasonsForFailedMoves() {
    let underlying = NSError(domain: NSPOSIXErrorDomain, code: Int(EPERM))
    let blocked = NSError(domain: NSCocoaErrorDomain, code: 3328, userInfo: [NSUnderlyingErrorKey: underlying])
    #expect(Trash.shortReason(blocked).hasPrefix("no permission"))
    let other = NSError(domain: NSCocoaErrorDomain, code: NSFileNoSuchFileError, userInfo: [NSLocalizedDescriptionKey: "gone"])
    #expect(Trash.shortReason(other) == "gone")
}

@Test func oddCharactersInAPathKeepTheLogAtOneLinePerItem() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let odd = try fx.file("home/tab\there\nnewline\\backslash")
    let t = Transcript()
    t.answer = true

    let result = run(RemovalPlan(paths: [odd], home: fx.home), in: fx, t)

    #expect(result.moved == 1)
    let text = try String(contentsOfFile: fx.log.path, encoding: .utf8)
    #expect(text.split(separator: "\n").count == 1)
    #expect(text.split(separator: "\t").count == 6)  // time, moved, size, original, destination, sudo
    #expect(text.contains("/tab\\there\\nnewline\\\\backslash\t"))
}

@Test func trashRefusesProtectedPathsEvenIfThePlanSaysOtherwise() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let keychains = try fx.folder("home/Library/Keychains")
    let t = Transcript()
    t.answer = true

    let result = run(RemovalPlan(items: [.init(path: keychains, size: 10, status: .trash)], home: fx.home), in: fx, t)

    #expect(result.moved == 0)
    #expect(result.failed == 1)
    #expect(Paths.exists(keychains))
    #expect(fx.trashed().isEmpty)
}

@Test func sudoBatchAsksOnceThenMovesEachItemWithoutPrompting() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let a = try fx.file("home/A.app/x")
    let b = try fx.file("home/b.plist")
    try fx.folder("home/.Trash")
    let items = [a, b].map { RemovalPlan.Item(path: $0, size: 10, status: .sudo) }
    let t = Transcript()
    t.answer = true

    let result = run(RemovalPlan(items: items, home: fx.home), in: fx, t)

    #expect(t.questions == ["These 2 items need administrator rights (sudo). Continue?"])
    #expect(t.sudoCalls == [
        ["-v"],
        ["-n", "/bin/mv", "-n", "--", a, fx.home + "/.Trash/x"],
        ["-n", "/bin/mv", "-n", "--", b, fx.home + "/.Trash/b.plist"],
    ])
    // The fake sudo moved nothing, so both must be reported as failed, not as moved. Exit 0 with the item
    // still there is what mv -n does when the name is taken.
    #expect(result.moved == 0)
    #expect(result.failed == 2)
    #expect(t.lines.filter { $0.contains("not moved") && $0.contains("was taken") }.count == 2)
}

@Test func sudoStopsWhenTheTrashCantBeChecked() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let daemon = try fx.file("home/Library/LaunchDaemons/com.example.daemon.plist")
    let other = try fx.file("home/b.plist")
    let trash = try fx.folder("home/.Trash")
    chmod(trash, 0)  // like privacy protection: taydic can't see which names are taken
    defer { chmod(trash, 0o755) }
    let items = [daemon, other].map { RemovalPlan.Item(path: $0, size: 10, status: .sudo) }
    let t = Transcript()
    t.answer = true

    let result = run(RemovalPlan(items: items, home: fx.home), in: fx, t)

    #expect(t.events == ["sudo -v"])  // no launchd job stopped, nothing moved
    #expect(result.failed == 2)
    #expect(t.lines.contains { $0.contains("can't look into") && $0.hasSuffix("nothing more is moved with sudo.") })
    #expect(Paths.exists(daemon) && Paths.exists(other))
}

@Test func sudoIsNotUsedWhenThePasswordCheckFails() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let a = try fx.file("home/a.plist")
    let t = Transcript()
    t.answer = true
    t.sudoStatus = 1

    let result = run(RemovalPlan(items: [.init(path: a, size: 10, status: .sudo)], home: fx.home), in: fx, t)

    #expect(t.sudoCalls == [["-v"]])
    #expect(result.failed == 1)
    #expect(Paths.exists(a))
}

@Test func sudoRefusesProtectedPathsEvenIfThePlanSaysOtherwise() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let keychains = try fx.folder("home/Library/Keychains")
    let t = Transcript()
    t.answer = true

    let result = run(RemovalPlan(items: [.init(path: keychains, size: 10, status: .sudo)], home: fx.home), in: fx, t)

    #expect(t.sudoCalls == [["-v"]])
    #expect(result.failed == 1)
    #expect(Paths.exists(keychains))
}

@Test func fuzzyMatchesGetTheirOwnBlockAndQuestion() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let sure = try fx.file("home/Library/Caches/com.example.app")
    let fuzzy = try fx.file("home/Library/Application Support/My Example Project")
    let t = Transcript()
    t.answers = [true]  // yes to the sure match; the fuzzy question gets the default: none

    let plan = RemovalPlan(paths: [sure, fuzzy], doubtful: [.fuzzy([fuzzy])], home: fx.home)
    let result = run(plan, in: fx, t)

    let text = plan.render().joined(separator: "\n")
    #expect(text.contains("Move to the Trash: 1 item"))
    #expect(text.contains("Fuzzy matches, asked separately (only the name looks alike): 1 item"))
    #expect(t.questions.count == 2)
    #expect(t.questions[0].hasPrefix("Move 1 item"))
    #expect(t.questions[1].hasPrefix("Move the 1 fuzzy match"))
    #expect(result.moved == 1)
    #expect(!Paths.exists(sure))
    #expect(Paths.exists(fuzzy))
}

@Test func oneYesTakesAllFuzzyMatches() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let sure = try fx.file("home/sure")
    let fuzzyA = try fx.file("home/fuzzy-a")
    let fuzzyB = try fx.file("home/fuzzy-b")
    let t = Transcript()
    t.answers = [false]  // no to the sure match
    t.choices = [.all]   // y: all fuzzy ones

    let plan = RemovalPlan(paths: [sure, fuzzyA, fuzzyB], doubtful: [.fuzzy([fuzzyA, fuzzyB])], home: fx.home)
    let result = run(plan, in: fx, t)

    #expect(t.questions[1].hasPrefix("Move the 2 fuzzy matches"))
    #expect(result.moved == 2)
    #expect(Paths.exists(sure))
    #expect(!Paths.exists(fuzzyA) && !Paths.exists(fuzzyB))
}

@Test func oneByOneThenNoGoesBackToTheQuestionForTheRest() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let a = try fx.file("home/orphan-a")
    let b = try fx.file("home/orphan-b")
    let c = try fx.file("home/orphan-c")
    let t = Transcript()
    t.choices = [.oneByOne, .oneByOne]
    t.answers = [true, false, true]  // a: yes, b: no (back to the question), then c: yes

    let notes = [a: "high confidence", b: "low confidence", c: "high confidence"]
    let result = run(RemovalPlan(paths: [a, b, c], doubtful: [.orphans(notes)], home: fx.home), in: fx, t)

    #expect(t.questions.count == 5)
    #expect(t.questions[0].hasPrefix("Move the 3 orphans"))
    #expect(t.questions[1].contains("orphan-a") && t.questions[1].contains("high confidence"))
    #expect(t.questions[2].contains("orphan-b") && t.questions[2].contains("low confidence"))
    #expect(t.questions[3].hasPrefix("Move the remaining 1 orphan"))
    #expect(t.questions[4].contains("orphan-c"))
    #expect(result.moved == 2)
    #expect(!Paths.exists(a) && Paths.exists(b) && !Paths.exists(c))
}

@Test func oneByOneThenNoneKeepsTheRest() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let a = try fx.file("home/orphan-a")
    let b = try fx.file("home/orphan-b")
    let c = try fx.file("home/orphan-c")
    let t = Transcript()
    t.choices = [.oneByOne, .none]
    t.answers = [true, false]  // a: yes, b: no → back to the question → Enter: none of the rest

    let result = run(RemovalPlan(paths: [a, b, c], doubtful: [.orphans([a: "high", b: "high", c: "high"])],
                                 home: fx.home), in: fx, t)

    #expect(t.questions.count == 4)
    #expect(result.moved == 1)
    #expect(!Paths.exists(a) && Paths.exists(b) && Paths.exists(c))
    #expect(t.lines.contains("Kept 1 orphan."))
}

@Test func orphanNotesShowInThePlan() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let a = try fx.file("home/Library/Preferences/com.gone.app.plist")
    let text = RemovalPlan(paths: [a], doubtful: [.orphans([a: "high confidence"])], home: fx.home).render()
        .joined(separator: "\n")
    #expect(text.contains("Orphans, asked separately (no installed app claims them): 1 item"))
    #expect(text.contains("com.gone.app.plist  (high confidence)"))
}

@Test func fuzzyMatchesNeedingSudoOnlyReachSudoWhenApproved() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let path = try fx.file("home/root-owned-lookalike")
    try fx.folder("home/.Trash")
    let item = RemovalPlan.Item(path: path, size: 10, status: .sudo, doubt: 0)

    let no = Transcript()
    _ = run(RemovalPlan(items: [item], home: fx.home), in: fx, no)
    #expect(no.questions.count == 1)  // only the fuzzy question
    #expect(no.sudoCalls.isEmpty)

    let yes = Transcript()
    yes.choices = [.all]
    yes.answers = [true]
    _ = run(RemovalPlan(items: [item], home: fx.home), in: fx, yes)
    #expect(yes.questions.count == 2)
    #expect(yes.questions[1].contains("administrator rights"))
    #expect(yes.sudoCalls.first == ["-v"])
}

@Test func dryRunShowsTheFuzzyBlockWithoutAsking() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let fuzzy = try fx.file("home/lookalike")
    let t = Transcript()

    _ = run(RemovalPlan(paths: [fuzzy], doubtful: [.fuzzy([fuzzy])], home: fx.home), in: fx, t, dryRun: true)

    #expect(t.questions.isEmpty)
    #expect(t.lines.contains { $0.hasPrefix("Fuzzy matches, asked separately") })
    #expect(Paths.exists(fuzzy))
}

@Test func launchAgentIsStoppedBeforeItsPlistMoves() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let plist = try fx.file("home/Library/LaunchAgents/com.example.agent.plist")
    let t = Transcript()
    t.answer = true

    let plan = RemovalPlan(paths: [plist], home: fx.home)
    #expect(plan.render().contains { $0.contains("(stops its launchd job first)") })
    let result = run(plan, in: fx, t)

    #expect(result.moved == 1)
    #expect(t.events == ["launchctl bootout gui/\(getuid()) \(plist)", "trash \(plist)"])
}

@Test func launchDaemonIsStoppedWithSudoBeforeItsPlistMoves() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let plist = try fx.file("home/Library/LaunchDaemons/com.example.daemon.plist")
    try fx.folder("home/.Trash")
    let t = Transcript()
    t.answer = true

    _ = run(RemovalPlan(items: [.init(path: plist, size: 10, status: .sudo)], home: fx.home), in: fx, t)

    #expect(t.events == [
        "sudo -v",
        "sudo -n /bin/launchctl bootout system \(plist)",
        "sudo -n /bin/mv -n -- \(plist) \(fx.home)/.Trash/com.example.daemon.plist",
    ])
    #expect(t.launchctlCalls.isEmpty)
}

/// The log's lines without their time stamp, split at the tabs.
private func logLines(_ fx: Fixture) throws -> [[Substring]] {
    try String(contentsOfFile: fx.log.path, encoding: .utf8).split(separator: "\n").map { Array($0.split(separator: "\t").dropFirst()) }
}

@Test func aStoppedAgentIsLoggedBeforeItsPlistAndShownUnderIt() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let plist = try fx.file("home/Library/LaunchAgents/com.example.agent.plist")
    let t = Transcript()
    t.answer = true

    let result = run(RemovalPlan(paths: [plist], home: fx.home), in: fx, t)

    #expect(result.moved == 1 && result.failed == 0)
    let moved = try #require(t.lines.firstIndex(of: "    moved   com.example.agent.plist"))
    #expect(t.lines[moved + 1] == "    stopped its launchd job")
    let log = try logLines(fx)
    #expect(log.count == 2)
    #expect(log.first == ["bootout", "-", Substring(plist), "launchctl bootout gui/\(getuid()): exit 0", "sudo=no"])
    #expect(log.last?.first == "moved")
}

@Test func aBootoutThatFailsIsLoggedAsItIsAndThePlistStillGoes() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let plist = try fx.file("home/Library/LaunchAgents/com.example.agent.plist")
    let t = Transcript()
    t.answer = true
    t.launchctlResult = (5, "Boot-out failed: 5: Input/output error\nTry re-running the command as root for richer errors.")

    let result = run(RemovalPlan(paths: [plist], home: fx.home), in: fx, t)

    // Not a failure of the removal: a job that wasn't loaded fails too.
    #expect(result.moved == 1 && result.failed == 0)
    #expect(!t.lines.contains { $0.contains("stopped") })
    let moved = try #require(t.lines.firstIndex(of: "    moved   com.example.agent.plist"))
    // On screen only the first line; the log keeps the whole message.
    #expect(t.lines[moved + 1] == "    launchctl bootout: exit 5 (Boot-out failed: 5: Input/output error)")
    let log = try logLines(fx)
    #expect(log.first == ["bootout", "-", Substring(plist),
                          "launchctl bootout gui/\(getuid()): exit 5: Boot-out failed: 5: Input/output error\\n"
                          + "Try re-running the command as root for richer errors.", "sudo=no"])
    #expect(!log.contains { $0.first == "failed" })
}

@Test func aDaemonStoppedWithSudoIsLoggedWithItsExitStatus() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let plist = try fx.file("home/Library/LaunchDaemons/com.example.daemon.plist")
    try fx.folder("home/.Trash")
    let t = Transcript()
    t.answer = true

    _ = run(RemovalPlan(items: [.init(path: plist, size: 10, status: .sudo)], home: fx.home), in: fx, t)

    // The fake sudo moves nothing, so the plist "fails"; what matters here is the bootout's line and log.
    #expect(t.lines.contains("    stopped its launchd job"))
    let log = try logLines(fx)
    #expect(log.first == ["bootout", "-", Substring(plist), "sudo -n /bin/launchctl bootout system: exit 0", "sudo=yes"])
}

@Test func aDaemonWhoseBootoutFailsShowsItsExitStatus() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let plist = try fx.file("home/Library/LaunchDaemons/com.example.daemon.plist")
    try fx.folder("home/.Trash")
    let t = Transcript()
    t.answer = true
    // The fake sudo gives one status to every call; here only the bootout fails.
    var statuses: [Int32] = [0, 3, 0]  // sudo -v, the bootout, mv
    let sudo: ([String]) -> Int32 = { arguments in
        _ = t.sudo(arguments)
        return statuses.isEmpty ? 0 : statuses.removeFirst()
    }

    _ = Remover.run(
        RemovalPlan(items: [.init(path: plist, size: 10, status: .sudo)], home: fx.home), dryRun: false,
        say: t.say, ask: t.ask, choose: t.choose, log: fx.log, sudo: sudo, launchctl: t.launchctl,
        tccutil: t.tccutil, trashItem: fx.trash)

    #expect(t.lines.contains("    sudo launchctl bootout: exit 3"))
    let log = try logLines(fx)
    #expect(log.first == ["bootout", "-", Substring(plist), "sudo -n /bin/launchctl bootout system: exit 3", "sudo=yes"])
}

@Test func nothingIsLoggedForAPlistThatIsNoLaunchdJob() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let plist = try fx.file("home/Library/Preferences/com.example.agent.plist")
    let t = Transcript()
    t.answer = true

    _ = run(RemovalPlan(paths: [plist], home: fx.home), in: fx, t)

    #expect(t.launchctlCalls.isEmpty)
    #expect(try !logLines(fx).contains { $0.first == "bootout" })
    #expect(!t.lines.contains { $0.contains("launchd") })
}

@Test func nothingIsStoppedInADryRunOrWhenTheAnswerIsNo() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let plist = try fx.file("home/Library/LaunchAgents/com.example.agent.plist")
    let t = Transcript()

    _ = run(RemovalPlan(paths: [plist], home: fx.home), in: fx, t, dryRun: true)
    _ = run(RemovalPlan(paths: [plist], home: fx.home), in: fx, t)

    #expect(t.events.isEmpty)
    #expect(Paths.exists(plist))
}

@Test func protectedPlistsAreNeverStopped() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let plist = try fx.file("home/.Trash/LaunchAgents/com.example.agent.plist")  // protected: already in the Trash
    let t = Transcript()
    t.answer = true

    let result = run(RemovalPlan(items: [.init(path: plist, size: 10, status: .trash)], home: fx.home), in: fx, t)

    #expect(t.events.isEmpty)
    #expect(result.failed == 1)
    #expect(Paths.exists(plist))
}

// MARK: - Privacy permissions (tccutil), with the fake tccutil

private func reset(_ app: String) -> RemovalPlan.PrivacyReset {
    RemovalPlan.PrivacyReset(app: app, name: "Foo", bundleID: "com.example.foo")
}

@Test func privacyResetIsAskedAfterTheYesAndRunsRightBeforeTheAppGoes() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let app = try fx.file("apps/Foo.app/Contents/Info.plist").replacingOccurrences(of: "/Contents/Info.plist", with: "")
    let cache = try fx.folder("home/Library/Caches/com.example.foo")
    let t = Transcript()
    t.answer = true

    let plan = RemovalPlan(paths: [app, cache], privacy: [reset(app)], home: fx.home)
    #expect(plan.render().contains("Privacy permissions, asked separately (macOS forgets what the app may access): 1 app"))
    #expect(plan.render().contains { $0.hasSuffix("  Foo  (tccutil reset All com.example.foo)") })
    let result = run(plan, in: fx, t)

    #expect(t.questions == ["Move 2 items, \(Size.format(plan.items.reduce(0) { $0 + $1.size })) to the Trash?",
                            "Also reset the privacy permissions of Foo (tccutil reset All com.example.foo)?"])
    #expect(t.events == ["tccutil reset All com.example.foo", "trash \(app)", "trash \(cache)"])
    #expect(t.lines.contains("    reset   privacy permissions of Foo"))
    #expect(t.lines.firstIndex(of: "    reset   privacy permissions of Foo")! > t.lines.firstIndex(of: "    moved   Foo.app")!)
    #expect(result.moved == 2 && result.failed == 0)
    // The log has it too, in the order it happened: the reset, then the app.
    let log = try String(contentsOfFile: fx.log.path, encoding: .utf8).split(separator: "\n").map { $0.split(separator: "\t").dropFirst() }
    #expect(log.first.map(Array.init) == ["reset", "-", Substring(app), "privacy permissions: tccutil reset All com.example.foo", "sudo=no"])
    #expect(log.dropFirst().first?.prefix(1) == ["moved"])
}

@Test func noPrivacyResetWithoutItsOwnYesOrWhenTheAppStays() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let app = try fx.folder("apps/Foo.app")
    let cache = try fx.folder("home/Library/Caches/com.example.foo")

    let no = Transcript()
    no.answers = [true, false]  // move: yes, reset: no
    _ = run(RemovalPlan(paths: [app], privacy: [reset(app)], home: fx.home), in: fx, no)
    #expect(no.tccutilCalls.isEmpty)
    #expect(!Paths.exists(app))

    // The app wasn't ticked: nothing to reset, nothing asked.
    let unticked = Transcript()
    unticked.answer = true
    let plan = RemovalPlan(paths: [cache], privacy: [reset(app)], home: fx.home)
    #expect(plan.privacy.isEmpty)
    _ = run(plan, in: fx, unticked)
    #expect(unticked.questions.count == 1 && unticked.tccutilCalls.isEmpty)
}

@Test func noPrivacyResetWhenTheMoveIsDeclinedOrInADryRun() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let app = try fx.folder("apps/Foo.app")
    let plan = RemovalPlan(paths: [app], privacy: [reset(app)], home: fx.home)

    let dry = Transcript()
    _ = run(plan, in: fx, dry, dryRun: true)
    #expect(dry.questions.isEmpty && dry.events.isEmpty)
    #expect(dry.lines.contains("--dry-run: would run tccutil reset All com.example.foo after its own yes."))

    let declined = Transcript()  // N to the move: the reset isn't even asked
    _ = run(plan, in: fx, declined)
    #expect(declined.questions.count == 1 && declined.events.isEmpty)
    #expect(Paths.exists(app))
}

@Test func aFailedPrivacyResetSaysWhatTccutilSaid() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let app = try fx.folder("apps/Foo.app")
    let t = Transcript()
    t.answer = true
    t.tccutilResult = (1, "tccutil: No such bundle identifier \"com.example.foo\"")

    let result = run(RemovalPlan(paths: [app], privacy: [reset(app)], home: fx.home), in: fx, t)

    #expect(t.lines.contains("    FAILED  privacy permissions of Foo: tccutil: No such bundle identifier \"com.example.foo\""))
    #expect(result.moved == 1 && result.failed == 1)
    let log = try String(contentsOfFile: fx.log.path, encoding: .utf8)
    #expect(log.contains("\tfailed\t-\t\(app)\tprivacy permissions: tccutil reset All com.example.foo: tccutil: No such bundle identifier"))
}

@Test func privacyResetForAnAppThatNeedsSudoRunsBeforeTheSudoMove() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let app = try fx.folder("apps/Foo.app")
    try fx.folder("home/.Trash")
    let t = Transcript()
    t.answer = true

    _ = run(RemovalPlan(items: [.init(path: app, size: 10, status: .sudo)], home: fx.home, privacy: [reset(app)]), in: fx, t)

    #expect(t.questions == ["\(app) (10 B) needs administrator rights (sudo). Continue?",
                            "Also reset the privacy permissions of Foo (tccutil reset All com.example.foo)?"])
    #expect(t.events == ["sudo -v", "tccutil reset All com.example.foo", "sudo -n /bin/mv -n -- \(app) \(fx.home)/.Trash/Foo.app"])
}

/// The only test that uses the real Trash: moves two tidy-test-* fixtures into ~/.Trash.
/// Runs only with TIDY_TRASH_TESTS=1.
@Test(.enabled(if: ProcessInfo.processInfo.environment["TIDY_TRASH_TESTS"] == "1"))
func realTrashMovesFixturesAndLogsThem() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let a = try fx.file("home/tidy-test-a.txt")
    let folder = fx.home + "/tidy-test-folder"
    try fx.file("home/tidy-test-folder/b.txt")
    let t = Transcript()
    t.answer = true

    let result = Remover.run(
        RemovalPlan(paths: [a, folder], home: fx.home), dryRun: false, say: t.say, ask: t.ask, choose: t.choose,
        log: fx.log, sudo: t.sudo, launchctl: t.launchctl, tccutil: t.tccutil, trashItem: Trash.system)

    #expect(result.moved == 2)
    #expect(!Paths.exists(a) && !Paths.exists(folder))
    let lines = try String(contentsOfFile: fx.log.path, encoding: .utf8).split(separator: "\n")
    #expect(lines.allSatisfy { $0.contains("\t\(Paths.home)/.Trash/tidy-test-") })
}

/// Uses the real Trash too: moves one symlink (to a fixture folder) into ~/.Trash. The link must go,
/// what it points to must stay. Runs only with TIDY_TRASH_TESTS=1.
@Test(.enabled(if: ProcessInfo.processInfo.environment["TIDY_TRASH_TESTS"] == "1"))
func realTrashMovesASymlinkNotWhatItPointsTo() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let target = try fx.folder("home/tidy-test-target")
    try fx.file("home/tidy-test-target/keep.txt")
    let link = fx.home + "/tidy-test-link"
    try FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: target)

    let destination = try Trash.move(link, home: fx.home, using: Trash.system)

    var st = stat()
    #expect(!Paths.exists(link))
    #expect(Paths.exists(target + "/keep.txt"))
    #expect(destination.hasPrefix(Paths.home + "/.Trash/tidy-test-link"))
    #expect(lstat(destination, &st) == 0 && (st.st_mode & S_IFMT) == S_IFLNK)
}

@Test func dotfilesGetABlockAndAQuestionOfTheirOwnAfterTheFuzzyOnes() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let sure = try fx.file("home/Library/Caches/sure")
    let fuzzy = try fx.file("home/Library/Caches/lookalike")
    let dotfile = try fx.file("home/.local/share/.tidytest_data")
    let both = try fx.file("home/.config/tidytest-both")  // in both blocks: the first one's
    let t = Transcript()
    t.answers = [true]
    t.choices = [.none, .all]  // fuzzy: none, dotfiles: all

    let plan = RemovalPlan(paths: [sure, fuzzy, dotfile, both], doubtful: [.fuzzy([fuzzy, both]), .dotfiles([dotfile, both])],
                           home: fx.home)
    let text = plan.render()
    let result = run(plan, in: fx, t)

    #expect(text.contains { $0.hasPrefix("Fuzzy matches, asked separately (only the name looks alike): 2 items") })
    #expect(text.contains { $0.hasPrefix("Dotfiles, asked separately (outside ~/Library, named after the app; ") && $0.contains(": 1 item") })
    #expect(t.questions.count == 3)
    #expect(t.questions[1].hasPrefix("Move the 2 fuzzy matches"))
    #expect(t.questions[2].hasPrefix("Move the 1 dotfile ("))
    #expect(t.lines.contains("Kept 2 fuzzy matches."))
    #expect(result.moved == 2)
    #expect(Set(fx.trashed()) == ["sure", ".tidytest_data"])
    #expect(Paths.exists(fuzzy) && Paths.exists(both))
}

@Test func aDryRunShowsBothDoubtfulBlocksWithoutAsking() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let fuzzy = try fx.file("home/Library/Caches/lookalike")
    let dotfile = try fx.file("home/.config/tidytest")
    let t = Transcript()

    _ = run(RemovalPlan(paths: [fuzzy, dotfile], doubtful: [.fuzzy([fuzzy]), .dotfiles([dotfile])], home: fx.home), in: fx, t,
            dryRun: true)

    #expect(t.questions.isEmpty)
    #expect(t.lines.contains { $0.hasPrefix("Fuzzy matches, asked separately") })
    #expect(t.lines.contains { $0.hasPrefix("Dotfiles, asked separately") })
    #expect(fx.trashed().isEmpty)
}

// MARK: - More than one thing at once

/// Foo.app with a launch agent, a fuzzy match and a dotfile, in another order than they go in.
private func fooPlan(_ fx: Fixture) throws -> (app: String, agent: String, fuzzy: String, dotfile: String, plan: RemovalPlan) {
    let app = try makeApp(fx, "home/Applications/Foo.app", bundleID: "com.example.foo")
    let agent = try fx.file("home/Library/LaunchAgents/com.example.foo.plist")
    let fuzzy = try fx.file("home/Library/Caches/foolike")
    let dotfile = try fx.file("home/.config/foo")
    return (app, agent, fuzzy, dotfile,
            RemovalPlan(paths: [dotfile, fuzzy, app, agent], doubtful: [.fuzzy([fuzzy]), .dotfiles([dotfile])],
                        privacy: [reset(app)], home: fx.home))
}

@Test func everyStepHappensAndIsLoggedInOrder() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let foo = try fooPlan(fx)
    let t = Transcript()
    t.answer = true
    t.choices = [.all, .all]

    let result = run(foo.plan, in: fx, t)

    #expect(result.moved == 4 && result.failed == 0)
    #expect(t.events == ["tccutil reset All com.example.foo", "trash \(foo.app)",
                         "launchctl bootout gui/\(getuid()) \(foo.agent)", "trash \(foo.agent)",
                         "trash \(foo.fuzzy)", "trash \(foo.dotfile)"])
    #expect(try logLines(fx).map(\.first) == ["reset", "moved", "bootout", "moved", "moved", "moved"])
}

@Test func theRestStillGoesWhenTheAppStays() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let foo = try fooPlan(fx)
    try FileManager.default.moveItem(atPath: foo.app, toPath: foo.app + ".old")
    try makeApp(fx, "home/Applications/Foo.app", bundleID: "com.example.foo")  // another one by that name
    let t = Transcript()
    t.answer = true
    t.choices = [.all, .all]

    let result = run(foo.plan, in: fx, t)

    #expect(result.moved == 3 && result.failed == 1 && Paths.exists(foo.app))
    #expect(t.events.filter { $0.hasPrefix("trash") } == [foo.agent, foo.fuzzy, foo.dotfile].map { "trash " + $0 })
    #expect(t.lines.contains { $0.hasPrefix("Done: 3 items (") && $0.hasSuffix("moved to the Trash, 1 failed (see above).") })
}

@Test func aFailedMoveAndAFailedResetOfOneAppBothCount() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let app = try fx.folder("apps/Foo.app")
    let t = Transcript()
    t.answer = true
    t.tccutilResult = (1, "tccutil: No such bundle identifier")

    let result = Remover.run(
        RemovalPlan(paths: [app], privacy: [reset(app)], home: fx.home), dryRun: false, say: t.say, ask: t.ask,
        choose: t.choose, log: fx.log, sudo: t.sudo, launchctl: t.launchctl, tccutil: t.tccutil,
        trashItem: { _ in throw TidyError("short", detail: "the long story") })

    #expect(result.failed == 2 && result.moved == 0 && Paths.exists(app))
    #expect(t.lines.contains("    FAILED  Foo.app: short"))
    #expect(t.lines.contains("    FAILED  privacy permissions of Foo: tccutil: No such bundle identifier"))
    #expect(try logLines(fx).map(\.first) == ["failed", "failed"])
    #expect(try String(contentsOfFile: fx.log.path, encoding: .utf8).contains("the long story"))
}

@Test func aLogThatCantBeWrittenIsSaidOnceAndStopsNothing() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let files = try [fx.file("home/a"), fx.file("home/b")]
    try fx.folder("log")  // a folder where the log should be
    let t = Transcript()
    t.answer = true

    let result = run(RemovalPlan(paths: files, home: fx.home), in: fx, t)

    #expect(result.moved == 2 && result.failed == 0)
    #expect(t.lines.filter { $0.hasPrefix("WARNING: can't open the log ") }.count == 1)
    #expect(!t.lines.contains { $0.hasPrefix("Log: ") })
}
