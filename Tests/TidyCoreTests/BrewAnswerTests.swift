import Foundation
import Testing
@testable import TidyCore

// What happens when Homebrew is there but doesn't answer, or not completely, and which app is which cask's (phase 18).

private let list = "list --cask", info = "info --cask --json=v2 --installed", formulae = "list --formula"

/// brew's answers by command; a command that isn't in it failed.
private func inventory(_ answers: [String: String], caskroom: [String]? = []) -> BrewInventory {
    Brew.inventory(query: { answers[$0.joined(separator: " ")] }, caskroom: caskroom)
}

private func json(_ casks: String...) -> String { "{\"formulae\": [], \"casks\": [\(casks.joined(separator: ","))]}" }

private func cask(_ token: String, _ artifacts: String, old: String = "") -> String {
    "{\"token\": \"\(token)\", \"old_tokens\": [\(old)], \"artifacts\": [\(artifacts)]}"
}

/// The fixture's apps and what `casks` make of them, with everything brew has listed.
private func found(_ fx: Fixture, _ casks: String..., pkgutil: @escaping ([String]) -> String = { _ in "" }) -> Candidates.Found {
    let text = "{\"casks\": [\(casks.joined(separator: ","))]}"
    let names = (Brew.readCasks(text)?.casks ?? []).map(\.name)
    let brew = inventory([formulae: "", list: names.joined(separator: "\n"), info: text], caskroom: names)
    #expect(brew.problem == nil)
    return Candidates.find(apps: AppFinder.installedApps(in: [fx.root + "/apps"]), brew: brew, home: fx.home, pkgutil: pkgutil)
}

private func sources(_ found: Candidates.Found) -> [String: Candidate.Source] {
    Dictionary(uniqueKeysWithValues: found.list.map { ($0.name, $0.source) })
}

