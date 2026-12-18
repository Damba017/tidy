import Foundation
import Testing
@testable import TidyCore

/// The shape `brew info --cask --json=v2 --installed` gives (taken from Homebrew 7.0.9).
private let casksJSON = """
{
  "formulae": [],
  "casks": [
    {
      "token": "discord",
      "artifacts": [
        {"uninstall": [{"launchctl": "com.discord.discord.ShipIt", "quit": ["com.hnc.Discord"]}]},
        {"app": ["Discord.app"], "target": "/Applications/Discord.app"},
        {"zap": [{"trash": ["~/Library/Application Support/discord"]}]}
      ]
    },
    {"token": "renamed", "artifacts": [{"app": ["Weird Name.app", {"target": "Nice Name.app"}]}]},
    {"token": "some-font", "artifacts": [{"font": ["SomeFont.ttf"]}]}
  ]
}
"""

/// Stands in for brew: answers queries from a table and records uninstall runs, running nothing.
final class FakeBrew {
    var answers: [String: String] = [:]
    var runs: [[String]] = []
    /// Every query and run, in order: "query info --cask …", "run uninstall --cask …".
    var calls: [String] = []
    var status: Int32 = 0
    /// What brew's uninstall does to the fixture, e.g. remove the cask's app.
    var onRun: () -> Void = {}

    func query(_ arguments: [String]) -> String {
        calls.append("query " + arguments.joined(separator: " "))
        return answers[arguments.joined(separator: " ")] ?? ""
    }

    func run(_ arguments: [String]) -> Int32 {
        runs.append(arguments)
        calls.append("run " + arguments.joined(separator: " "))
        onRun()
        return status
    }
}

@Test func casksAreReadFromBrewJSON() {
    let casks = Brew.parseCasks(casksJSON)
    #expect(casks.map(\.name) == ["discord", "renamed", "some-font"])
    #expect(casks.map(\.apps) == [["Discord.app"], ["Nice Name.app", "Weird Name.app"], []])
    #expect(Brew.parseCasks("not json").isEmpty)
}

@Test func installedListsFormulaeAndCasks() {
    let brew = FakeBrew()
    brew.answers = [
        "list --formula": "cava\nfastfetch\n",
        "list --cask": "discord\n",
        "info --cask --json=v2 --installed": casksJSON,
    ]
    let packages = Brew.installed(query: brew.query)
    #expect(packages.map(\.name) == ["cava", "fastfetch", "discord"])
    #expect(packages.map(\.kind) == [.formula, .formula, .cask])
    #expect(packages[2].apps == ["Discord.app"])
    #expect(brew.runs.isEmpty)
}

@Test func aCaskAppIsOneCandidate() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    try makeApp(fx, "apps/Discord.app", bundleID: "com.hnc.Discord")
    try makeApp(fx, "apps/Godot.app", bundleID: "org.godotengine.godot")
    try makeApp(fx, "apps/Pages.app", bundleID: "com.apple.iWork.Pages", appStore: true)
    let packages = [
        BrewPackage(name: "discord", kind: .cask, apps: ["Discord.app"]),
        BrewPackage(name: "fastfetch", kind: .formula, apps: []),
    ]

    let candidates = Candidates.combine(apps: AppFinder.installedApps(in: [fx.root + "/apps"]), packages: packages)

    #expect(candidates.map(\.name) == ["Discord", "fastfetch", "Godot", "Pages"])
    #expect(candidates.map(\.source) == [.brewCask, .brewFormula, .manual, .appStore])
    #expect(candidates[0].path == fx.root + "/apps/Discord.app")
    #expect(candidates[1].path == "/opt/homebrew/Cellar/fastfetch")
    #expect(candidates[0].names == ["Discord"])  // the cask token "discord" is the same name, listed once
}

@Test func uninstallArgumentsOnlyZapWhenAsked() {
    let cask = BrewPackage(name: "discord", kind: .cask, apps: [])
    let formula = BrewPackage(name: "fastfetch", kind: .formula, apps: [])
    #expect(Brew.uninstallArguments(formula, zap: false) == ["uninstall", "fastfetch"])
    #expect(Brew.uninstallArguments(cask, zap: false) == ["uninstall", "--cask", "discord"])
    #expect(Brew.uninstallArguments(cask, zap: true) == ["uninstall", "--zap", "--cask", "discord"])
}

@Test func dotfilesOfACommandLineTool() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    try fx.file("home/.config/tidytesttool/config.toml")
    try fx.folder("home/.cache/tidytesttool")
    try fx.file("home/.tidytesttoolrc")
    try fx.file("home/.config/other/x")

    let found = Leftovers.dotfiles(for: "tidytesttool", home: fx.home)

    #expect(found.map(\.path).sorted() == [
        fx.home + "/.cache/tidytesttool", fx.home + "/.config/tidytesttool", fx.home + "/.tidytesttoolrc",
    ])
    #expect(found.allSatisfy { $0.match == .name })
    #expect(Leftovers.dotfiles(for: "../etc", home: fx.home).isEmpty)
}

// MARK: - The brew flow, with fake brew and the fake Trash

private func formula(_ name: String) -> Candidate {
    Candidate(package: BrewPackage(name: name, kind: .formula, apps: []))
}

/// Runs BrewFlow with fakes for brew, the questions and the safety core. macOS's own tools: the fixture's bin/;
/// the temp and cache folders: its T/ and C/; brew's Cellar: its Cellar/. `processes`: the executables of what's running.
private func flow(_ candidate: Candidate, in fx: Fixture, _ t: Transcript, _ brew: FakeBrew, dryRun: Bool = false,
                  others: [App] = [], processes: [String] = []) -> Bool {
    BrewFlow.run(
        candidate, dryRun: dryRun, say: t.say, ask: t.ask, home: fx.home, temp: [fx.root + "/T", fx.root + "/C"],
        toolFolders: [fx.root + "/bin"], others: others, processes: processes, cellar: fx.root + "/Cellar",
        query: brew.query, brew: brew.run,
        remove: { plan in
            _ = Remover.run(plan, dryRun: dryRun, say: t.say, ask: t.ask, choose: t.choose, log: fx.log, sudo: t.sudo,
                            launchctl: t.launchctl, tccutil: t.tccutil, trashItem: fx.trash)
        })
}

@Test func dryRunNeverRunsBrewAndOnlyShowsTheLeftovers() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let config = try fx.file("home/.config/tidytesttool/config")
    let brew = FakeBrew()
    let t = Transcript()
    t.answer = true

    #expect(flow(formula("tidytesttool"), in: fx, t, brew, dryRun: true))

    #expect(brew.runs.isEmpty)
    #expect(t.questions.isEmpty)
    #expect(t.lines.contains("--dry-run: would run: brew uninstall tidytesttool"))
    #expect(t.lines.contains(Output.folderLine(fx.home + "/.config")) && t.lines.contains { $0.hasSuffix("  tidytesttool") })
    #expect(Paths.exists(config))
}

@Test func libraryFoldersBrewLeftoversCantBeSearchedInAreNamed() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let cookies = try fx.folder("home/Library/Cookies")
    chmod(cookies, 0)
    defer { chmod(cookies, 0o755) }
    let t = Transcript()

    _ = flow(formula("tidytesttool"), in: fx, t, FakeBrew(), dryRun: true)

    #expect(t.lines.contains("Not searched, so leftovers in there can't be found:"))
    #expect(t.lines.contains("  \(cookies)/  (Permission denied)"))
}

@Test func sayingNoSkipsBrewAndTheLeftovers() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let config = try fx.file("home/.config/tidytesttool/config")
    let brew = FakeBrew()
    let t = Transcript()

    #expect(!flow(formula("tidytesttool"), in: fx, t, brew))

    #expect(brew.runs.isEmpty)
    #expect(t.questions == ["Uninstall tidytesttool (via brew)?"])
    #expect(Paths.exists(config))
}

