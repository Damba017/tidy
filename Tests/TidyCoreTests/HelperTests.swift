import Foundation
import Testing
@testable import TidyCore

// The helpers inside an app (phase 12): which bundles count, where their files are, what stays.
// Everything here reads only, except the plan tests, which move fixtures into the fake Trash.

private func writePlist(_ info: [String: Any], to path: String) throws {
    try FileManager.default.createDirectory(atPath: Paths.parent(path), withIntermediateDirectories: true)
    let data = try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
    try data.write(to: URL(fileURLWithPath: path))
}

/// TidyApp.app (com.tidymaker.TidyApp) with two helpers: TidyUpdater.app (com.tidymaker.TidyUpdater) deep in its
/// framework, and in that one TidyKeystone.bundle (com.tidymaker.Keystone), the way Chrome carries Google's updater.
private func tidyApp(_ fx: Fixture) throws -> App {
    let path = try makeApp(fx, "apps/TidyApp.app", bundleID: "com.tidymaker.TidyApp")
    let helpers = "apps/TidyApp.app/Contents/Frameworks/TidyApp Framework.framework/Versions/1.2.3/Helpers"
    try makeApp(fx, helpers + "/TidyUpdater.app", bundleID: "com.tidymaker.TidyUpdater", executable: "TidyUpdater")
    try makeApp(fx, helpers + "/TidyUpdater.app/Contents/Helpers/TidyKeystone.bundle", bundleID: "com.tidymaker.Keystone")
    return try #require(AppFinder.load(path))
}

private func other(_ name: String, _ bundleID: String, at folder: String = "/Applications") -> App {
    App(path: folder + "/\(name).app", bundleID: bundleID, bundleName: nil, displayName: nil, executable: nil, source: .manual)
}

/// The helpers' files of `app`, with the fixture's home and its T/ and C/ as the temp folders.
private func files(of app: App, in fx: Fixture, others: [App] = [], processes: [String] = []) -> Helpers.Files {
    Helpers.files(Helpers.inside(app), of: app, home: fx.home, temp: [fx.root + "/T", fx.root + "/C"], others: others,
                  processes: processes)
}

@Test func helpersAreTheSameMakersBundlesInsideTheApp() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let path = try makeApp(fx, "apps/TidyApp.app", bundleID: "com.tidymaker.TidyApp")
    let versions = "apps/TidyApp.app/Contents/Frameworks/TidyApp Framework.framework/Versions/"
    let updater = try makeApp(fx, versions + "1.2.3/Helpers/TidyUpdater.app", bundleID: "com.tidymaker.TidyUpdater",
                              name: "Tidy Updater", executable: "TidyUpdater")
    try makeApp(fx, versions + "1.2.3/Helpers/TidyUpdater.app/Contents/Helpers/TidyKeystone.bundle", bundleID: "com.tidymaker.Keystone")
    try makeApp(fx, "apps/TidyApp.app/Contents/XPCServices/TidyQEMU.xpc", bundleID: "com.tidymaker.QEMUHelper")
    try makeApp(fx, "apps/TidyApp.app/Contents/PlugIns/TidyShare.appex", bundleID: "com.TidyMaker.Share")  // case ignored
    // 12 folders deep is the deepest that counts.
    try makeApp(fx, "apps/TidyApp.app/Contents/a/b/c/d/e/f/g/h/i/j/Deep12.app", bundleID: "com.tidymaker.Deep12")
    try makeApp(fx, "apps/TidyApp.app/Contents/a/b/c/d/e/f/g/h/i/j/k/Deep13.app", bundleID: "com.tidymaker.Deep13")
    // Not helpers:
    try makeApp(fx, versions + "1.2.3/Helpers/TidyApp Helper.app", bundleID: "com.tidymaker.TidyApp.helper")  // the app's own
    try makeApp(fx, "apps/TidyApp.app/Contents/Library/LoginItems/TidyAppLauncher.app",
                bundleID: "com.tidymaker.TidyAppLauncher")                                              // starts with the app's
    try makeApp(fx, "apps/TidyApp.app/Contents/Frameworks/Sparkle.framework/Versions/B/Updater.app",
                bundleID: "org.sparkle-project.Sparkle.Updater")                                        // another maker
    try makeApp(fx, "apps/TidyApp.app/Contents/Resources/Help.bundle", bundleID: "com.apple.Functions.help")  // Apple's
    try makeApp(fx, "apps/TidyApp.app/Contents/Resources/Short.bundle", bundleID: "com.tidymaker")             // two parts
    try makeApp(fx, "apps/TidyApp.app/Contents/Resources/TidyApp_TidyKit.bundle", bundleID: "TidyApp-TidyKit-resources")
    try fx.folder("apps/TidyApp.app/Contents/Resources/NoPlist.app/Contents")                         // no Info.plist
    try writePlist(["CFBundleName": "NoID"], to: path + "/Contents/Resources/NoID.bundle/Contents/Info.plist")  // no ID
    try makeApp(fx, "apps/TidyApp.app/Contents/Resources/Loose.xpc/Thing.app", bundleID: "com.tidymaker.Loose")  // inside a bundle: counts
    // Symlinks are never followed: not Versions/Current, not one that points out of the app.
    try FileManager.default.createSymbolicLink(atPath: fx.root + "/" + versions + "Current", withDestinationPath: "1.2.3")
    try makeApp(fx, "outside/TidyLinked.app", bundleID: "com.tidymaker.Linked")
    try FileManager.default.createSymbolicLink(atPath: path + "/Contents/Linked", withDestinationPath: fx.root + "/outside")

    let helpers = Helpers.inside(try #require(AppFinder.load(path)))

    #expect(Set(helpers.map(\.bundleID)) == [
        "com.tidymaker.TidyUpdater", "com.tidymaker.Keystone", "com.tidymaker.QEMUHelper", "com.TidyMaker.Share",
        "com.tidymaker.Deep12", "com.tidymaker.Loose",
    ])
    #expect(helpers.count == 6)  // one each: Versions/Current wasn't walked
    let first = try #require(helpers.first { $0.bundleID == "com.tidymaker.TidyUpdater" })
    #expect(first.path == updater)
    #expect(first.name == "TidyUpdater")
    #expect(first.names == ["TidyUpdater", "Tidy Updater"])
}