@Test func aCompleteAnswerHasNoProblem() {
    let discord = cask("discord", #"{"app": ["Discord.app"], "target": "/Applications/Discord.app"}"#)
    let brew = inventory([formulae: "cava\n", list: "discord\n", info: json(discord)], caskroom: ["discord"])
    #expect(brew.problem == nil && brew.packages.map(\.name) == ["cava", "discord"])
    // No casks at all is an answer too.
    #expect(inventory([formulae: "", list: "", info: json()]).problem == nil)
    // A cask brew renamed keeps its folder's old name until it's migrated.
    let renamed = cask("new-name", "", old: "\"old-name\"")
    #expect(inventory([formulae: "", list: "new-name", info: json(renamed)], caskroom: ["old-name"]).problem == nil)
}

@Test func everyMissingPartOfTheAnswerIsAProblem() throws {
    let discord = cask("discord", #"{"app": ["Discord.app"], "target": "/Applications/Discord.app"}"#)
    let all = [formulae: "cava\n", list: "discord\n", info: json(discord)]
    func without(_ key: String) -> [String: String] { all.filter { $0.key != key } }

    #expect(inventory(without(list), caskroom: ["discord"]).casksProblem == "Homebrew didn't answer (brew list --cask failed).")
    #expect(inventory(without(list), caskroom: ["discord"]).packages.map(\.name) == ["cava", "discord"])  // info still told
    #expect(inventory(without(info), caskroom: ["discord"]).casksProblem == "Homebrew didn't answer (brew info --cask failed).")
    #expect(inventory([:]).casksProblem != nil && inventory([:]).formulaeProblem != nil)
    #expect(inventory(all.merging([info: "Error: no"]) { $1 }).casksProblem?.contains("couldn't be read") == true)
    #expect(inventory(all.merging([info: "{\"casks\": [{\"token\": 1}]}", list: ""]) { $1 }).casksProblem != nil)
    #expect(inventory(all, caskroom: nil).casksProblem?.contains("can't be read") == true)
    // brew exits 0 and leaves out what it can't load: from info only, or from both.
    #expect(inventory(all.merging([list: "discord\nzoom"]) { $1 }, caskroom: []).casksProblem?.contains("the cask zoom") == true)
    let listed = inventory(all.merging([list: "discord\nzoom"]) { $1 }, caskroom: ["discord", "zoom"])
    #expect(listed.casksProblem?.contains("says nothing about the cask zoom") == true)
    #expect(inventory(all, caskroom: ["discord", "zoom"]).casksProblem?.contains("the cask zoom") == true)

    // Only the formulae missing says nothing about apps.
    let noFormulae = inventory(without(formulae), caskroom: ["discord"])
    #expect(noFormulae.casksProblem == nil && noFormulae.problem == "Homebrew didn't answer (brew list --formula failed).")
}

@Test func withoutAnAnswerAppsAreUnknownAndWithoutBrewManual() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    try makeApp(fx, "apps/Discord.app", bundleID: "com.hnc.Discord")
    try makeApp(fx, "apps/Godot.app", bundleID: "org.godotengine.godot")
    try makeApp(fx, "apps/Pages.app", bundleID: "com.apple.iWork.Pages", appStore: true)
    let apps = AppFinder.installedApps(in: [fx.root + "/apps"])
    func find(_ brew: BrewInventory) -> Candidates.Found {
        Candidates.find(apps: apps, brew: brew, home: fx.home, pkgutil: { _ in "" })
    }

    // No Homebrew on this Mac.
    let none = find(BrewInventory())
    #expect(sources(none) == ["Discord": .manual, "Godot": .manual, "Pages": .appStore])
    #expect(none.brewProblem == nil && none.unknownReason == nil)

    // brew is there, but nothing it's asked works.
    let silent = find(inventory([:]))
    #expect(sources(silent) == ["Discord": .unknown, "Godot": .unknown, "Pages": .appStore])
    let godot = try #require(silent.list.first { $0.name == "Godot" })
    #expect(godot.unknownReason == silent.unknownReason && godot.refusal?.contains("Homebrew didn't answer") == true)
    #expect(godot.refusal?.contains("taydic") == false)

    // Only `brew info` fails: the cask is known, its app isn't.
    let noInfo = find(inventory([formulae: "", list: "discord"], caskroom: ["discord"]))
    #expect(sources(noInfo)["Discord"] == .unknown && sources(noInfo)["discord"] == .brewCask)

    // Only `brew list --cask` fails: what info names is a cask's all the same.
    let discord = cask("discord", "{\"app\": [\"Discord.app\"], \"target\": \"\(fx.root)/apps/Discord.app\"}")
    let noList = find(inventory([formulae: "", info: json(discord)], caskroom: ["discord"]))
    #expect(sources(noList) == ["Discord": .brewCask, "Godot": .unknown, "Pages": .appStore])

    // Only the formulae missing: the apps are known.
    let noFormulae = find(inventory([list: "", info: json()]))
    #expect(sources(noFormulae)["Godot"] == .manual && noFormulae.brewProblem != nil && noFormulae.unknownReason == nil)
}

@Test func brewThatIsThereButCantRunIsNotNoBrew() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    #expect(!Brew.isThere(fx.root + "/bin/brew"))
    #expect(!Brew.isThere(try fx.file("file") + "/brew"))
    let broken = try fx.file("bin/brew")  // not executable
    #expect(Brew.isThere(broken))
    try FileManager.default.createSymbolicLink(atPath: fx.root + "/bin/link", withDestinationPath: "gone")
    #expect(Brew.isThere(fx.root + "/bin/link"))

    func status(_ program: String) -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: program)
        return Brew.output(of: process).status
    }
    #expect(status(broken) == -1)
    #expect(status("/usr/bin/false") == 1)
    #expect(status("/usr/bin/true") == 0)

    // What a failed command printed is no answer.
    func answer(_ script: String) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", script]
        return Brew.answer(of: process)
    }
    #expect(answer("echo discord") == "discord\n")
    #expect(answer("echo discord; exit 1") == nil)
    #expect(answer("echo discord; kill -9 $$") == nil)
    #expect(try source("Brew.swift").contains("inventory(query: answer, caskroom: caskFolders(in: caskroom))"))

    try fx.folder("Caskroom/discord")
    try fx.file("Caskroom/.DS_Store")
    #expect(Brew.caskFolders(in: fx.root + "/Caskroom") == ["discord"])
    #expect(Brew.caskFolders(in: fx.root + "/none") == [])
    #expect(Brew.caskFolders(in: broken) == nil)
}