@Test func yesRunsBrewThenOffersTheLeftoversForTheTrash() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let config = try fx.folder("home/.config/tidytesttool")
    let brew = FakeBrew()
    let t = Transcript()
    t.answers = [true, true]

    #expect(flow(formula("tidytesttool"), in: fx, t, brew))

    #expect(brew.runs == [["uninstall", "tidytesttool"]])
    #expect(t.questions.count == 2)
    #expect(t.questions[1].hasPrefix("Move 1 item"))
    #expect(!Paths.exists(config))
    #expect(fx.trashed() == ["tidytesttool"])
}

@Test func dotfilesOfAToolMacOSHasTooStay() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    try fx.file("bin/tidytesttool")  // macOS's own tool of that name, like /bin/zsh
    let rc = try fx.file("home/.tidytesttoolrc")
    let config = try fx.file("home/.config/tidytesttool/config")
    let brew = FakeBrew()
    let t = Transcript()
    t.answer = true

    #expect(flow(formula("tidytesttool"), in: fx, t, brew))

    #expect(brew.runs == [["uninstall", "tidytesttool"]])
    #expect(t.lines.contains {
        $0.hasPrefix("Kept ") && $0.contains(".tidytesttoolrc") && $0.contains("(\(fx.root)/bin/tidytesttool) uses them too")
    })
    #expect(t.lines.contains("No other leftovers found for tidytesttool."))
    #expect(Paths.exists(rc) && Paths.exists(config))
    #expect(fx.trashed().isEmpty)
}

@Test func aCasksLeftoversLeaveAnotherAppsFilesAlone() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let own = try fx.folder("home/Library/Caches/com.example.tidytest")
    let beta = try fx.folder("home/Library/Caches/com.example.tidytest.beta")  // another app, still installed
    let app = App(path: fx.root + "/apps/TidyTest.app", bundleID: "com.example.tidytest", bundleName: nil,
                  displayName: nil, executable: nil, source: .manual)
    let cask = Candidate(package: BrewPackage(name: "tidytestcask", kind: .cask, apps: ["TidyTest.app"]), app: app)
    let brew = FakeBrew()
    let t = Transcript()
    t.answers = [true, false, true]  // uninstall: yes, --zap: no, leftovers: yes

    let installedBeta = App(path: fx.root + "/apps/TidyTest Beta.app", bundleID: "com.example.tidytest.beta",
                            bundleName: nil, displayName: nil, executable: nil, source: .manual)
    #expect(flow(cask, in: fx, t, brew, others: [installedBeta]))

    #expect(!Paths.exists(own))
    #expect(Paths.exists(beta))
    #expect(fx.trashed() == ["com.example.tidytest"])
}

@Test func aCasksBackgroundDownloadFolderIsASureLeftover() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let own = try fx.folder("home/Library/Caches/com.apple.nsurlsessiond/Downloads/com.example.tidytest")
    let apples = try fx.folder("home/Library/Caches/com.apple.nsurlsessiond/Downloads/com.apple.bird")
    let app = App(path: fx.root + "/apps/TidyTest.app", bundleID: "com.example.tidytest", bundleName: nil,
                  displayName: nil, executable: nil, source: .manual)
    let cask = Candidate(package: BrewPackage(name: "tidytestcask", kind: .cask, apps: ["TidyTest.app"]), app: app)
    let t = Transcript()
    t.answers = [true, false, true]  // uninstall: yes, --zap: no, leftovers: yes

    #expect(flow(cask, in: fx, t, FakeBrew()))

    // On the one y/N for the sure items, not asked separately.
    #expect(t.questions.last?.hasPrefix("Move 1 item, ") == true)
    #expect(!Paths.exists(own))
    #expect(Paths.exists(apples))
    #expect(fx.trashed() == ["com.example.tidytest"])
}

@Test func tempFilesOfAToolThatStillRunsStay() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let temp = try fx.folder("T/tidytesttool")
    let cache = try fx.folder("C/tidytesttool")
    let config = try fx.folder("home/.config/tidytesttool")
    let t = Transcript()
    t.answer = true

    // A server of the formula still runs (its binary may already be gone): it uses its temp files.
    #expect(flow(formula("tidytesttool"), in: fx, t, FakeBrew(), processes: ["/opt/homebrew/Cellar/x/bin/TidyTestTool"]))

    #expect(t.lines.contains { $0.hasPrefix("Kept ") && $0.hasSuffix("tidytesttool is still running (/opt/homebrew/Cellar/x/bin/TidyTestTool).") })
    #expect(Paths.exists(temp) && Paths.exists(cache))
    #expect(!Paths.exists(config))

    // Once it's stopped, they're leftovers like the rest.
    let again = Transcript()
    again.answer = true
    #expect(flow(formula("tidytesttool"), in: fx, again, FakeBrew()))
    #expect(!Paths.exists(temp) && !Paths.exists(cache))
}

@Test func macOSOwnToolsAreFound() {
    #expect(Leftovers.macOSTool("zsh", in: Leftovers.macOSToolFolders) == "/bin/zsh")
    #expect(Leftovers.macOSTool("vim", in: Leftovers.macOSToolFolders) == "/usr/bin/vim")
    #expect(Leftovers.macOSTool("fastfetch", in: Leftovers.macOSToolFolders) == nil)
    #expect(Leftovers.macOSTool("../bin/zsh", in: Leftovers.macOSToolFolders) == nil)
    // A tool that goes by another name on macOS but reads the same dotfiles.
    #expect(Leftovers.macOSTool("sqlite", in: Leftovers.macOSToolFolders) == "/usr/bin/sqlite3")
    #expect(Leftovers.macOSTool("cups", in: Leftovers.macOSToolFolders) == "/usr/bin/lpoptions")
}

@Test func dotfilesOfAToolMacOSHasUnderAnotherNameStay() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    try fx.file("bin/sqlite3")
    try fx.file("bin/lpoptions")
    #expect(Leftovers.macOSTool("SQLite", in: [fx.root + "/bin"]) == fx.root + "/bin/sqlite3")
    #expect(Leftovers.macOSTool("sqlite3", in: [fx.root + "/bin"]) == fx.root + "/bin/sqlite3")
    #expect(Leftovers.macOSTool("sqlite", in: [fx.root + "/nothing"]) == nil)
    let sqliterc = try fx.file("home/.sqliterc")
    let history = try fx.file("home/.sqlite_history")
    let cups = try fx.file("home/.cups/lpoptions")
    let brew = FakeBrew()
    brew.answers["uninstall --dry-run sqlite"] = "==> Would autoremove 1 unneeded formula:\ncups\n"
    brew.answers["list --formula"] = "cups\nsqlite\n"
    brew.onRun = { brew.answers["list --formula"] = "" }
    let t = Transcript()
    t.answer = true

    #expect(flow(formula("sqlite"), in: fx, t, brew))

    // The package itself, and a dependency brew removed with it.
    #expect(t.lines.contains("Kept \(sqliterc): macOS's own sqlite (\(fx.root)/bin/sqlite3) uses it too."))
    #expect(t.lines.contains("Kept \(fx.home)/.cups: macOS's own cups (\(fx.root)/bin/lpoptions) uses it too."))
    #expect(!t.lines.contains { $0.hasPrefix("Dotfiles") })
    #expect(t.questions == ["Uninstall sqlite (via brew)?"])
    #expect([sqliterc, history, cups].allSatisfy(Paths.exists))
}

@Test func failedBrewUninstallLeavesTheLeftoversAlone() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let config = try fx.folder("home/.config/tidytesttool")
    let brew = FakeBrew()
    brew.status = 1
    let t = Transcript()
    t.answer = true

    #expect(!flow(formula("tidytesttool"), in: fx, t, brew))

    #expect(t.questions.count == 1)
    #expect(Paths.exists(config))
}

@Test func dependentsAreWarnedAbout() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let brew = FakeBrew()
    brew.answers = ["uses --installed fftw": "cava\n"]
    let t = Transcript()

    _ = flow(formula("fftw"), in: fx, t, brew, dryRun: true)

    #expect(t.lines.contains { $0.hasPrefix("Warning: cava depends on fftw") })
}

