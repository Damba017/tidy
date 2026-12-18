import Foundation
import Testing
@testable import TidyCore

// An app's folder inside its maker's folder (phase 15): Chrome from a .dmg keeps its profile in
// ~/Library/Application Support/Google/Chrome, two levels deep. Here the maker is TidyGoogle (com.tidygoogle.…), so
// nothing on the real Mac can match. Everything here reads only.

/// "Tidy Chrome.app" (com.tidygoogle.TidyChrome), bundle name "TidyChrome", the way Chrome is "Google Chrome" and "Chrome".
private func tidyChrome(_ fx: Fixture, helper: Bool = false) throws -> App {
    let path = try makeApp(fx, "apps/Tidy Chrome.app", bundleID: "com.tidygoogle.TidyChrome", name: "TidyChrome",
                           executable: "Tidy Chrome")
    if helper {
        try makeApp(fx, "apps/Tidy Chrome.app/Contents/Frameworks/F.framework/Versions/1/Helpers/TidyUpdater.app",
                    bundleID: "com.tidygoogle.TidyUpdater")
    }
    return try #require(AppFinder.load(path))
}

private func other(_ name: String, _ bundleID: String, bundleName: String? = nil) -> App {
    App(path: "/Applications/\(name).app", bundleID: bundleID, bundleName: bundleName, displayName: nil, executable: nil,
        source: .manual)
}

private func inMakersFolder(_ app: App, in fx: Fixture, others: [App] = []) -> [Leftover] {
    Leftovers.merge(Leftovers.inMakersFolder(bundleID: app.bundleID, names: app.names, home: fx.home, others: others))
}

@Test func anAppsFolderInItsMakersFolderIsFoundByExactNameOrBundleID() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let app = try tidyChrome(fx)
    let library = "home/Library/"
    let profile = try fx.folder(library + "Application Support/TidyGoogle/TidyChrome")      // its bundle name
    try fx.file(library + "Application Support/TidyGoogle/TidyChrome/Default/Bookmarks")     // inside: goes along
    let cache = try fx.folder(library + "Caches/tidygoogle/tidy chrome")                     // case ignored, both levels
    let inLibrary = try fx.folder(library + "TidyGoogle/TidyChrome")                          // the maker's folder in ~/Library
    let byID = try fx.folder(library + "Logs/TidyGoogle/com.tidygoogle.TidyChrome")          // named after the bundle ID
    // Not offered:
    try fx.folder(library + "Application Support/TidyGoogle/TidyChrome Canary")   // another app's name
    try fx.folder(library + "Application Support/TidyGoogle/Drive")               // another app's
    try fx.folder(library + "Application Support/TidyGoogle/TidyUpdater")         // the updater's (a helper, see below)
    try fx.folder(library + "Application Support/TidyGoogle/RLZ")                 // not named after the app
    try fx.folder(library + "Application Support/TidyGoogle/TidyChromeBackup")    // not exactly
    try fx.folder(library + "Application Support/TidyGoogle/Deeper/TidyChrome")   // one level deeper only
    try fx.folder(library + "Application Support/Other/TidyChrome")               // not the maker's folder
    try fx.folder(library + "Caches/TidyGoogle/com.tidygoogle.TidyChrome.canary") // only the very bundle ID

    let found = inMakersFolder(app, in: fx)

    #expect(found == [Leftover(path: byID, match: .bundleID), Leftover(path: profile, match: .name),
                      Leftover(path: cache, match: .name), Leftover(path: inLibrary, match: .name)])
    #expect(found.allSatisfy { $0.checkedByDefault })
    // The maker's folder itself always stays.
    #expect(!found.contains { $0.path.lowercased().hasSuffix("/tidygoogle") })
}

@Test func anotherAppKeepsWhatItClaimsInTheMakersFolder() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let app = try tidyChrome(fx)
    let support = "home/Library/Application Support/TidyGoogle/"
    let profile = try fx.folder(support + "TidyChrome")
    let canaryProfile = try fx.folder(support + "TidyChrome Canary")
    try fx.folder(support + "DriveFS")
    let canary = other("Tidy Chrome Canary", "com.tidygoogle.TidyChrome.canary", bundleName: "TidyChrome Canary")
    let drive = other("Tidy Drive", "com.tidygoogle.drivefs", bundleName: "DriveFS")

    // The existing other-app rules (his choice): another app of the same maker doesn't keep the app's own folder.
    #expect(inMakersFolder(app, in: fx, others: [canary, drive]) == [Leftover(path: profile, match: .name)])
    // Uninstalling the Canary next to Chrome: only the Canary's own.
    let canaryApp = App(path: fx.root + "/apps/Tidy Chrome Canary.app", bundleID: "com.tidygoogle.TidyChrome.canary",
                        bundleName: "TidyChrome Canary", displayName: nil, executable: nil, source: .manual)
    #expect(inMakersFolder(canaryApp, in: fx, others: [app, drive]) == [Leftover(path: canaryProfile, match: .name)])
    // As everywhere else: what another app goes by too is shared, so it stays. By the same name: the folder named
    // after it. A second copy (the same bundle ID, another name): the one named after the bundle ID.
    let byID = try fx.folder(support + "com.tidygoogle.TidyChrome")
    #expect(inMakersFolder(app, in: fx) == [Leftover(path: byID, match: .bundleID), Leftover(path: profile, match: .name)])
    #expect(inMakersFolder(app, in: fx, others: [other("TidyChrome", "com.someone.else")]) == [Leftover(path: byID, match: .bundleID)])
    #expect(inMakersFolder(app, in: fx, others: [other("Tidy Chrome Beta", "com.tidygoogle.TidyChrome")])
        == [Leftover(path: profile, match: .name)])
}