@Test func everyAppOfACaskIsTheCasks() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    for name in ["One", "Two", "Other", "Copy"] { try makeApp(fx, "apps/\(name).app", bundleID: "com.tidytest.\(name)") }
    try makeApp(fx, "apps/Elsewhere/One.app", bundleID: "com.tidytest.One")
    let both = cask("pair", "{\"app\": [\"One.app\"], \"target\": \"\(fx.root)/apps/One.app\"}, "
        + "{\"app\": [\"Two.app\"], \"target\": \"\(fx.root)/apps/Two.app\"}")

    let all = found(fx, both)

    let pair = all.list.filter { $0.source == .brewCask }
    #expect(pair.map(\.path) == [fx.root + "/apps/One.app", fx.root + "/apps/Two.app"])  // not the copy by the same name
    #expect(all.list.filter { $0.source == .manual }.count == 3)
    #expect(all.others(with: pair[0]).map(\.name) == ["Two"])
    #expect(all.others(with: try #require(all.list.first { $0.name == "Other" })).isEmpty)
    // One run of brew removes both, so a name they share is one match.
    #expect(Candidates.matches("pair", in: all.list).count == 1)
    #expect(Candidates.matches("two", in: all.list).map(\.name) == ["Two"])
}

@Test func anAppACasksInstallerPutThereIsTheCasks() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    for name in ["zoom.us", "Word", "Other", "Quit"] { try makeApp(fx, "apps/\(name).app", bundleID: "com.tidytest.\(name)") }
    try makeApp(fx, "apps/Racket v9/DrRacket.app", bundleID: "org.racket.drracket")
    let pkg = #"{"pkg": ["Install.pkg"]}"#

    // What brew deletes with it, wildcards too.
    let deletes = cask("zoom", "\(pkg), {\"uninstall\": [{\"delete\": [\"\(fx.root)/apps/zoom.*.app\", \"/nope\"], \"quit\": \"com.tidytest.Quit\"}]}")
    // What its .pkg installed, by its receipts.
    let receipts = cask("word", "\(pkg), {\"uninstall\": [{\"pkgutil\": \"com.ms.word.*\"}]}")
    // A folder brew puts in place.
    let suite = cask("racket", "{\"suite\": [\"Racket v9\"], \"target\": \"\(fx.root)/apps/Racket v9\"}")
    let all = found(fx, deletes, receipts, suite) { arguments in
        switch arguments {
        case ["--pkgs=com.ms.word.*"]: "com.ms.word.app\n"
        case ["--pkg-info", "com.ms.word.app"]: "package-id: com.ms.word.app\nvolume: /\nlocation: \(fx.root.dropFirst())/apps\n"
        case ["--files", "com.ms.word.app", "--only-dirs"]: "Word.app\nWord.app/Contents\n"
        default: ""
        }
    }

    #expect(sources(all) == ["zoom.us": .brewCask, "Word": .brewCask, "DrRacket": .brewCask, "Other": .manual, "Quit": .manual])
    #expect(all.list.first { $0.name == "Word" }?.package?.name == "word")
    #expect(all.unknownReason == nil)
}

@Test func aFolderForAllAppsIsNeverOneCasks() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let app = try #require(AppFinder.load(try makeApp(fx, "home/Applications/Other.app", bundleID: "com.tidytest.Other")))
    let greedy = cask("greedy", #"{"uninstall": [{"delete": ["~/Applications", "/Applications"]}]}"#)
    let package = try #require(Brew.parseCasks(json(greedy)).first)
    #expect(package.places.count == 2)
    #expect(CaskApps.find(package, among: [app], byName: true, home: fx.home, pkgutil: { _ in "" }).apps.isEmpty)
}