@Test func casksAskAboutZapAndDefaultToNo() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let cask = Candidate(package: BrewPackage(name: "tidytestcask", kind: .cask, apps: []))
    let brew = FakeBrew()

    let noZap = Transcript()
    noZap.answers = [true, false]
    _ = flow(cask, in: fx, noZap, brew)
    let zap = Transcript()
    zap.answers = [true, true]
    _ = flow(cask, in: fx, zap, brew)

    #expect(noZap.questions == ["Uninstall tidytestcask (via brew)?", "Use --zap?"])
    #expect(brew.runs == [["uninstall", "--cask", "tidytestcask"], ["uninstall", "--zap", "--cask", "tidytestcask"]])
}

// MARK: - The cask's zap list, offered for the Trash when the answer to --zap is no

/// What `brew info --cask --json=v2 tidytestcask` gives, with these zap stanzas.
private func zapJSON(_ stanzas: String) -> String {
    """
    {"formulae": [], "casks": [{"token": "tidytestcask", "artifacts": [
      {"uninstall": [{"quit": "com.example.tidytest", "delete": "/Library/TidyTest/uninstall-only"}]},
      {"app": ["TidyTest.app"]},
      {"zap": [\(stanzas)]}
    ]}]}
    """
}

/// A cask with an app TidyTest.app (bundle ID com.example.tidytest).
private func tidyTestCask(_ fx: Fixture) -> Candidate {
    let app = App(path: fx.root + "/apps/TidyTest.app", bundleID: "com.example.tidytest", bundleName: nil,
                  displayName: nil, executable: nil, source: .manual)
    return Candidate(package: BrewPackage(name: "tidytestcask", kind: .cask, apps: ["TidyTest.app"]), app: app)
}

@Test func zapPathsAreReadFromBrewJSON() {
    // As Homebrew gave it for the zen cask on 2026-11-02 (shortened).
    let zen = """
        {"formulae": [], "casks": [{"token": "zen", "artifacts": [
          {"app": ["Zen.app"]},
          {"uninstall": [{"quit": "app.zen-browser.zen"}]},
          {"zap": [{"trash": ["~/Library/Application Support/Zen", "~/Library/Caches/Mozilla/updates/Applications/Zen"],
                    "rmdir": "~/Library/Caches/Mozilla"}]}
        ]}]}
        """
    #expect(Brew.zapPaths(zen) == ["~/Library/Application Support/Zen", "~/Library/Caches/Mozilla/updates/Applications/Zen"])

    // trash and delete, as a list or one string; the uninstall stanza's delete is brew's own business.
    let json = zapJSON("""
        {"trash": "~/Library/Caches/TidyTest", "delete": ["~/.tidytest"], "launchctl": "com.example.tidytest.agent"},
        {"trash": ["~/Library/Preferences/com.example.tidytest*.plist"], "pkgutil": "com.example.tidytest.pkg"}
        """)
    #expect(Brew.zapPaths(json) == ["~/Library/Caches/TidyTest", "~/.tidytest", "~/Library/Preferences/com.example.tidytest*.plist"])

    #expect(Brew.zapPaths(#"{"casks": [{"token": "x", "artifacts": [{"app": ["X.app"]}]}]}"#) == [])
    #expect(Brew.zapPaths(#"{"formulae": [], "casks": []}"#) == nil)
    #expect(Brew.zapPaths("") == nil)
}

@Test func zapPatternsAreExpandedLikeBrewDoes() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let prefs = try fx.file("home/Library/Preferences/com.example.tidytest.plist")
    let helper = try fx.file("home/Library/Preferences/com.example.tidytest.helper.plist")
    let support = try fx.folder("home/Library/Application Support/TidyTest")

    #expect(ZapList.expand("~/Library/Preferences/com.example.tidytest*.plist", home: fx.home).sorted() == [helper, prefs])
    #expect(ZapList.expand("~/Library/Application Support/{TidyTest,Gone}", home: fx.home) == [support])
    #expect(ZapList.expand("~/Library/Application Support/tidytest", home: fx.home) == [support])  // as spelled on disk
    #expect(ZapList.expand(support, home: fx.home) == [support])
    #expect(ZapList.expand("~/Library/Caches/Gone", home: fx.home).isEmpty)
    #expect(ZapList.expand("~/Library/Caches/Gone*", home: fx.home).isEmpty)
    // Never relative, someone else's home, or with .. in it.
    #expect(ZapList.expand("Library/Preferences/com.example.tidytest.plist", home: fx.home).isEmpty)
    #expect(ZapList.expand("~root/Library", home: fx.home).isEmpty)
    #expect(ZapList.expand("~/Library/../Library/Preferences/com.example.tidytest.plist", home: fx.home).isEmpty)
}

@Test func zapListItemsAreSureOnlyWhenNamedAfterTheAppInALibraryFolder() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let deep = try fx.folder("home/Library/Caches/Vendor/updates/Applications/TidyTest")  // name
    let prefs = try fx.file("home/Library/Preferences/com.example.tidytest.plist")  // bundle ID
    let shared = try fx.folder("home/Library/Application Support/Vendor")  // the maker's, maybe shared
    let crash = try fx.file("home/Library/Logs/TidyTest_2026-11-02.crash")  // only fuzzy
    let documents = try fx.folder("home/Documents/TidyTest")  // named after it, but not in a Library folder
    let dotfile = try fx.folder("home/.tidytest")
    let recents = try fx.file("home/Library/Application Support/com.apple.sharedfilelist/x/com.example.tidytest.sfl3")
    try fx.folder("home/Library/Application Support/com.apple.sharedfilelist/x/com.apple.Safari.sfl3")  // Apple's own

    let found = ZapList.leftovers(
        ["~/Library/Caches/Vendor/updates/Applications/TidyTest", "~/Library/Preferences/com.example.tidytest*",
         "~/Library/Application Support/Vendor", "~/Library/Logs/TidyTest_*", "~/Documents/TidyTest", "~/.tidytest",
         "~/Library/Caches/Gone", "~/Library/Application Support/com.apple.sharedfilelist/x/*.sfl3",
         "~/Library/Application Support/com.apple.sharedfilelist"],
        bundleID: "com.example.tidytest", names: ["TidyTest", "tidytestcask"], app: nil, home: fx.home, others: [])
    let matches = Dictionary(found.map { ($0.path, $0.match) }, uniquingKeysWith: { first, _ in first })

    #expect(matches == [deep: .name, prefs: .bundleID, shared: .zap, crash: .zap, documents: .zap, dotfile: .zap,
                        recents: .bundleID])
    #expect(Leftover(path: shared, match: .zap).checkedByDefault == false)
}

@Test func zapListItemsOfAnotherAppAreLeftOut() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let own = try fx.folder("home/Library/Caches/com.example.tidytest")
    let holder = try fx.folder("home/Library/Application Support/Vendor")
    let inside = try makeApp(fx, "home/Library/Application Support/Vendor/Other.app", bundleID: "com.example.other")
    try fx.folder("home/Library/Caches/com.example.tidytest.beta")  // an installed beta's, longer bundle ID
    try fx.folder("home/Library/Caches/Other")  // the other app's name
    let app = try makeApp(fx, "apps/TidyTest.app", bundleID: "com.example.tidytest")  // still there in a dry run
    let others = [
        App(path: inside, bundleID: "com.example.other", bundleName: nil, displayName: nil, executable: nil, source: .manual),
        App(path: fx.root + "/apps/TidyTest Beta.app", bundleID: "com.example.tidytest.beta", bundleName: nil,
            displayName: nil, executable: nil, source: .manual),
    ]

    let found = ZapList.leftovers(
        ["~/Library/Caches/com.example.tidytest*", "~/Library/Application Support/Vendor", "~/Library/Caches/Other",
         holder + "/Other.app/Contents", app],
        bundleID: "com.example.tidytest", names: ["TidyTest"], app: app, home: fx.home, others: others)

    #expect(found.map(\.path) == [own])
}

