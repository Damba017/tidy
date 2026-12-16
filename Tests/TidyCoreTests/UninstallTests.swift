import Foundation
import Testing
@testable import TidyCore

/// Writes a minimal .app bundle with an Info.plist into the fixture.
@discardableResult
func makeApp(_ fx: Fixture, _ relative: String, bundleID: String, name: String? = nil,
             executable: String? = nil, appStore: Bool = false) throws -> String {
    let path = try fx.folder(relative)
    try fx.folder(relative + "/Contents/MacOS")
    var info: [String: Any] = ["CFBundleIdentifier": bundleID]
    if let name { info["CFBundleName"] = name }
    if let executable { info["CFBundleExecutable"] = executable }
    let data = try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
    try data.write(to: URL(fileURLWithPath: path + "/Contents/Info.plist"))
    if appStore { try fx.file(relative + "/Contents/_MASReceipt/receipt") }
    return path
}

@Test func findsAppsAndTheirSource() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    try makeApp(fx, "apps/Discord.app", bundleID: "com.hnc.Discord", executable: "Discord")
    try makeApp(fx, "apps/Pages.app", bundleID: "com.apple.iWork.Pages", appStore: true)
    try makeApp(fx, "apps/Microsoft Office/Word.app", bundleID: "com.microsoft.Word")
    try FileManager.default.createSymbolicLink(atPath: fx.root + "/apps/Linked.app", withDestinationPath: fx.root + "/apps/Pages.app")
    try fx.file("apps/readme.txt")

    let apps = AppFinder.installedApps(in: [fx.root + "/apps"])

    #expect(apps.map(\.name) == ["Discord", "Pages", "Word"])
    #expect(apps.map(\.source) == [.manual, .appStore, .manual])
    #expect(apps[0].bundleID == "com.hnc.Discord")
}

@Test func wrappedIPhoneAppsAreReadToo() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    // Like /Applications/Marktplaats.app: WrappedBundle -> Wrapper/Marktplaats.app, plus iTunesMetadata.plist.
    try makeApp(fx, "apps/Marktplaats.app/Wrapper/Marktplaats.app", bundleID: "com.marktplaats.iphone")
    let inner = fx.root + "/apps/Marktplaats.app/Wrapper/Marktplaats.app"
    try FileManager.default.moveItem(atPath: inner + "/Contents/Info.plist", toPath: inner + "/Info.plist")
    try FileManager.default.createSymbolicLink(atPath: fx.root + "/apps/Marktplaats.app/WrappedBundle",
                                               withDestinationPath: "Wrapper/Marktplaats.app")
    try fx.file("apps/Marktplaats.app/Wrapper/iTunesMetadata.plist")

    let app = try #require(AppFinder.load(fx.root + "/apps/Marktplaats.app"))

    #expect(app.bundleID == "com.marktplaats.iphone")
    #expect(app.source == .appStore)
}

@Test func onlyAppBundlesAreTakenForApps() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let discord = try makeApp(fx, "apps/Discord.app", bundleID: "com.hnc.Discord")
    try makeApp(fx, "apps/Marktplaats.app/Wrapper/Marktplaats.app", bundleID: "com.marktplaats.iphone")
    let inner = fx.root + "/apps/Marktplaats.app/Wrapper/Marktplaats.app"
    try FileManager.default.moveItem(atPath: inner + "/Contents/Info.plist", toPath: inner + "/Info.plist")
    try FileManager.default.createSymbolicLink(atPath: fx.root + "/apps/Marktplaats.app/WrappedBundle",
                                               withDestinationPath: "Wrapper/Marktplaats.app")
    let projects = try fx.folder("apps/Projects")
    let empty = try fx.folder("apps/Empty.app")  // no Info.plist
    try FileManager.default.createSymbolicLink(atPath: fx.root + "/apps/Linked.app", withDestinationPath: discord)

    #expect(AppFinder.isAppBundle(discord))
    #expect(AppFinder.isAppBundle(fx.root + "/apps/Marktplaats.app"))
    #expect(!AppFinder.isAppBundle(projects))
    #expect(!AppFinder.isAppBundle(empty))
    #expect(!AppFinder.isAppBundle(fx.root + "/apps/Linked.app"))

    // A path to an app a cask owns goes via brew, however it's spelled; any other folder is no app at all.
    let cask = Candidate(package: BrewPackage(name: "discord", kind: .cask, apps: ["Discord.app"]),
                         app: AppFinder.load(discord))
    #expect(Candidates.app(at: fx.root + "/apps/discord.app", in: [cask]) == cask)
    #expect(Candidates.app(at: projects, in: [cask]) == nil)
    #expect(Candidates.app(at: empty, in: [cask]) == nil)
}