@Test func appsOfAppleOrWithoutAMakerHaveNoHelpers() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let pages = try makeApp(fx, "apps/Pages.app", bundleID: "com.apple.iWork.Pages")
    try makeApp(fx, "apps/Pages.app/Contents/PlugIns/Share.appex", bundleID: "com.apple.iWork.Share")
    let short = try makeApp(fx, "apps/Short.app", bundleID: "tidyshort")
    try makeApp(fx, "apps/Short.app/Contents/Helpers/Helper.app", bundleID: "tidyshort.maker.helper")
    let none = try fx.folder("apps/NoID.app/Contents")
    try writePlist(["CFBundleName": "NoID"], to: none + "/Info.plist")
    try makeApp(fx, "apps/NoID.app/Contents/Helpers/Helper.app", bundleID: "com.tidymaker.Helper")

    #expect(Helpers.inside(try #require(AppFinder.load(pages))).isEmpty)
    #expect(Helpers.inside(try #require(AppFinder.load(short))).isEmpty)
    #expect(Helpers.inside(try #require(AppFinder.load(fx.root + "/apps/NoID.app"))).isEmpty)
}

@Test func helpersFilesAreFoundByBundleIDAndExactNameAndInTheMakersFolder() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let app = try tidyApp(fx)
    let library = "home/Library/"
    let agent = try fx.file(library + "LaunchAgents/com.tidymaker.TidyUpdater.wake.plist")    // the ID with more after it
    let cache = try fx.folder(library + "Caches/com.tidymaker.TidyUpdater")
    let http = try fx.folder(library + "HTTPStorages/com.tidymaker.TidyUpdater")
    let prefs = try fx.file(library + "Preferences/com.tidymaker.Keystone.Agent.plist")
    let direct = try fx.folder(library + "TidyUpdater")                                       // ~/Library itself: exact name
    let temp = try fx.file("T/com.tidymaker.TidyUpdater.lock")
    let support = try fx.folder(library + "Application Support/TidyMaker/TidyUpdater")       // the maker's folder, case ignored
    try fx.file(library + "Application Support/TidyMaker/TidyUpdater/crx_cache/update.crx")  // inside: goes along
    let inLibrary = try fx.folder(library + "TidyMaker/TidyKeystone")                        // the maker's folder in ~/Library
    let byID = try fx.folder(library + "Caches/TidyMaker/com.tidymaker.Keystone")            // named after the ID
    // Not offered:
    try fx.folder(library + "Application Support/TidyMaker/RLZ")                 // not named after a helper
    try fx.folder(library + "Application Support/TidyMaker/TidyUpdaterBackup")   // not exactly
    try fx.folder(library + "Application Support/TidyMaker/Deeper/TidyUpdater")  // one level deeper only
    try fx.folder(library + "Application Support/Other/TidyUpdater")             // not the maker's folder
    try fx.folder(library + "Caches/TidyUpdater-old")                            // fuzzy: never
    try fx.folder(library + "Caches/com.tidymaker.TidyApp")                      // the app's own, not a helper's

    let found = files(of: app, in: fx)

    #expect(Set(found.leftovers.map(\.path)) == [agent, cache, http, prefs, direct, temp, support, inLibrary, byID])
    #expect(found.leftovers.allSatisfy { $0.match == .helper && !$0.checkedByDefault })
    #expect(Leftover.Match.helper.label == "helper")
    #expect(found.notes[agent] == "TidyUpdater" && found.notes[support] == "TidyUpdater")
    #expect(found.notes[prefs] == "TidyKeystone" && found.notes[inLibrary] == "TidyKeystone" && found.notes[byID] == "TidyKeystone")
    #expect(found.notes.count == 9)
    #expect(found.kept.isEmpty)
    // The maker's folder itself always stays.
    #expect(!found.leftovers.contains { $0.path.hasSuffix("/TidyMaker") })
}