@Test func zapListItemsTheDenylistRefusesAreLeftOut() {
    // Real folders, names only: nothing is moved, the list is just built.
    let found = ZapList.leftovers(["~/Library/Caches", "~/Library", "~", "/Library/Application Support", "/System/Library/*"],
                                  bundleID: "com.example.tidytest", names: ["TidyTest"], app: nil, home: Paths.home, others: [])
    #expect(found.isEmpty)
}

@Test func withoutZapTheCasksZapListIsOfferedForTheTrash() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let deep = try fx.folder("home/Library/Caches/Vendor/updates/Applications/TidyTest")
    try fx.file("home/Library/Caches/Vendor/updates/Applications/TidyTest/.parentlock")
    let cache = try fx.folder("home/Library/Caches/com.example.tidytest")  // taydic finds this one itself too
    let fuzzy = try fx.folder("home/Library/Caches/BetterTidyTest")  // only taydic's own search, fuzzy
    let shared = try fx.folder("home/Library/Application Support/Vendor")
    let brew = FakeBrew()
    brew.answers["info --cask --json=v2 tidytestcask"] = zapJSON("""
        {"trash": ["~/Library/Caches/Vendor/updates/Applications/TidyTest", "~/Library/Caches/com.example.tidytest",
                   "~/Library/Application Support/Vendor", "~/Library/Caches/Gone"],
         "rmdir": "~/Library/Caches/Vendor"}
        """)
    let t = Transcript()
    t.answers = [true, false, true]  // uninstall: yes, --zap: no, the sure items: yes; the uncertain ones: none

    #expect(flow(tidyTestCask(fx), in: fx, t, brew))

    // Read before the uninstall, while brew still has the cask.
    #expect(brew.calls == ["query uninstall --dry-run --cask tidytestcask", "query info --cask --json=v2 tidytestcask",
                           "query list --formula", "run uninstall --cask tidytestcask", "query list --formula"])
    #expect(t.lines.contains { $0.hasSuffix("  TidyTest  (from the cask's zap list)") })
    #expect(t.lines.contains { $0.hasSuffix("  com.example.tidytest") })  // found by taydic itself: no note
    #expect(t.lines.contains { $0.hasPrefix("Uncertain items, asked separately (they may belong to another app too): 2 items") })
    #expect(t.lines.contains { $0.hasSuffix("  Vendor  (from the cask's zap list)") })
    #expect(t.lines.contains { $0.hasSuffix("  BetterTidyTest  (fuzzy match)") })
    #expect(t.questions[2].hasPrefix("Move 2 items, "))
    #expect(t.questions.last?.hasPrefix("Move the 2 uncertain items (") == true)
    #expect(fx.trashed().sorted() == ["TidyTest", "com.example.tidytest"])
    #expect(!Paths.exists(deep) && !Paths.exists(cache))
    #expect(Paths.exists(shared) && Paths.exists(fuzzy))
    #expect(Paths.exists(fx.home + "/Library/Caches/Vendor/updates/Applications"))  // rmdir is left out
}

@Test func withZapOrForAFormulaTheZapListIsNotRead() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let deep = try fx.folder("home/Library/Caches/Vendor/updates/Applications/TidyTest")
    let brew = FakeBrew()
    brew.answers["info --cask --json=v2 tidytestcask"] = zapJSON(#"{"trash": "~/Library/Caches/Vendor/updates/Applications/TidyTest"}"#)
    let t = Transcript()
    t.answers = [true, true]  // uninstall: yes, --zap: yes

    #expect(flow(tidyTestCask(fx), in: fx, t, brew))
    #expect(flow(formula("tidytesttool"), in: fx, Transcript(), brew, dryRun: true))

    // brew's --zap deletes it (the fake one deletes nothing); taydic doesn't offer it as well.
    #expect(brew.calls == ["query uninstall --dry-run --cask tidytestcask", "query list --formula",
                           "run uninstall --zap --cask tidytestcask", "query list --formula",
                           "query uses --installed tidytesttool", "query uninstall --dry-run tidytesttool"])
    #expect(!t.lines.contains { $0.contains("zap list") })
    #expect(Paths.exists(deep))
}

@Test func aDryRunShowsTheZapListOrSaysItCouldntBeRead() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let deep = try fx.folder("home/Library/Caches/Vendor/updates/Applications/TidyTest")
    try fx.folder("home/Library/Caches/com.example.tidytest")
    let brew = FakeBrew()
    brew.answers["info --cask --json=v2 tidytestcask"] = zapJSON(#"{"trash": "~/Library/Caches/Vendor/updates/Applications/TidyTest"}"#)
    let t = Transcript()
    t.answer = true

    #expect(flow(tidyTestCask(fx), in: fx, t, brew, dryRun: true))

    #expect(brew.runs.isEmpty && t.questions.isEmpty)
    #expect(t.lines.contains { $0.hasSuffix("  TidyTest  (from the cask's zap list)") })
    #expect(Paths.exists(deep))

    // brew's answer can't be read: taydic says so and offers what it finds itself.
    let unread = Transcript()
    #expect(flow(tidyTestCask(fx), in: fx, unread, FakeBrew(), dryRun: true))
    #expect(unread.lines.contains("Couldn't read tidytestcask's zap list from brew, so only what taydic finds itself is offered."))
    #expect(unread.lines.contains { $0.hasSuffix("  com.example.tidytest") })
    #expect(!unread.lines.contains { $0.contains("TidyTest  (from") })
}

// MARK: - Homebrew's download of a cask (the test lab's Vivaldi run, 2026-12-16)

private let vivaldiFile = "dd0cc4d5218d148cd7b7d25e6f60bb455f09eaf02d778daa0f3baf25b04fcc8e--Vivaldi.8.3.4191.57.universal.tar.xz"

/// Homebrew's cache in the fixture: the file in downloads/ and its link in Cask/, as brew lays them out.
@discardableResult
private func download(_ token: String, file: String, in fx: Fixture, bytes: Int = 1000) throws -> (link: String, file: String) {
    let cache = fx.home + "/Library/Caches/Homebrew"
    let path = try fx.file("home/Library/Caches/Homebrew/downloads/" + file, bytes: bytes)
    try fx.folder("home/Library/Caches/Homebrew/Cask")
    let link = cache + "/Cask/\(token)--1.0.tar.xz"
    try FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: "../downloads/" + file)
    return (link, path)
}

@Test func aCasksDownloadIsItsLinkAndTheFileItPointsTo() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let own = try download("vivaldi", file: vivaldiFile, in: fx)
    try download("vivaldi-snapshot", file: "aaaa--Vivaldi.9.0.universal.tar.xz", in: fx)  // another cask's
    try fx.file("home/Library/Caches/Homebrew/Cask/vivaldi--0.9.dmg")                        // not a link: left alone

    #expect(Set(BrewDownload.cask("vivaldi", home: fx.home)) == [own.link, own.file])
    #expect(Set(BrewDownload.cask("Vivaldi", home: fx.home)) == [own.link, own.file])
    #expect(BrewDownload.cask("vivald", home: fx.home).isEmpty)
    #expect(BrewDownload.cask("../Cask/vivaldi", home: fx.home).isEmpty)
    // Moving the link moves only the link (normalize keeps its own name).
    #expect(Paths.normalize(own.link) == own.link)
    // The folders themselves never go, only what's in them.
    for folder in ["Cask", "downloads"] {
        #expect(Denylist.reason(for: fx.home + "/Library/Caches/Homebrew/" + folder, home: fx.home)
            == "standard folder, only what's inside may go")
    }
}

@Test func aDownloadOutsideDownloadsOrSharedWithAnotherCaskIsntOffered() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let cask = fx.home + "/Library/Caches/Homebrew/Cask"
    let shared = try download("tidytest", file: "bbbb--Shared.tar.xz", in: fx)
    let other = cask + "/tidytest-other--1.0.tar.xz"
    try FileManager.default.createSymbolicLink(atPath: other, withDestinationPath: "../downloads/bbbb--Shared.tar.xz")
    let outside = try fx.file("home/Documents/precious.tar.xz")
    let away = cask + "/tidytest--2.0.tar.xz"
    try FileManager.default.createSymbolicLink(atPath: away, withDestinationPath: "../../../../Documents/precious.tar.xz")
    let absolute = cask + "/tidytest--3.0.tar.xz"
    try FileManager.default.createSymbolicLink(atPath: absolute, withDestinationPath: outside)

    // Only the links: the shared file stays, and nothing outside downloads/ is ever offered.
    #expect(Set(BrewDownload.cask("tidytest", home: fx.home)) == [shared.link, away, absolute])
}

