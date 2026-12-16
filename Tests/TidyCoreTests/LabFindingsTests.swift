import Foundation
import Testing
@testable import TidyCore

// What the test lab (phase 11) found taydic missing, with the real paths from its reports (CotEditor and
// Vivaldi, 2026-12-16). Everything here reads only.

private func app(_ name: String, _ bundleID: String?) -> App {
    App(path: "/Applications/\(name).app", bundleID: bundleID, bundleName: nil, displayName: nil, executable: nil,
        source: .manual)
}

private let recentDocuments = "home/Library/Application Support/com.apple.sharedfilelist/"
    + "com.apple.LSSharedFileList.ApplicationRecentDocuments/"

@Test func theAppsRecentDocumentsListIsFoundByItsBundleID() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let own = try fx.file(recentDocuments + "com.coteditor.coteditor.sfl4")   // the bundle ID in lower case
    let older = try fx.file(recentDocuments + "com.coteditor.coteditor.sfl3") // from an older macOS
    try fx.file(recentDocuments + "com.apple.textedit.sfl4")                  // macOS's own app
    try fx.file(recentDocuments + "com.deezer.deezer-desktop.sfl4")           // another app's
    // The lists all apps share are one folder up: never searched.
    try fx.file("home/Library/Application Support/com.apple.sharedfilelist/com.apple.LSSharedFileList.RecentDocuments.sfl4")

    let found = Leftovers.find(bundleID: "com.coteditor.CotEditor", names: ["CotEditor"], home: fx.home, temp: [],
                               others: [])

    #expect(found == [Leftover(path: older, match: .bundleID), Leftover(path: own, match: .bundleID)])
    #expect(found.allSatisfy { $0.checkedByDefault })
    // The folder itself never goes, only what's in it.
    #expect(Denylist.reason(for: Paths.parent(own), home: fx.home) == "standard folder, only what's inside may go")
    #expect(Denylist.reason(for: own, home: fx.home) == nil)
}

@Test func recentDocumentsListsAreFoundByNameOnlyAsFuzzy() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let own = try fx.file(recentDocuments + "com.coteditor.coteditor.sfl4")  // no bundle ID to go by: fuzzy
    try fx.file(recentDocuments + "com.apple.coteditor.sfl4")                // Apple's: never by name

    let found = LeftoverSearch.find("coteditor", home: fx.home, temp: [], toolFolders: [], others: [])

    #expect(found == [Leftover(path: own, match: .fuzzy)])
}

@Test func dotfilesWithTheAppsNameAsAWholeWordAreAskedSeparately() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let reporting = try fx.file("home/.local/share/.vivaldi_reporting_data")  // Vivaldi's, from the lab
    let config = try fx.folder("home/.config/vivaldi")
    try fx.file("home/.config/vivaldi/settings")                              // inside one that's found: goes along
    let state = try fx.file("home/.local/state/Vivaldi.log")
    let cache = try fx.folder("home/.cache/vivaldi-updater")
    let inHome = try fx.file("home/.vivaldirc-old.vivaldi")
    try fx.file("home/vivaldi notes.txt")                         // in ~ itself only dot-names count
    try fx.folder("home/.config/vivaldisnapshot")                 // not a whole word
    try fx.folder("home/.cache/com.apple.vivaldi")                // Apple's names never
    try fx.folder("home/.config/obsidian-vivaldi-sync")           // another app's name is in it too
    try fx.folder("home/.local/share/deeper/vivaldi")             // one level deep only
    try fx.folder("home/.local/bin/vivaldi")                      // not one of the folders
    try fx.folder("home/Library/vivaldi-dotfile-lookalike")       // not one of the folders

    let found = Leftovers.dotfileMatches(names: ["Vivaldi"], home: fx.home, toolFolders: [],
                                         others: [app("Obsidian", "md.obsidian")])

    #expect(Set(found.map(\.path)) == [reporting, config, state, cache, inHome])
    #expect(found.allSatisfy { $0.match == .dotfile && !$0.checkedByDefault })
    #expect(Leftover.Match.dotfile.label == "dotfile")
}

@Test func namesOfSeveralWordsMatchWrittenAnyWay() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let dashed = try fx.folder("home/.config/prism-launcher")
    let joined = try fx.folder("home/.local/share/PrismLauncher")
    let spaced = try fx.folder("home/.cache/Prism Launcher")
    try fx.folder("home/.config/prism")      // only part of the name
    try fx.folder("home/.config/launcher")   // only part of the name

    let found = Leftovers.dotfileMatches(names: ["Prism Launcher"], home: fx.home, toolFolders: [], others: [])

    #expect(Set(found.map(\.path)) == [dashed, joined, spaced])
}

@Test(arguments: [
    (".vivaldi_reporting_data", ["vivaldi"], true),
    ("vivaldi", ["vivaldi"], true),
    ("Vivaldi.log", ["vivaldi"], true),
    ("vivaldisnapshot", ["vivaldi"], false),
    ("myvivaldi", ["vivaldi"], false),
    ("prismlauncher", ["prism launcher"], true),
    ("prism.launcher.cfg", ["prism launcher"], true),
    ("launcher-prism", ["prism launcher"], false),
    ("com.apple.vivaldi", ["vivaldi"], false),
    ("vivaldi", [], false),
])
func wholeWordMatching(entry: String, names: [String], matches: Bool) {
    #expect(Leftovers.wholeWord(entry, names) == matches)
}