@Test func matchingPrefersExactNamesOverSubstrings() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    try makeApp(fx, "apps/Discord.app", bundleID: "com.hnc.Discord")
    try makeApp(fx, "apps/Discord PTB.app", bundleID: "com.hnc.DiscordPTB")
    try makeApp(fx, "apps/Firefox.app", bundleID: "org.mozilla.firefox", name: "Firefox")
    let candidates = Candidates.combine(
        apps: AppFinder.installedApps(in: [fx.root + "/apps"]),
        packages: [BrewPackage(name: "fastfetch", kind: .formula, apps: [])])

    #expect(Candidates.matches("discord", in: candidates).map(\.name) == ["Discord"])
    #expect(Candidates.matches("DISC", in: candidates).map(\.name) == ["Discord", "Discord PTB"])
    #expect(Candidates.matches("org.mozilla.firefox", in: candidates).map(\.name) == ["Firefox"])
    #expect(Candidates.matches("FASTFETCH", in: candidates).map(\.source) == [.brewFormula])
    #expect(Candidates.matches("nope", in: candidates).isEmpty)
}

@Test(arguments: [
    ("com.hnc.Discord", Leftover.Match.bundleID),
    ("com.hnc.Discord.plist", .bundleID),
    ("com.hnc.Discord.ShipIt", .bundleID),
    ("com.hnc.Discord.savedState", .bundleID),
    ("com.hnc.Discord.0A1B2C3D-AAAA-BBBB-CCCC-123456789ABC.plist", .bundleID),
    ("53Q6R32WPB.com.hnc.Discord", .bundleID),
    ("group.com.hnc.Discord", .bundleID),
    ("discord", .name),
    ("Discord", .name),
    ("BetterDiscord", .fuzzy),
    // The bundle ID with more letters or digits after it: its own label, ticked (another app keeps its own, see below).
    ("com.hnc.DiscordPTB", .bundleIDPrefix),
    ("com.hnc.DiscordChannel.plist", .bundleIDPrefix),
    ("com.hnc.Discord2", .bundleIDPrefix),
    ("com.hnc.Discord-Helper", .fuzzy),  // only a letter or a digit continues the bundle ID
    // WebKit's temp folders for the app: only the part after the + counts.
    ("com.apple.WebKit.GPU+com.hnc.Discord", .bundleID),
    ("com.apple.WebKit.WebContent+com.hnc.Discord", .bundleID),
])
func leftoverNamesMatch(entry: String, expected: Leftover.Match) {
    #expect(Leftovers.match(entry, bundleID: "com.hnc.Discord", names: ["discord"]) == expected)
}

@Test(arguments: [
    "com.spotify.client", "Google", "com.apple.discord.helper", "dis", "com.hnc.Discor",
    // Apple's, even where the name doesn't start with com.apple.
    "group.com.apple.discord", "2BUA8C4S2C.com.apple.discord.plist",
    // WebKit's folders for other apps, or for one that only starts like it.
    "com.apple.WebKit.GPU+com.apple.Safari", "com.apple.WebKit.GPU+com.hnc.DiscordPTB", "com.apple.WebKit.GPU+discord",
])
func unrelatedEntriesDontMatch(entry: String) {
    #expect(Leftovers.match(entry, bundleID: "com.hnc.Discord", names: ["discord"]) == nil)
}