@Test func genericHelperNamesNeverMatchButTheBundleIDDoes() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let path = try makeApp(fx, "apps/TidyApp.app", bundleID: "com.tidymaker.TidyApp")
    try makeApp(fx, "apps/TidyApp.app/Contents/Helpers/Updater.app", bundleID: "com.tidymaker.Updater")
    try fx.folder("home/Library/Caches/Updater")
    try fx.folder("home/Library/Updater")
    try fx.folder("home/Library/Application Support/TidyMaker/Updater")
    let byID = try fx.folder("home/Library/Application Support/TidyMaker/com.tidymaker.Updater")

    let found = files(of: try #require(AppFinder.load(path)), in: fx)

    #expect(found.leftovers == [Leftover(path: byID, match: .helper)])
}

@Test func theMakersFolderIsNeverAGenericOrMacOSNameNorALink() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    // A maker called "fonts": ~/Library/Fonts is macOS's own.
    let fonts = try makeApp(fx, "apps/FontApp.app", bundleID: "com.fonts.FontApp")
    try makeApp(fx, "apps/FontApp.app/Contents/Helpers/FontHelper.app", bundleID: "com.fonts.FontHelper")
    try fx.folder("home/Library/Fonts/FontHelper")
    // A maker called "app": too generic.
    let generic = try makeApp(fx, "apps/Thing.app", bundleID: "com.app.Thing")
    try makeApp(fx, "apps/Thing.app/Contents/Helpers/Watcher.app", bundleID: "com.app.Watcher")
    try fx.folder("home/Library/Application Support/App/Watcher")
    // A maker's folder that's a link (to somewhere else) isn't followed.
    let tidy = try tidyApp(fx)
    try fx.folder("elsewhere/TidyUpdater")
    try fx.folder("home/Library/Application Support")
    try FileManager.default.createSymbolicLink(atPath: fx.home + "/Library/Application Support/TidyMaker",
                                               withDestinationPath: fx.root + "/elsewhere")

    #expect(files(of: try #require(AppFinder.load(fonts)), in: fx) == Helpers.Files())
    #expect(files(of: try #require(AppFinder.load(generic)), in: fx) == Helpers.Files())
    #expect(files(of: tidy, in: fx) == Helpers.Files())
}

@Test func anotherAppOfTheSameMakerKeepsTheHelpersFiles() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let app = try tidyApp(fx)
    let cache = try fx.folder("home/Library/Caches/com.tidymaker.TidyUpdater")
    try fx.folder("home/Library/TidyMaker/TidyKeystone")

    let kept = files(of: app, in: fx, others: [other("TidyDrive", "com.tidymaker.drive"), other("TidyDrive", "com.tidymaker.drive", at: "/tmp")])

    #expect(kept.leftovers.isEmpty && kept.notes.isEmpty)
    #expect(kept.kept == ["Kept the files of TidyUpdater and TidyKeystone (inside TidyApp): TidyDrive, by the same maker, "
        + "may use them too."])

    // A copy of a helper (running from where it installed itself) isn't another app; another maker's app neither.
    let copies = [
        other("TidyUpdater", "com.tidymaker.TidyUpdater", at: fx.home + "/Library/Application Support/TidyMaker/TidyUpdater/1.2.3"),
        other("TidyKeystoneAgent", "com.tidymaker.Keystone.Agent", at: fx.home + "/Library/TidyMaker/TidyKeystone"),
        other("Unrelated", "com.othermaker.Unrelated"),
    ]
    let offered = files(of: app, in: fx, others: copies)
    #expect(offered.leftovers.map(\.path).contains(cache))
    #expect(offered.leftovers.count == 2 && offered.kept.isEmpty)
}

@Test func withoutFilesThereIsNothingToKeepOrSay() throws {
    let fx = try Fixture()
    defer { fx.remove() }

    let found = files(of: try tidyApp(fx), in: fx, others: [other("TidyDrive", "com.tidymaker.drive")])

    #expect(found == Helpers.Files())
}

@Test func whatAnotherAppClaimsIsNotAHelpersFile() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let app = try tidyApp(fx)
    // Another maker's app that shares the helper's name.
    try fx.folder("home/Library/Application Support/TidyMaker/TidyUpdater")
    try fx.folder("home/Library/Caches/TidyUpdater")

    let found = files(of: app, in: fx, others: [other("TidyUpdater", "org.someone.TidyUpdater")])

    #expect(found == Helpers.Files())
}