@Test func aCasksDownloadIsOfferedAtTheEndWithItsOwnQuestion() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let prefs = try fx.file("home/Library/Preferences/com.example.tidytest.plist")
    let own = try download("tidytestcask", file: "cccc--TidyTest.1.0.tar.xz", in: fx, bytes: 5000)
    let app = App(path: fx.root + "/apps/TidyTest.app", bundleID: "com.example.tidytest", bundleName: nil,
                  displayName: nil, executable: nil, source: .manual)
    let cask = Candidate(package: BrewPackage(name: "tidytestcask", kind: .cask, apps: ["TidyTest.app"]), app: app)
    let t = Transcript()
    t.answers = [true, false, true, true]  // uninstall: yes, --zap: no, leftovers: yes, download: yes

    #expect(flow(cask, in: fx, t, FakeBrew()))

    #expect(t.questions.count == 4)
    #expect(t.questions[2].hasPrefix("Move 1 item, "))
    #expect(t.questions[3].hasPrefix("Move 2 items, "))
    let heading = t.lines.firstIndex { $0.hasPrefix("Homebrew's download of tidytestcask, asked separately") }
    let leftoversQuestion = t.lines.firstIndex { $0 == "? " + t.questions[2] }
    #expect(heading != nil && leftoversQuestion != nil && heading! > leftoversQuestion!)
    #expect(!Paths.exists(prefs) && !Paths.exists(own.link) && !Paths.exists(own.file))
    #expect(Set(fx.trashed()) == ["com.example.tidytest.plist", "tidytestcask--1.0.tar.xz", "cccc--TidyTest.1.0.tar.xz"])
}

@Test func aCasksDownloadIsOfferedWithoutOtherLeftoversAndKeptOnNo() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let own = try download("tidytestcask", file: "cccc--TidyTest.1.0.tar.xz", in: fx)
    let cask = Candidate(package: BrewPackage(name: "tidytestcask", kind: .cask, apps: []))
    let t = Transcript()
    t.answers = [true, false, false]  // uninstall: yes, --zap: no, download: no

    #expect(flow(cask, in: fx, t, FakeBrew()))

    #expect(t.lines.contains("No leftovers found for tidytestcask."))
    #expect(t.questions.last?.hasPrefix("Move 2 items, ") == true)
    #expect(Paths.exists(own.link) && Paths.exists(own.file))
}

@Test func theDownloadIsOnlyOfferedForACaskThatWasUninstalled() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let own = try download("tidytestcask", file: "cccc--TidyTest.1.0.tar.xz", in: fx)
    try download("tidytesttool", file: "dddd--tidytesttool.bottle.tar.gz", in: fx)  // in Cask/: never a formula's
    let cask = Candidate(package: BrewPackage(name: "tidytestcask", kind: .cask, apps: []))

    let no = Transcript()
    no.answers = [false]  // uninstall: no
    #expect(!flow(cask, in: fx, no, FakeBrew()))
    #expect(no.questions.count == 1)

    let failed = FakeBrew()
    failed.status = 1
    let t = Transcript()
    t.answers = [true, false]
    #expect(!flow(cask, in: fx, t, failed))
    #expect(!t.lines.contains { $0.hasPrefix("Homebrew's download") })

    let tool = Transcript()
    tool.answer = true
    #expect(flow(formula("tidytesttool"), in: fx, tool, FakeBrew()))
    #expect(!tool.lines.contains { $0.hasPrefix("Homebrew's download") })

    let dry = Transcript()
    #expect(flow(cask, in: fx, dry, FakeBrew(), dryRun: true))
    #expect(dry.questions.isEmpty)
    #expect(dry.lines.contains { $0.hasPrefix("Homebrew's download of tidytestcask") })
    #expect(Paths.exists(own.link) && Paths.exists(own.file))
}

// MARK: - Homebrew's bottle of a formula (his `brew upgrade` and `uninstall fastfetch`, 2026-12-18)

private let fastfetchBottle = "c3fd4ec6d290ce7874a50b24cd41908a90c2da3864d03cc4f0548970c06001cd--fastfetch--2.73.0.arm64_golden_gate.bottle.tar.gz"
private let fastfetchManifest = "7aa8c78e18b25474afd69a80e19eeb52c232bea23242127231d44d3b2acaeb38--fastfetch-2.73.0.bottle_manifest.json"

/// A link in Homebrew's cache folder itself, pointing into downloads/ the way brew makes it, and its file.
@discardableResult
private func cached(_ entry: String, file: String, in fx: Fixture, bytes: Int = 1000) throws -> (link: String, file: String) {
    let path = try fx.file("home/Library/Caches/Homebrew/downloads/" + file, bytes: bytes)
    let link = fx.home + "/Library/Caches/Homebrew/" + entry
    try FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: "downloads/" + file)
    return (link, path)
}

/// A formula's bottle and its manifest as brew leaves them: two links in the cache folder, two files in downloads/.
@discardableResult
private func bottle(_ name: String, _ version: String, hash: Character, in fx: Fixture, bytes: Int = 1000) throws -> [String] {
    let hash = String(repeating: hash, count: 64)
    let bottle = try cached("\(name)--\(version)", file: "\(hash)--\(name)--\(version).arm64_golden_gate.bottle.tar.gz", in: fx,
                            bytes: bytes)
    let manifest = try cached("\(name)_bottle_manifest--\(version)", file: "\(hash)--\(name)-\(version).bottle_manifest.json", in: fx)
    return [bottle.link, bottle.file, manifest.link, manifest.file]
}

@Test func aFormulasBottleIsItsTwoLinksAndTheFilesTheyPointTo() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let fastfetch = try cached("fastfetch--2.73.0", file: fastfetchBottle, in: fx)
    let manifest = try cached("fastfetch_bottle_manifest--2.73.0", file: fastfetchManifest, in: fx)
    let older = try bottle("fastfetch", "2.72.0", hash: "1", in: fx)                // every version
    let uv = try bottle("uv", "0.14.0", hash: "2", in: fx)
    try bottle("uv-tool", "1.0", hash: "3", in: fx)                                    // another formula, named alike
    let ffmpeg = try bottle("ffmpeg", "9.1_1", hash: "4", in: fx)                      // a revision
    let python = try bottle("python@3.14", "3.14.2", hash: "5", in: fx)                // a name with @
    try fx.file("home/Library/Caches/Homebrew/linkage.json")                          // brew's own, for all formulae
    try download("fastfetch-cask", file: "6666--Fastfetch.dmg", in: fx)               // a cask's, in Cask/

    #expect(Set(BrewDownload.formula("fastfetch", home: fx.home))
        == Set([fastfetch.link, fastfetch.file, manifest.link, manifest.file] + older))
    #expect(Set(BrewDownload.formula("Fastfetch", home: fx.home)).count == 8)
    #expect(Set(BrewDownload.formula("uv", home: fx.home)) == Set(uv))
    #expect(Set(BrewDownload.formula("ffmpeg", home: fx.home)) == Set(ffmpeg))
    #expect(Set(BrewDownload.formula("python@3.14", home: fx.home)) == Set(python))
    for name in ["fastfetc", "python", "linkage.json", "linkage", "fastfetch_bottle_manifest", "", "../Homebrew/fastfetch"] {
        #expect(BrewDownload.formula(name, home: fx.home).isEmpty, "\(name)")
    }
    // A formula's links aren't a cask's, and a cask's aren't a formula's.
    #expect(BrewDownload.cask("fastfetch", home: fx.home).isEmpty)
    #expect(BrewDownload.formula("fastfetch-cask", home: fx.home).isEmpty)
    // Moving a link moves only the link.
    #expect(Paths.normalize(fastfetch.link) == fastfetch.link)
}