@Test func applesOwnFilesOnlyMatchThroughTheBundleID() {
    // An app called Notes never gets the Notes database; Apple's Pages still finds its own group container.
    #expect(Leftovers.match("group.com.apple.notes", bundleID: "com.example.notes", names: ["notes"]) == nil)
    #expect(Leftovers.match("group.com.apple.Pages", bundleID: "com.apple.Pages", names: ["pages"]) == .bundleID)
    // Not even as a prefix: macOS's own remote management agent isn't Apple Remote Desktop's.
    #expect(Leftovers.match("com.apple.RemoteDesktopAgent.plist", bundleID: "com.apple.RemoteDesktop", names: []) == nil)
    #expect(Leftovers.match("com.apple.WebKit.GPU+com.apple.Pages", bundleID: "com.apple.Pages", names: []) == .bundleID)
}

@Test func aShortBundleIDIsNoPrefix() {
    // com.foo + "bar" is another maker altogether.
    #expect(Leftovers.match("com.foobar.app", bundleID: "com.foo", names: []) == nil)
    #expect(Leftovers.match("com.foo.bar", bundleID: "com.foo", names: []) == .bundleID)
}

/// Another app on this Mac, as Leftovers.otherApps returns it.
private func other(_ bundleID: String?, at path: String, name: String? = nil, executable: String? = nil) -> App {
    App(path: path, bundleID: bundleID, bundleName: name, displayName: nil, executable: executable, source: .manual)
}

@Test func genericAndShortNamesAreNotUsed() {
    let app = App(path: "/Applications/Go.app", bundleID: "com.example.go", bundleName: "Electron",
                  displayName: nil, executable: "Helper", source: .manual)
    #expect(Leftovers.usableNames(app.names).isEmpty)
}

@Test func findsLeftoversInLibraryFolders() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let path = try makeApp(fx, "apps/Discord.app", bundleID: "com.hnc.Discord", executable: "Discord")
    let app = try #require(AppFinder.load(path))
    try fx.file("lib/Application Support/discord/settings.json")
    try fx.file("lib/Application Support/BetterDiscord/plugin.js")
    try fx.file("lib/Application Support/Spotify/prefs")
    try fx.folder("lib/Caches/com.hnc.Discord")
    try fx.folder("lib/Caches/com.hnc.Discord.ShipIt")
    try fx.file("lib/Preferences/com.hnc.Discord.plist")
    try fx.folder("lib/Group Containers/53Q6R32WPB.com.hnc.Discord")
    try fx.file("lib/Preferences/com.apple.finder.plist")
    let locations = ["Application Support", "Caches", "Preferences", "Group Containers"].map { fx.root + "/lib/" + $0 }

    let found = Leftovers.find(bundleID: app.bundleID, names: app.names, in: locations, others: [])

    // Strongest match first, then by full path (Caches, Group Containers, Preferences).
    #expect(found.map { ($0.path as NSString).lastPathComponent } == [
        "com.hnc.Discord", "com.hnc.Discord.ShipIt", "53Q6R32WPB.com.hnc.Discord", "com.hnc.Discord.plist",
        "discord", "BetterDiscord",
    ])
    #expect(found.map(\.match) == [.bundleID, .bundleID, .bundleID, .bundleID, .name, .fuzzy])
    #expect(found.filter(\.checkedByDefault).count == 5)
}

@Test func filesOfAnotherAppWithALongerBundleIDStayOut() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    try fx.folder("lib/Caches/com.google.Chrome")
    try fx.folder("lib/Caches/com.google.Chrome.helper")        // Chrome's own helper
    try fx.folder("lib/Caches/com.google.Chrome.canary")        // Chrome Canary, another app
    try fx.file("lib/Preferences/com.google.Chrome.canary.plist")
    try fx.file("lib/Preferences/com.google.Chrome.plist")
    let locations = ["Caches", "Preferences"].map { fx.root + "/lib/" + $0 }

    let chrome = Leftovers.find(bundleID: "com.google.Chrome", names: ["Google Chrome"], in: locations, others: [
        other("com.google.Chrome.canary", at: "/Applications/Google Chrome Canary.app"),
        other("com.hnc.Discord", at: "/Applications/Discord.app"),
    ])
    let canary = Leftovers.find(bundleID: "com.google.Chrome.canary", names: ["Google Chrome Canary"], in: locations,
                                others: [other("com.google.Chrome", at: "/Applications/Google Chrome.app")])

    #expect(chrome.map { ($0.path as NSString).lastPathComponent }
            == ["com.google.Chrome", "com.google.Chrome.helper", "com.google.Chrome.plist"])
    #expect(canary.map { ($0.path as NSString).lastPathComponent }
            == ["com.google.Chrome.canary", "com.google.Chrome.canary.plist"])
}