@Test func dotfilesOfANameMacOSHasAToolOfStay() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    try fx.file("bin/zsh")                      // macOS's own tool of that name
    try fx.file("home/.zsh_history")
    try fx.file("home/.config/zsh-theme")

    #expect(Leftovers.dotfileMatches(names: ["zsh"], home: fx.home, toolFolders: [fx.root + "/bin"], others: []).isEmpty)
    // Too short or too common: nothing.
    try fx.file("home/.config/helper-data")
    #expect(Leftovers.dotfileMatches(names: ["helper", "go"], home: fx.home, toolFolders: [], others: []).isEmpty)
}

@Test func leftoversFindsDotfilesButTheExactOnesStayTicked() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let exact = try fx.folder("home/.config/tidytesttool")              // the brew-style one: a name match
    let other = try fx.file("home/.local/share/.tidytesttool_history")  // the rest: a dotfile

    let found = LeftoverSearch.find("tidytesttool", home: fx.home, temp: [], toolFolders: [], others: [])

    #expect(found == [Leftover(path: exact, match: .name), Leftover(path: other, match: .dotfile)])
}

// Chrome (2026-12-16): three uninstalls left Google's updater behind, which Chrome carries inside itself.
// The bundles and names are Chrome 159.0.8154.108's, the paths those of the lab run.

private func chrome(_ fx: Fixture) throws -> App {
    let path = try makeApp(fx, "apps/Google Chrome.app", bundleID: "com.google.Chrome", name: "Chrome", executable: "Google Chrome")
    let framework = "apps/Google Chrome.app/Contents/Frameworks/Google Chrome Framework.framework"
    let helpers = framework + "/Versions/159.0.8154.108/Helpers"
    try makeApp(fx, helpers + "/Google Chrome Helper.app", bundleID: "com.google.Chrome.helper", name: "Chrome Helper",
                executable: "Google Chrome Helper")
    try makeApp(fx, helpers + "/GoogleUpdater.app", bundleID: "com.google.GoogleUpdater", name: "GoogleUpdater",
                executable: "GoogleUpdater")
    let keystone = helpers + "/GoogleUpdater.app/Contents/Helpers/GoogleSoftwareUpdate.bundle"
    try makeApp(fx, keystone, bundleID: "com.google.Keystone", name: "GoogleSoftwareUpdate", executable: "GoogleSoftwareUpdate")
    // 13 folders deep: past the limit. Its files match Keystone's bundle ID anyway (com.google.Keystone.Agent.plist).
    try makeApp(fx, keystone + "/Contents/Resources/GoogleSoftwareUpdateAgent.app", bundleID: "com.google.Keystone.Agent",
                name: "GoogleSoftwareUpdateAgent", executable: "GoogleSoftwareUpdateAgent")
    let fm = FileManager.default
    try fm.createSymbolicLink(atPath: fx.root + "/" + framework + "/Versions/Current", withDestinationPath: "159.0.8154.108")
    try fm.createSymbolicLink(atPath: fx.root + "/" + framework + "/Helpers", withDestinationPath: "Versions/Current/Helpers")
    return try #require(AppFinder.load(path))
}

@Test func chromesUpdaterIsFoundThroughTheHelpersInsideIt() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let app = try chrome(fx)
    let library = "home/Library/"
    let agent = try fx.file(library + "LaunchAgents/com.google.GoogleUpdater.wake.plist")
    let updater = try fx.folder(library + "Application Support/Google/GoogleUpdater")
    try fx.file(library + "Application Support/Google/GoogleUpdater/crx_cache/update.crx")
    let cache = try fx.folder(library + "Caches/com.google.GoogleUpdater")
    let http = try fx.folder(library + "HTTPStorages/com.google.GoogleUpdater")
    let keystone = try fx.folder(library + "Google/GoogleSoftwareUpdate")
    try fx.folder(library + "Google/GoogleSoftwareUpdate/Actives/com.google.Chrome")
    let keystonePrefs = try fx.file(library + "Preferences/com.google.Keystone.Agent.plist")
    try fx.folder(library + "Application Support/Google/RLZ")     // stays: not named after a helper
    try fx.folder(library + "Application Support/Google/Chrome")  // Chrome's profile, not a helper's
    try fx.folder(library + "Caches/Google/Chrome")
    try fx.file(library + "Preferences/com.google.Chrome.plist")  // the app's own search finds that one

    let helpers = Helpers.inside(app)
    let found = Helpers.files(helpers, of: app, home: fx.home, temp: [], others: [], processes: [])

    #expect(helpers.map(\.bundleID) == ["com.google.GoogleUpdater", "com.google.Keystone"])
    #expect(helpers.map(\.name) == ["GoogleUpdater", "GoogleSoftwareUpdate"])
    #expect(Set(found.leftovers.map(\.path)) == [agent, updater, cache, http, keystone, keystonePrefs])
    #expect(found.notes[updater] == "GoogleUpdater" && found.notes[agent] == "GoogleUpdater")
    #expect(found.notes[keystone] == "GoogleSoftwareUpdate" && found.notes[keystonePrefs] == "GoogleSoftwareUpdate")
    #expect(found.kept.isEmpty)

    // With Google Drive installed, the updater may serve that one too.
    let drive = App(path: "/Applications/Google Drive.app", bundleID: "com.google.drivefs", bundleName: nil, displayName: nil,
                    executable: nil, source: .manual)
    let kept = Helpers.files(helpers, of: app, home: fx.home, temp: [], others: [drive], processes: [])
    #expect(kept.leftovers.isEmpty)
    #expect(kept.kept == ["Kept the files of GoogleUpdater and GoogleSoftwareUpdate (inside Google Chrome): Google Drive, "
        + "by the same maker, may use them too."])
}