@Test func aBottleThatWasRebuiltCountsToo() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let hash = String(repeating: "7", count: 64)
    let rebuilt = try cached("tidytesttool--4.0", file: "\(hash)--tidytesttool--4.0.arm64_golden_gate.bottle.1.tar.gz", in: fx)
    let manifest = try cached("tidytesttool_bottle_manifest--4.0-1", file: "\(hash)--tidytesttool-4.0-1.bottle_manifest.json", in: fx)
    let all = try cached("tidytesttool--5.0", file: "\(hash)--tidytesttool--5.0.all.bottle.12.tar.gz", in: fx)

    #expect(Set(BrewDownload.formula("tidytesttool", home: fx.home))
        == [rebuilt.link, rebuilt.file, manifest.link, manifest.file, all.link, all.file])
}

@Test func aLinkThatIsntABottleStaysWithItsFile() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let cache = fx.home + "/Library/Caches/Homebrew"
    let hash = String(repeating: "8", count: 64)
    let own = try bottle("tidytesttool", "1.0", hash: "9", in: fx)
    // A source download: its link has the archive's extension, its file a single "-".
    try cached("tidytesttool--2.0.tar.gz", file: "\(hash)--tidytesttool-2.0.tar.gz", in: fx)
    // A git checkout is a folder in the cache folder, not a link; and a link to a folder in downloads/.
    try fx.folder("home/Library/Caches/Homebrew/tidytesttool--git")
    try fx.folder("home/Library/Caches/Homebrew/downloads/\(hash)--tidytesttool--3.0.arm64_golden_gate.bottle.tar.gz")
    try FileManager.default.createSymbolicLink(
        atPath: cache + "/tidytesttool--3.0", withDestinationPath: "downloads/\(hash)--tidytesttool--3.0.arm64_golden_gate.bottle.tar.gz")
    // Links pointing out of downloads/, relative and absolute, to a file named like a bottle.
    let outside = try fx.file("home/Documents/\(hash)--tidytesttool--4.0.arm64_golden_gate.bottle.tar.gz")
    try FileManager.default.createSymbolicLink(
        atPath: cache + "/tidytesttool--4.0", withDestinationPath: "../../../Documents/" + (outside as NSString).lastPathComponent)
    try FileManager.default.createSymbolicLink(atPath: cache + "/tidytesttool_bottle_manifest--4.0", withDestinationPath: outside)
    // Into a folder inside downloads/.
    try fx.file("home/Library/Caches/Homebrew/downloads/sub/\(hash)--tidytesttool--5.0.arm64_golden_gate.bottle.tar.gz")
    try FileManager.default.createSymbolicLink(
        atPath: cache + "/tidytesttool--5.0", withDestinationPath: "downloads/sub/\(hash)--tidytesttool--5.0.arm64_golden_gate.bottle.tar.gz")
    // A file of another version, another name, no tag, a bad tag, a bad hash, a manifest with "--", nothing at all.
    try cached("tidytesttool--6.0", file: "\(hash)--tidytesttool--6.1.arm64_golden_gate.bottle.tar.gz", in: fx)
    try cached("tidytesttool--6", file: "\(hash)--tidytesttool--6.0.bottle.tar.gz", in: fx)
    try cached("tidytesttool--7.0", file: "\(hash)--tidytest--7.0.arm64_golden_gate.bottle.tar.gz", in: fx)
    try cached("tidytesttool--8.0", file: "\(hash)--tidytesttool--8.0.ARM64.bottle.tar.gz", in: fx)
    try cached("tidytesttool--9.0", file: "\(hash)--tidytesttool--9.0.arm64_golden_gate.bottle.x.tar.gz", in: fx)
    try cached("tidytesttool--10.0", file: String(repeating: "8", count: 63) + "--tidytesttool--10.0.all.bottle.tar.gz", in: fx)
    try cached("tidytesttool--11.0", file: String(repeating: "G", count: 64) + "--tidytesttool--11.0.all.bottle.tar.gz", in: fx)
    try cached("tidytesttool_bottle_manifest--12.0", file: "\(hash)--tidytesttool--12.0.bottle_manifest.json", in: fx)
    try FileManager.default.createSymbolicLink(
        atPath: cache + "/tidytesttool--13.0", withDestinationPath: "downloads/\(hash)--tidytesttool--13.0.all.bottle.tar.gz")

    #expect(Set(BrewDownload.formula("tidytesttool", home: fx.home)) == Set(own))
}

@Test func aBottleFileAnotherLinkPointsToStays() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let cache = fx.home + "/Library/Caches/Homebrew"
    let own = try bottle("tidytesttool", "1.0", hash: "a", in: fx)
    // Another link in the cache folder to the bottle, spelled another way (absolute): only the links are offered.
    try FileManager.default.createSymbolicLink(atPath: cache + "/elsewhere--1.0", withDestinationPath: own[1])
    // A cask's link in Cask/ to the manifest.
    try fx.folder("home/Library/Caches/Homebrew/Cask")
    try FileManager.default.createSymbolicLink(atPath: cache + "/Cask/tidytestcask--1.0.json", withDestinationPath: "../downloads/"
        + (own[3] as NSString).lastPathComponent)

    #expect(Set(BrewDownload.formula("tidytesttool", home: fx.home)) == [own[0], own[2]])
    // The other way round: a cask's file a link in the cache folder points to stays too.
    let cask = try download("othercask", file: "bbbb--Other.dmg", in: fx)
    try FileManager.default.createSymbolicLink(atPath: cache + "/other--1.0", withDestinationPath: "downloads/bbbb--Other.dmg")
    #expect(BrewDownload.cask("othercask", home: fx.home) == [cask.link])
}

@Test func aFormulasBottleIsOfferedAtTheEndWithItsOwnQuestion() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let config = try fx.file("home/.config/tidytesttool/config")
    let own = try bottle("tidytesttool", "1.0", hash: "b", in: fx, bytes: 5000)
    let other = try bottle("tidytesttool-extra", "1.0", hash: "c", in: fx)
    let t = Transcript()
    t.answers = [true, true, true]  // uninstall: yes, leftovers: yes, download: yes

    #expect(flow(formula("tidytesttool"), in: fx, t, FakeBrew()))

    #expect(t.questions.count == 3)
    #expect(t.questions[1].hasPrefix("Move 1 item, "))
    #expect(t.questions[2].hasPrefix("Move 4 items, "))
    let heading = t.lines.firstIndex(of: "Homebrew's download of tidytesttool, asked separately (brew keeps it in its cache after the uninstall):")
    let leftoversQuestion = t.lines.firstIndex { $0 == "? " + t.questions[1] }
    #expect(heading != nil && leftoversQuestion != nil && heading! > leftoversQuestion!)
    #expect(!Paths.exists(config) && own.allSatisfy { !Paths.exists($0) } && other.allSatisfy(Paths.exists))
    #expect(Set(fx.trashed()) == Set(["tidytesttool"] + own.map { ($0 as NSString).lastPathComponent }))
}

@Test func aFormulasBottleIsKeptOnNoAndNotOfferedAfterANoOrAFailedUninstall() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let own = try bottle("tidytesttool", "1.0", hash: "d", in: fx)

    let no = Transcript()
    no.answers = [true, false]  // uninstall: yes, download: no (no other leftovers)
    #expect(flow(formula("tidytesttool"), in: fx, no, FakeBrew()))
    #expect(no.lines.contains("No leftovers found for tidytesttool."))
    #expect(no.questions.last?.hasPrefix("Move 4 items, ") == true)

    let skipped = Transcript()
    #expect(!flow(formula("tidytesttool"), in: fx, skipped, FakeBrew()))
    #expect(skipped.questions == ["Uninstall tidytesttool (via brew)?"])

    let failed = FakeBrew()
    failed.status = 1
    let t = Transcript()
    t.answer = true
    #expect(!flow(formula("tidytesttool"), in: fx, t, failed))
    #expect(!t.lines.contains { $0.hasPrefix("Homebrew's download") })

    let dry = Transcript()
    #expect(flow(formula("tidytesttool"), in: fx, dry, FakeBrew(), dryRun: true))
    #expect(dry.questions.isEmpty)
    #expect(dry.lines.contains { $0.hasPrefix("Homebrew's download of tidytesttool") })
    #expect(own.allSatisfy(Paths.exists))
}