@Test func whatOnlyLooksLikeTheAppsButCarriesAnotherAppsBundleIDIsThatApps() throws {
    // Found 2026-12-16: Claude Code URL Handler got Claude.app's own files as fuzzy matches ("claude" is in them),
    // because Claude's bundle ID is shorter than the handler's.
    let fx = try Fixture()
    defer { fx.remove() }
    try fx.folder("lib/Caches/com.anthropic.claudefordesktop")
    try fx.folder("lib/Caches/com.anthropic.claudefordesktop.ShipIt")
    try fx.file("lib/Preferences/com.anthropic.claudefordesktop.plist")
    try fx.folder("lib/Caches/com.anthropic.claude-code-url-handler")  // the handler's own
    let nodejs = try fx.folder("lib/Caches/claude-cli-nodejs")          // no bundle ID in it: still fuzzy
    let locations = ["Caches", "Preferences"].map { fx.root + "/lib/" + $0 }
    let claude = other("com.anthropic.claudefordesktop", at: "/Applications/Claude.app", name: "Claude")
    let handler = other("com.anthropic.claude-code-url-handler", at: "/Applications/Claude Code URL Handler.app",
                        name: "Claude Code URL Handler", executable: "claude")

    let forHandler = Leftovers.find(bundleID: handler.bundleID, names: handler.names, in: locations, others: [claude])
    let forClaude = Leftovers.find(bundleID: claude.bundleID, names: claude.names, in: locations, others: [handler])

    #expect(forHandler.map { ($0.path as NSString).lastPathComponent } == ["com.anthropic.claude-code-url-handler", "claude-cli-nodejs"])
    #expect(forHandler.last == Leftover(path: nodejs, match: .fuzzy))
    // Claude's own files stay Claude's (the handler's longer ID doesn't take them), and the handler keeps its own.
    #expect(forClaude.map { ($0.path as NSString).lastPathComponent } == [
        "com.anthropic.claudefordesktop", "com.anthropic.claudefordesktop.ShipIt", "com.anthropic.claudefordesktop.plist",
        "claude-cli-nodejs",
    ])
    #expect(forClaude.map(\.match) == [.bundleID, .bundleID, .bundleID, .fuzzy])
}

@Test func anInstalledAppWhoseBundleIDStartsLikeItKeepsItsFiles() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    try fx.file("lib/Preferences/com.example.App.plist")
    try fx.file("lib/Preferences/com.example.AppChannel.plist")    // the app's own, by prefix
    try fx.file("lib/Preferences/com.example.AppBeta.plist")       // AppBeta's, still installed
    try fx.folder("lib/Caches/com.example.AppBetaHelper")          // AppBeta's too, by prefix
    let locations = ["Caches", "Preferences"].map { fx.root + "/lib/" + $0 }

    let app = Leftovers.find(bundleID: "com.example.App", names: [], in: locations,
                             others: [other("com.example.AppBeta", at: "/Applications/AppBeta.app")])
    let beta = Leftovers.find(bundleID: "com.example.AppBeta", names: [], in: locations,
                              others: [other("com.example.App", at: "/Applications/App.app")])
    let alone = Leftovers.find(bundleID: "com.example.App", names: [], in: locations, others: [])

    #expect(app.map { ($0.path as NSString).lastPathComponent } == ["com.example.App.plist", "com.example.AppChannel.plist"])
    #expect(app.map(\.match) == [.bundleID, .bundleIDPrefix])
    #expect(app.allSatisfy { $0.checkedByDefault })
    #expect(beta.map { ($0.path as NSString).lastPathComponent } == ["com.example.AppBeta.plist", "com.example.AppBetaHelper"])
    // With AppBeta gone too, its leftovers show up, labelled as a prefix match.
    #expect(alone.filter { $0.match == .bundleIDPrefix }.count == 3)
}