@Test func aCaskWhoseInstallerLeftNoTraceMakesAppsUnknownAndIsNamed() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    try makeApp(fx, "apps/Other.app", bundleID: "com.tidytest.Other")
    let installer = cask("mystery", #"{"installer": [{"manual": "Install.app"}]}, {"uninstall": [{"pkgutil": "com.mystery"}]}"#)
    let font = cask("some-font", #"{"font": ["SomeFont.ttf"], "target": "/nope/SomeFont.ttf"}"#)

    let all = found(fx, installer, font)

    #expect(sources(all)["Other"] == .unknown)
    #expect(all.unknownReason?.contains("cask mystery (Homebrew) has an installer of its own") == true)
    #expect(all.brewProblem == nil)  // brew did answer
    // With a receipt it's known what it installed: no app here.
    #expect(sources(found(fx, installer, font) { $0 == ["--pkgs=com.mystery"] ? "com.mystery" : "" })["Other"] == .manual)
    // A cask that only places files names them all.
    #expect(sources(found(fx, font))["Other"] == .manual)
}

@Test func aPathToAnAppIsUnknownToo() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let elsewhere = try makeApp(fx, "elsewhere/Tool.app", bundleID: "com.tidytest.tool")
    let copy = try makeApp(fx, "downloads/Tool.app", bundleID: "com.tidytest.tool")
    func at(_ path: String, _ brew: BrewInventory) -> Candidate? {
        Candidates.app(at: path, in: Candidates.find(apps: [], brew: brew, home: fx.home, pkgutil: { _ in "" }),
                       home: fx.home, pkgutil: { _ in "" })
    }
    #expect(at(elsewhere, inventory([:]))?.source == .unknown)
    #expect(at(elsewhere, BrewInventory())?.source == .manual)
    // brew --appdir: only at the very path brew gives.
    let tool = cask("tool", "{\"app\": [\"Tool.app\"], \"target\": \"\(elsewhere)\"}")
    let brew = inventory([formulae: "", list: "tool", info: json(tool)], caskroom: ["tool"])
    #expect(at(elsewhere, brew)?.package?.name == "tool")
    #expect(at(copy, brew)?.source == .manual)
}

@Test func theUninstallListRefusesWhatIsOrMayBeHomebrews() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    func app(_ name: String) throws -> App {
        try #require(AppFinder.load(try makeApp(fx, "home/Applications/\(name).app", bundleID: "com.tidytest.\(name)")))
    }
    let candidates = [
        Candidate(app: try app("Mine")),
        Candidate(app: try app("Maybe"), unknownReason: "Homebrew didn't answer."),
        Candidate(package: BrewPackage(name: "cask", kind: .cask, apps: []), app: try app("Brews")),
    ]

    let list = UninstallList.find(for: candidates, home: fx.home) { _ in ([], [:], []) }

    #expect(list.paths == [fx.home + "/Applications/Mine.app"])
    #expect(candidates.compactMap(\.refusal) == ["Maybe can't be uninstalled now: it may be Homebrew's. Homebrew didn't answer.",
                                                 "Brews is Homebrew's (cask): brew removes it."])
    #expect(list.plan(for: candidates.map(\.path), others: { _ in [] }).privacy.map(\.name) == ["Mine"])
}

@Test func withoutBrewsNamesNoOrphanHasHighConfidence() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    try fx.folder("home/Library/Application Support/com.gone.tool")
    func note(_ allNamesKnown: Bool) -> String? {
        Junk.orphans(home: fx.home, claimedIDs: [], names: [], spotlight: { _ in false }, allNamesKnown: allNamesKnown).first?.note
    }
    #expect(note(true) == "high confidence")
    #expect(note(false) == "low confidence")
}

/// The text of one of TidyCore's source files, or of all of them.
private func source(_ name: String? = nil) throws -> String {
    let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().path + "/../../Sources/TidyCore/"
    return try (name.map { [$0] } ?? AppFinder.contents(of: folder)).map { try String(contentsOfFile: folder + $0, encoding: .utf8) }
        .joined(separator: "\n")
}

@Test func brewNeverUpdatesItselfWhateverItsAsked() throws {
    #expect(Brew.brewProcess(["list"]).environment?["HOMEBREW_NO_AUTO_UPDATE"] == "1")
    #expect(Brew.noAutoUpdate == ["HOMEBREW_NO_AUTO_UPDATE": "1"])
    // Only two places start brew, and both pass it on.
    let brew = try source("Brew.swift"), all = try source()
    #expect(brew.contains("Spawn.run(executable, arguments, environment: noAutoUpdate)"))
    #expect(brew.components(separatedBy: "Process()").count == 2 && brew.components(separatedBy: "Spawn.run(").count == 2)
    #expect(all.components(separatedBy: "homebrew/bin/brew").count == 2)
    #expect(!all.contains("Brew.executable"))
}

@Test func appsAreOnlyEverAskedToQuit() throws {
    let all = try source()
    #expect(all.contains("$0.terminate()"))
    #expect(!all.contains("forceTerminate") && !all.contains("SIGKILL") && !all.contains("SIGTERM"))
    // `kill` only with signal 0: does the process still exist?
    #expect(all.components(separatedBy: "kill(").count == 2 && all.contains("kill($0, 0)"))
}