@Test func leftoversOffersTheCasksAndTheFormulasDownloadInOnePlan() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let cask = try download("tidytest", file: "eeee--TidyTest.dmg", in: fx)
    let formula = try bottle("tidytest", "1.0", hash: "e", in: fx)
    let t = Transcript()
    t.answer = true

    BrewFlow.offerDownload(of: "tidytest", kinds: [.cask, .formula], home: fx.home, say: t.say) { plan in
        _ = Remover.run(plan, dryRun: false, say: t.say, ask: t.ask, choose: t.choose, log: fx.log, sudo: t.sudo,
                        launchctl: t.launchctl, tccutil: t.tccutil, trashItem: fx.trash)
    }

    #expect(t.questions.count == 1 && t.questions[0].hasPrefix("Move 6 items, "))
    #expect(([cask.link, cask.file] + formula).allSatisfy { !Paths.exists($0) })
}

@Test func aCasksDotfilesAreAskedSeparately() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let prefs = try fx.file("home/Library/Preferences/com.example.tidytest.plist")
    let reporting = try fx.file("home/.local/share/.tidytest_reporting_data")  // like Vivaldi's
    let app = App(path: fx.root + "/apps/TidyTest.app", bundleID: "com.example.tidytest", bundleName: nil,
                  displayName: nil, executable: nil, source: .manual)
    let cask = Candidate(package: BrewPackage(name: "tidytestcask", kind: .cask, apps: ["TidyTest.app"]), app: app)
    let t = Transcript()
    t.answers = [true, false, true]  // uninstall: yes, --zap: no, sure leftovers: yes
    t.choices = [.none]              // dotfiles: none

    #expect(flow(cask, in: fx, t, FakeBrew()))

    #expect(t.lines.contains { $0.hasPrefix("Dotfiles, asked separately") })
    #expect(t.questions.last?.hasPrefix("Move the 1 dotfile (") == true)
    #expect(!Paths.exists(prefs))
    #expect(Paths.exists(reporting))
}

/// A cask whose app, TidyTest.app (com.example.tidytest), carries a helper: ExampleUpdater.app (com.example.ExampleUpdater).
private func caskWithHelper(_ fx: Fixture) throws -> Candidate {
    let path = try makeApp(fx, "apps/TidyTest.app", bundleID: "com.example.tidytest")
    try makeApp(fx, "apps/TidyTest.app/Contents/Helpers/ExampleUpdater.app", bundleID: "com.example.ExampleUpdater")
    return Candidate(package: BrewPackage(name: "tidytestcask", kind: .cask, apps: ["TidyTest.app"]), app: try #require(AppFinder.load(path)))
}

@Test func aCasksHelpersAreReadBeforeBrewRemovesTheApp() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let cask = try caskWithHelper(fx)
    let app = try #require(cask.app).path
    let agent = try fx.file("home/Library/LaunchAgents/com.example.ExampleUpdater.plist")
    let support = try fx.folder("home/Library/Application Support/Example/ExampleUpdater")
    let zapped = try fx.folder("home/Library/Example/ExampleUpdater")  // in the zap list too: keeps that label
    try fx.folder("home/Library/Caches/com.example.tidytest")
    let brew = FakeBrew()
    brew.answers["info --cask --json=v2 tidytestcask"] = zapJSON(#"{"trash": ["~/Library/Example/ExampleUpdater"]}"#)
    brew.onRun = { try? FileManager.default.removeItem(atPath: app) }  // brew takes the app (and its helpers) away
    let t = Transcript()
    t.answers = [true, false, true]  // uninstall: yes, --zap: no, the sure items: yes; the uncertain ones and helpers: none

    #expect(flow(cask, in: fx, t, brew))

    #expect(!Paths.exists(app))
    #expect(t.lines.contains { $0.hasPrefix("Files of the app's helpers, asked separately (") && $0.contains("): 2 items, ") })
    #expect(t.lines.contains { $0.hasSuffix("  com.example.ExampleUpdater.plist  (stops its launchd job first)  (ExampleUpdater)") })
    #expect(t.lines.contains { $0.hasSuffix("  ExampleUpdater  (ExampleUpdater)") })
    #expect(t.lines.contains { $0.hasSuffix("  ExampleUpdater  (from the cask's zap list)") })
    #expect(t.questions.count == 5)
    #expect(t.questions[4].hasPrefix("Move the 2 files of the app's helpers ("))
    #expect(fx.trashed() == ["com.example.tidytest"])
    #expect(t.launchctlCalls.isEmpty)
    #expect(Paths.exists(agent) && Paths.exists(support) && Paths.exists(zapped))
}

@Test func aDryRunShowsTheHelpersBlockAndAnotherAppOfTheMakerKeepsIt() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let cask = try caskWithHelper(fx)
    try fx.folder("home/Library/Application Support/Example/ExampleUpdater")
    let brew = FakeBrew()
    let t = Transcript()

    #expect(flow(cask, in: fx, t, brew, dryRun: true))

    #expect(brew.runs.isEmpty && t.questions.isEmpty)
    #expect(t.lines.contains { $0.hasPrefix("Files of the app's helpers, asked separately (") })
    #expect(t.lines.contains { $0.hasSuffix("  ExampleUpdater  (ExampleUpdater)") })

    let drive = App(path: "/Applications/Example Drive.app", bundleID: "com.example.drive", bundleName: nil, displayName: nil,
                    executable: nil, source: .manual)
    let kept = Transcript()
    #expect(flow(cask, in: fx, kept, FakeBrew(), dryRun: true, others: [drive]))
    #expect(kept.lines.contains("Kept the files of ExampleUpdater (inside TidyTest): Example Drive, by the same maker, may use them too."))
    #expect(!kept.lines.contains { $0.hasPrefix("Files of the app's helpers") })
}

@Test func aCasksAppFolderInItsMakersFolderIsASureLeftover() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let own = try fx.folder("home/Library/Application Support/Example/TidyTest")  // Example for com.example.tidytest
    let theirs = try fx.folder("home/Library/Application Support/Example/RLZ")
    let t = Transcript()
    t.answers = [true, false, true]  // uninstall: yes, --zap: no, leftovers: yes

    #expect(flow(tidyTestCask(fx), in: fx, t, FakeBrew()))

    // On the one y/N for the sure items, not asked separately; the maker's folder and the rest in it stay.
    #expect(t.lines.contains { $0.hasSuffix("  TidyTest") })
    #expect(t.questions.last?.hasPrefix("Move 1 item, ") == true)
    #expect(!Paths.exists(own))
    #expect(Paths.exists(theirs))
    #expect(fx.trashed() == ["TidyTest"])
}

// MARK: - What brew autoremoves with a package

/// What `brew uninstall --dry-run ffmpeg` printed (Homebrew 7.0.21, 2026-12-18), its list of files shortened.
private let ffmpegDryRun = """
    Would uninstall ffmpeg 9.1_1
    /opt/homebrew/bin/aviocat
    /opt/homebrew/lib/libavcodec.63.dylib
    /opt/homebrew/share/man/man3/libswscale.3
    ==> Would autoremove 11 unneeded formulae:
    dav1d
    lame
    libvmaf
    libvpx
    mpg123
    opus
    sdl2-compat
    sdl3
    svt-av1
    x264
    x265

    """