@Test func directlyInLibraryOnlyTheBundleIDOrTheExactNameCounts() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let lib = "home/Library/"
    let own = try fx.folder(lib + "Roblox")                              // exact name
    let byID = try fx.file(lib + "com.roblox.RobloxPlayer.plist")        // bundle ID
    try fx.folder(lib + "RobloxFanClub")                                 // only fuzzy: not here
    try fx.folder(lib + "com.roblox.studio.shared")                      // fuzzy, even shaped like a bundle ID: not here
    try fx.folder(lib + "Developer")                                     // macOS's own (Xcode's simulators, builds)
    try fx.folder(lib + "Fonts")
    try fx.folder(lib + "Keychains")
    try fx.folder(lib + "com.apple.Roblox")                              // Apple's: never by name
    try fx.folder(lib + "Caches/RobloxFanClub")                          // fuzzy is fine in the usual places

    let found = Leftovers.find(bundleID: "com.roblox.RobloxPlayer", names: ["Roblox", "RobloxPlayer"], home: fx.home,
                               temp: [], others: [])
    // An app called Developer, Fonts or Keychains still never gets macOS's own folders.
    let named = Leftovers.find(bundleID: "com.example.dev", names: ["Developer", "Fonts", "Keychains"], home: fx.home,
                               temp: [], others: [])

    #expect(Set(found.map(\.path)) == [own, byID, fx.home + "/Library/Caches/RobloxFanClub"])
    #expect(found.first { $0.path == own }?.match == .name)
    #expect(named.isEmpty)
    #expect(Leftovers.macOSFolderNames.isSuperset(of: ["developer", "fonts", "keychains", "weather", "frameworks"]))
}

@Test func inTheTempAndCacheFoldersFuzzyOnlyCountsForNamesShapedLikeABundleID() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let temp = [fx.root + "/T", fx.root + "/C"]
    let byName = try fx.folder("T/Roblox")
    let byID = try fx.folder("T/com.roblox.RobloxPlayer")
    let webKit = try fx.folder("T/com.apple.WebKit.GPU+com.roblox.RobloxPlayer")
    let cache = try fx.folder("C/com.roblox.RobloxPlayer.MenuBar")
    let installer = try fx.folder("C/com.roblox.RobloxPlayerInstaller")   // by prefix
    let lock = try fx.file("T/com.roblox.player.installer.lock")         // fuzzy, but shaped like a bundle ID
    try fx.folder("T/RobloxTemp")                                         // fuzzy and a plain name: not here
    try fx.folder("T/com.apple.WebKit.GPU+com.apple.Safari")
    try fx.folder("T/com.apple.roblox.agent")                             // Apple's: never by name
    try fx.folder("T/TemporaryItems")

    let found = Leftovers.find(bundleID: "com.roblox.RobloxPlayer", names: ["Roblox", "RobloxPlayer"], home: fx.home,
                               temp: temp, others: [])

    #expect(Set(found.map(\.path)) == [byName, byID, webKit, cache, installer, lock])
    #expect(found.first { $0.path == installer }?.match == .bundleIDPrefix)
    #expect(found.first { $0.path == lock }?.match == .fuzzy)
    #expect(found.first { $0.path == lock }?.checkedByDefault == false)
    let downloads: String = fx.home + "/Library/Caches/com.apple.nsurlsessiond/Downloads"
    let recent: String = fx.home + "/Library/Application Support/com.apple.sharedfilelist/"
        + "com.apple.LSSharedFileList.ApplicationRecentDocuments"
    let last: [String] = [fx.home + "/Library"] + temp + [downloads, recent]
    #expect(Array(Leftovers.locations(home: fx.home, temp: temp).suffix(5)) == last)
}

