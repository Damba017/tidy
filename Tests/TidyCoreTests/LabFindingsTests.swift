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