@Test func itemsARunningProgramLivesInStay() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let app = try tidyApp(fx)
    let support = try fx.folder("home/Library/Application Support/TidyMaker/TidyUpdater")
    let cache = try fx.folder("home/Library/Caches/com.tidymaker.TidyUpdater")
    let running = support + "/1.2.3/TidyUpdater.app/Contents/MacOS/TidyUpdater"

    let found = files(of: app, in: fx, processes: ["/usr/bin/true", support + "Backup/x", running])

    #expect(found.leftovers == [Leftover(path: cache, match: .helper)])
    #expect(found.notes == [cache: "TidyUpdater"])
    #expect(found.kept == ["Kept \(Paths.display(support)): TidyUpdater is running (\(running))."])
}

@Test func whatTheAppsOwnSearchFindsKeepsItsLabel() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let shared = try fx.folder("home/Library/Caches/shared")
    let own = try fx.folder("home/Library/Caches/own")
    let helpers = Helpers.Files(leftovers: [Leftover(path: shared, match: .helper), Leftover(path: own, match: .helper)],
                                notes: [shared: "TidyUpdater", own: "TidyUpdater"])

    let all = helpers.added(to: [Leftover(path: shared, match: .zap)])

    #expect(all.leftovers == [Leftover(path: shared, match: .zap), Leftover(path: own, match: .helper)])
    #expect(all.notes == [own: "TidyUpdater"])
}

@Test func helpersFilesGetABlockAndAQuestionOfTheirOwn() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let sure = try fx.folder("home/Library/Caches/com.tidymaker.TidyApp")
    let agent = try fx.file("home/Library/LaunchAgents/com.tidymaker.TidyUpdater.wake.plist")
    let support = try fx.folder("home/Library/Application Support/TidyMaker/TidyUpdater")
    let t = Transcript()
    t.answers = [true, false]       // the sure item: yes; one by one: the folder no
    t.choices = [.oneByOne, .all]   // then all for the rest: the agent

    let plan = RemovalPlan(paths: [sure, support, agent],
                           doubtful: [.fuzzy([]), .dotfiles([]), .helpers([agent: "TidyUpdater", support: "TidyUpdater"])],
                           home: fx.home)
    let text = plan.render()
    let result = run(plan, in: fx, t)

    #expect(text.contains { $0.hasPrefix("Files of the app's helpers, asked separately (named after a program inside the app, "
        + "like its updater; another app of the same maker may use it too): 2 items") })
    #expect(text.contains { $0.hasSuffix("  com.tidymaker.TidyUpdater.wake.plist  (stops its launchd job first)  (TidyUpdater)") })
    #expect(text.contains { $0.hasSuffix("  TidyUpdater  (TidyUpdater)") })
    #expect(t.questions.count == 4)
    #expect(t.questions[0].hasPrefix("Move 1 item, "))  // the sure y takes only the sure one
    #expect(t.questions[1].hasPrefix("Move the 2 files of the app's helpers ("))
    #expect(t.questions[2].hasPrefix("Move \(Paths.display(support)) (") && t.questions[2].contains("TidyUpdater"))
    #expect(t.questions[3].hasPrefix("Move the remaining 1 file of the app's helpers ("))
    #expect(t.launchctlCalls == [["bootout", "gui/\(getuid())", agent]])
    #expect(result.moved == 2)
    #expect(Set(fx.trashed()) == ["com.tidymaker.TidyApp", "com.tidymaker.TidyUpdater.wake.plist"])
    #expect(Paths.exists(support))
}

@Test func helpersFilesNeverGoOnTheSureYes() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let sure = try fx.folder("home/Library/Caches/com.tidymaker.TidyApp")
    let agent = try fx.file("home/Library/LaunchAgents/com.tidymaker.TidyUpdater.wake.plist")
    let t = Transcript()
    t.answer = true  // yes to every y/N; the helpers' question is answered none

    let result = run(RemovalPlan(paths: [sure, agent], doubtful: [.helpers([agent: "TidyUpdater"])], home: fx.home), in: fx, t)

    #expect(result.moved == 1)
    #expect(fx.trashed() == ["com.tidymaker.TidyApp"])
    #expect(Paths.exists(agent))
    #expect(t.launchctlCalls.isEmpty)
}

@Test(arguments: [
    ([String](), ""),
    (["GoogleUpdater"], "GoogleUpdater"),
    (["A", "B"], "A and B"),
    (["A", "B", "C"], "A, B and C"),
])
func namesAreListedInPlainWords(names: [String], text: String) {
    #expect(Helpers.list(names) == text)
}