@Test func backgroundDownloadFoldersOfTheAppAreFoundByItsBundleID() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let downloads = "home/Library/Caches/com.apple.nsurlsessiond/Downloads/"
    let own = try fx.folder(downloads + "net.imput.helium")                 // nsurlsessiond's folder for the app
    try fx.file(downloads + "com.apple.parsecd/URLSessionDownload_x.tmp")   // macOS's own
    try fx.folder(downloads + "net.imput.helium.beta")                      // another app, still installed
    try fx.folder(downloads + "HeliumStuff")                                // fuzzy and a plain name: not here
    let beta = App(path: fx.root + "/apps/Helium Beta.app", bundleID: "net.imput.helium.beta", bundleName: nil,
                   displayName: nil, executable: nil, source: .manual)

    let found = Leftovers.find(bundleID: "net.imput.helium", names: ["Helium"], home: fx.home, temp: [], others: [beta])

    #expect(found == [Leftover(path: own, match: .bundleID)])
    // nsurlsessiond's folder itself never goes, only what's in it.
    #expect(Denylist.reason(for: Paths.parent(own), home: fx.home) == "standard folder, only what's inside may go")
    #expect(Denylist.reason(for: own, home: fx.home) == nil)
}

@Test func whatASecondCopyOrAnAppByTheSameNameUsesStays() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    try fx.folder("lib/Application Support/Firefox")                // regular Firefox's profiles too
    try fx.folder("lib/Caches/org.mozilla.nightly")                 // Nightly's own
    try fx.file("lib/Preferences/com.apple.dt.Xcode.plist")         // Xcode's, and Xcode-beta's
    try fx.folder("lib/Caches/com.apple.dt.Xcode")
    let locations = ["Application Support", "Caches", "Preferences"].map { fx.root + "/lib/" + $0 }

    // Firefox Nightly's executable is "firefox", just like Firefox's.
    let nightly = Leftovers.find(bundleID: "org.mozilla.nightly", names: ["Firefox Nightly", "firefox"], in: locations,
                                 others: [other("org.mozilla.firefox", at: "/Applications/Firefox.app", executable: "firefox")])
    // Xcode-beta has the same bundle ID as Xcode.
    let beta = Leftovers.find(bundleID: "com.apple.dt.Xcode", names: ["Xcode-beta", "Xcode"], in: locations,
                              others: [other("com.apple.dt.Xcode", at: "/Applications/Xcode.app", name: "Xcode")])
    let alone = Leftovers.find(bundleID: "org.mozilla.nightly", names: ["Firefox Nightly", "firefox"], in: locations,
                               others: [])

    #expect(nightly.map { ($0.path as NSString).lastPathComponent } == ["org.mozilla.nightly"])
    #expect(beta.isEmpty)
    #expect(alone.map { ($0.path as NSString).lastPathComponent } == ["org.mozilla.nightly", "Firefox"])
}

@Test func privacyResetsOnlyForAnAppWithItsOwnBundleID() {
    let app = other("com.roblox.RobloxPlayer", at: "/Applications/Roblox.app")
    #expect(Tccutil.reset(for: app, others: []) == RemovalPlan.PrivacyReset(app: app.path, name: "Roblox",
                                                                            bundleID: "com.roblox.RobloxPlayer"))
    #expect(Tccutil.reset(for: other(nil, at: "/Applications/NoID.app"), others: []) == nil)
    #expect(Tccutil.reset(for: other("-rf", at: "/Applications/Odd.app"), others: []) == nil)
    #expect(Tccutil.reset(for: other("com.example.a b", at: "/Applications/Odd.app"), others: []) == nil)
    // A second copy has the same bundle ID: resetting would take its permissions too.
    #expect(Tccutil.reset(for: app, others: [other("com.roblox.robloxplayer", at: "/Users/x/Applications/Roblox.app")]) == nil)
    #expect(Tccutil.reset("com.roblox.RobloxPlayer") == ["reset", "All", "com.roblox.RobloxPlayer"])
}