@Test func nothingWithoutAMakersFolderOrAnythingOfTheAppInIt() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let app = try tidyChrome(fx)
    // A maker without a folder.
    try fx.folder("home/Library/Application Support/Other/TidyChrome")
    #expect(inMakersFolder(app, in: fx).isEmpty)
    // A maker's folder with nothing of the app in it.
    try fx.folder("home/Library/Application Support/TidyGoogle/RLZ")
    try fx.folder("home/Library/Application Support/TidyGoogle/Drive")
    #expect(inMakersFolder(app, in: fx).isEmpty)
    // A maker's folder that's a link (to somewhere else) isn't followed.
    try fx.folder("elsewhere/TidyChrome")
    try fx.folder("home/Library/Caches")
    try FileManager.default.createSymbolicLink(atPath: fx.home + "/Library/Caches/TidyGoogle", withDestinationPath: fx.root + "/elsewhere")
    #expect(inMakersFolder(app, in: fx).isEmpty)
}

@Test func noMakersFolderForAShortGenericOrMacOSMakerNorWithoutABundleID() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    func find(_ bundleID: String?, _ name: String) -> [Leftover] {
        Leftovers.inMakersFolder(bundleID: bundleID, names: [name], home: fx.home, others: [])
    }
    try fx.folder("home/Library/Fonts/FontApp")                         // a maker called "fonts": macOS's own folder
    try fx.folder("home/Library/Application Support/App/Thing")         // "app": too generic
    try fx.folder("home/Library/Application Support/Ab/Thing")          // "ab": too short
    try fx.folder("home/Library/Application Support/TidyGoogle/Thing")  // a bundle ID of two parts has no maker's part
    try fx.folder("home/Library/Application Support/Apple/Thing")       // Apple's

    #expect(find("com.fonts.FontApp", "FontApp").isEmpty)
    #expect(find("com.app.Thing", "Thing").isEmpty)
    #expect(find("com.ab.Thing", "Thing").isEmpty)
    #expect(find("tidygoogle.Thing", "Thing").isEmpty)
    #expect(find("com.apple.Thing", "Thing").isEmpty)
    #expect(find(nil, "Thing").isEmpty)
}

@Test func uninstallOffersTheFolderTickedNextToTheHelpersFiles() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let app = try tidyChrome(fx, helper: true)
    let support = "home/Library/Application Support/TidyGoogle/"
    let profile = try fx.folder(support + "TidyChrome")
    let updater = try fx.folder(support + "TidyUpdater")
    try fx.folder(support + "RLZ")
    let prefs = try fx.file("home/Library/Preferences/com.tidygoogle.TidyChrome.plist")
    func find(others: [App]) -> (leftovers: [Leftover], notes: [String: String], kept: [String]) {
        Leftovers.find(for: app, home: fx.home, temp: [fx.root + "/T", fx.root + "/C"], toolFolders: [fx.root + "/bin"],
                       others: others, pkg: [], processes: [])
    }

    let found = find(others: [])
    #expect(found.leftovers == [Leftover(path: prefs, match: .bundleID), Leftover(path: profile, match: .name),
                                Leftover(path: updater, match: .helper)])
    #expect(found.notes == [updater: "TidyUpdater"])
    #expect(found.kept.isEmpty)

    // With another app of the maker the helper's files stay (phase 12), the app's own folder doesn't.
    let kept = find(others: [other("Tidy Drive", "com.tidygoogle.drivefs")])
    #expect(kept.leftovers == [Leftover(path: prefs, match: .bundleID), Leftover(path: profile, match: .name)])
    #expect(kept.kept == ["Kept the files of TidyUpdater (inside Tidy Chrome): Tidy Drive, by the same maker, may use them too."])
}