@Test func whatBrewWouldAutoremoveIsReadFromItsDryRun() {
    #expect(Brew.autoremoveNames(ffmpegDryRun)
        == ["dav1d", "lame", "libvmaf", "libvpx", "mpg123", "opus", "sdl2-compat", "sdl3", "svt-av1", "x264", "x265"])
    #expect(Brew.autoremoveNames("Would uninstall fastfetch 2.73.0\n/opt/homebrew/bin/fastfetch\n").isEmpty)
    #expect(Brew.autoremoveNames("").isEmpty)
    // One formula, with brew's colours.
    #expect(Brew.autoremoveNames("\u{1B}[34m==>\u{1B}[0m \u{1B}[1mWould autoremove 1 unneeded formula:\u{1B}[0m\nyyjson\n") == ["yyjson"])
    // A tap's formula and a name with @; the list ends at the first line that isn't a name.
    #expect(Brew.autoremoveNames("==> Would autoremove 2 unneeded formulae:\nuser/tap/tool\npython@3.14\nWarning: more\nzstd\n")
        == ["user/tap/tool", "python@3.14"])
    #expect(Brew.dryRunArguments(BrewPackage(name: "ffmpeg", kind: .formula, apps: [])) == ["uninstall", "--dry-run", "ffmpeg"])
    #expect(Brew.dryRunArguments(BrewPackage(name: "vivaldi", kind: .cask, apps: [])) == ["uninstall", "--dry-run", "--cask", "vivaldi"])
}

@Test func whatBrewAutoremovedIsWhatsGoneFromItsListAndFromTheCellar() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let cellar = fx.root + "/Cellar"
    try fx.folder("Cellar/zstd")  // still installed
    let ffmpeg = BrewPackage(name: "ffmpeg", kind: .formula, apps: [])
    let before = ["dav1d", "ffmpeg", "lame", "zstd"]

    #expect(Brew.removed(before: before, after: ["zstd"], besides: ffmpeg, cellar: cellar) == ["dav1d", "lame"])
    // A list brew couldn't give afterwards: what's still in the Cellar doesn't count as removed.
    #expect(Brew.removed(before: before, after: [], besides: ffmpeg, cellar: cellar) == ["dav1d", "lame"])
    // A cask isn't the formula of the same name.
    #expect(Brew.removed(before: ["lame"], after: [], besides: BrewPackage(name: "lame", kind: .cask, apps: []), cellar: cellar)
        == ["lame"])
    #expect(Brew.removed(before: [], after: [], besides: ffmpeg, cellar: cellar).isEmpty)
    #expect(Brew.removed(before: ["../etc", "a b", ""], after: [], besides: ffmpeg, cellar: cellar).isEmpty)
}

@Test func aDryRunNamesWhatBrewWouldAutoremoveAndShowsTheirDotfilesAndBottles() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let config = try fx.file("home/.config/tidydep/config")
    let bottles = try bottle("tidydep", "1.0", hash: "f", in: fx)
    let brew = FakeBrew()
    brew.answers["uninstall --dry-run tidytesttool"] = "Would uninstall tidytesttool 1.0\n/opt/homebrew/bin/tidytesttool\n"
        + "==> Would autoremove 2 unneeded formulae:\ntidydep\ntidylib\n"
    let t = Transcript()
    t.answer = true

    #expect(flow(formula("tidytesttool"), in: fx, t, brew, dryRun: true))

    #expect(brew.runs.isEmpty && t.questions.isEmpty)
    let announced = t.lines.firstIndex(of: "brew would also remove what was installed as a dependency and nothing needs any more "
        + "(2 formulae): tidydep, tidylib.")
    let wouldRun = t.lines.firstIndex(of: "--dry-run: would run: brew uninstall tidytesttool")
    #expect(announced != nil && wouldRun != nil && announced! < wouldRun!)
    #expect(t.lines.contains("Dotfiles of the dependencies brew would remove with tidytesttool:"))
    #expect(t.lines.contains {
        $0.hasPrefix("Dotfiles, asked separately (named exactly after a formula brew removes as unneeded; another program may use them too)")
    })
    #expect(t.lines.contains("Homebrew's downloads of the dependencies brew would remove with tidytesttool, asked separately "
        + "(brew keeps them in its cache after the uninstall):"))
    #expect(Paths.exists(config) && bottles.allSatisfy(Paths.exists))
}

@Test func afterTheUninstallTheDotfilesAndBottlesOfWhatBrewAutoremovedAreOffered() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    try fx.file("bin/tidyshell")  // macOS's own tool of that name, like /bin/zsh
    let shellrc = try fx.file("home/.tidyshellrc")
    try fx.file("home/.config/tidydep/config")
    try fx.folder("home/.cache/tidydep")
    let alike = try fx.file("home/.config/tidydep-gui/config")  // only named alike: never offered
    let library = try fx.folder("home/Library/Caches/tidydep")  // no ~/Library search for them
    let removed = try bottle("tidydep", "1.0", hash: "1", in: fx) + bottle("tidylib", "2.0", hash: "2", in: fx)
    // Still installed: brew's list afterwards has it, and so does the Cellar.
    try fx.folder("Cellar/tidykept")
    let keptBottle = try bottle("tidykept", "3.0", hash: "3", in: fx)
    let keptConfig = try fx.file("home/.config/tidykept/config")
    let brew = FakeBrew()
    brew.answers["uninstall --dry-run tidytesttool"] = "==> Would autoremove 3 unneeded formulae:\ntidydep\ntidylib\ntidyshell\n"
    brew.answers["list --formula"] = "tidydep\ntidykept\ntidylib\ntidyshell\ntidytesttool\n"
    brew.onRun = { brew.answers["list --formula"] = "tidykept\n" }
    let t = Transcript()
    t.answers = [true, true]  // uninstall: yes, their bottles: yes
    t.choices = [.all]        // their dotfiles: all

    #expect(flow(formula("tidytesttool"), in: fx, t, brew))

    let announced = t.lines.firstIndex(of: "brew will also remove what was installed as a dependency and nothing needs any more "
        + "(3 formulae): tidydep, tidylib, tidyshell.")
    let question = t.lines.firstIndex(of: "? Uninstall tidytesttool (via brew)?")
    #expect(announced != nil && question != nil && announced! < question!)
    #expect(t.lines.contains("Kept \(shellrc): macOS's own tidyshell (\(fx.root)/bin/tidyshell) uses it too."))
    #expect(t.lines.contains("Dotfiles of the dependencies brew removed with tidytesttool:"))
    #expect(t.questions.count == 3)
    #expect(t.questions[1].hasPrefix("Move the 2 dotfiles ("))
    #expect(t.questions[2].hasPrefix("Move 8 items, "))
    #expect(!Paths.exists(fx.home + "/.config/tidydep") && !Paths.exists(fx.home + "/.cache/tidydep"))
    #expect(removed.allSatisfy { !Paths.exists($0) })
    #expect([shellrc, alike, library, keptConfig].allSatisfy(Paths.exists) && keptBottle.allSatisfy(Paths.exists))
}

@Test func whatBrewAutoremovesIsLeftAloneAfterANoOrAFailedUninstall() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let config = try fx.file("home/.config/tidydep/config")
    let bottles = try bottle("tidydep", "1.0", hash: "4", in: fx)
    let brew = FakeBrew()
    brew.answers["uninstall --dry-run tidytesttool"] = "==> Would autoremove 1 unneeded formula:\ntidydep\n"
    brew.answers["list --formula"] = "tidydep\ntidytesttool\n"

    let no = Transcript()
    #expect(!flow(formula("tidytesttool"), in: fx, no, brew))
    #expect(no.lines.contains("brew will also remove what was installed as a dependency and nothing needs any more (1 formula): tidydep."))
    #expect(no.questions == ["Uninstall tidytesttool (via brew)?"])

    brew.status = 1
    brew.onRun = { brew.answers["list --formula"] = "" }
    let failed = Transcript()
    failed.answer = true
    #expect(!flow(formula("tidytesttool"), in: fx, failed, brew))
    #expect(!failed.lines.contains { $0.hasPrefix("Dotfiles of the dependencies") || $0.hasPrefix("Homebrew's downloads") })
    #expect(Paths.exists(config) && bottles.allSatisfy(Paths.exists))
}