@Test func anAppsOwnHelpersAreNoOtherApps() {
    let chrome = other("com.google.Chrome", at: "/Applications/Google Chrome.app")
    let canary = "/Applications/Google Chrome Canary.app"
    let apps = [
        chrome,
        other("com.google.Chrome.canary", at: canary),
        other("com.google.Chrome.helper", at: chrome.path + "/Contents/Frameworks/Google Chrome Helper.app"),
        other("com.google.Chrome.canary.helper", at: canary + "/Contents/Frameworks/Helper.app"),
    ]
    #expect(Leftovers.otherApps(than: chrome, among: apps).compactMap(\.bundleID)
            == ["com.google.Chrome.canary", "com.google.Chrome.canary.helper"])
    #expect(Leftovers.otherApps(than: nil, among: apps).count == 4)  // a formula: every app is another app
}

@Test func foldersTaydicCantLookInAreNamed() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let locked = try fx.folder("lib/Cookies")
    let readable = try fx.folder("lib/Caches")
    chmod(locked, 0)  // like ~/Library/Cookies behind privacy protection (that one gives EPERM)
    defer { chmod(locked, 0o755) }

    let found = Leftovers.unreadable([locked, readable, fx.root + "/lib/Not There"])

    #expect(found.map(\.path) == [locked])
    #expect(found.first?.reason == "Permission denied")
}

@Test func pkgReceiptFilesBecomeLeftovers() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let path = try makeApp(fx, "root/Applications/Foo.app", bundleID: "com.example.foo", executable: "Foo")
    let app = try #require(AppFinder.load(path))
    try fx.file("root/Library/Application Support/Foo/data.db")
    try fx.file("root/Library/Application Support/Foo/sub/more.db")
    try fx.file("root/usr/local/bin/foo-cli")
    let files = [
        "Applications/Foo.app/Contents/Info.plist",  // inside the app: not a leftover
        "Library/Application Support/Foo/data.db",
        "Library/Application Support/Foo/sub/more.db",
        "usr/local/bin/foo-cli",
        "usr/local/bin/gone",  // no longer on disk
    ]

    let found = Leftovers.pkgPaths(files: files, root: fx.root + "/root", app: app, others: [])

    #expect(found.map(\.path) == [
        fx.root + "/root/Library/Application Support/Foo",  // the whole folder named after the app
        fx.root + "/root/usr/local/bin/foo-cli",
    ])
    #expect(found.allSatisfy { $0.match == .pkgReceipt })
}

@Test func pkgFilesOfAnotherAppStayOut() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    // One .pkg installed both apps, in a folder named after the first one.
    let path = try makeApp(fx, "root/Applications/Foo/Foo.app", bundleID: "com.example.foo", executable: "Foo")
    let app = try #require(AppFinder.load(path))
    let bar = try #require(AppFinder.load(try makeApp(fx, "root/Applications/Foo/Bar.app", bundleID: "com.example.bar")))
    try fx.file("root/Applications/Foo/Bar.app/Contents/MacOS/Bar")
    try fx.file("root/Applications/Foo/readme.txt")
    try fx.file("root/Library/Application Support/Foo/data.db")
    let files = [
        "Applications/Foo/Foo.app/Contents/Info.plist",
        "Applications/Foo/Bar.app/Contents/MacOS/Bar",  // inside the other app
        "Applications/Foo/readme.txt",                 // its folder holds the other app: only the file
        "Library/Application Support/Foo/data.db",
    ]

    let found = Leftovers.pkgPaths(files: files, root: fx.root + "/root", app: app, others: [bar])

    #expect(found.map(\.path) == [
        fx.root + "/root/Applications/Foo/readme.txt",
        fx.root + "/root/Library/Application Support/Foo",
    ])
}

@Test func mergeKeepsTheStrongestMatchAndDropsNestedItems() {
    let merged = Leftovers.merge([
        Leftover(path: "/tmp/tidy-test/x/a", match: .fuzzy),
        Leftover(path: "/tmp/tidy-test/x/a", match: .bundleID),
        Leftover(path: "/tmp/tidy-test/x/a/inner", match: .name),
        Leftover(path: Paths.home + "/Library/Keychains", match: .bundleID),
    ])
    #expect(merged == [Leftover(path: "/tmp/tidy-test/x/a", match: .bundleID)])
}
