import Foundation
import TidyCore

/// Prints one line of output, with taydic's few colours when stdout is a terminal and NO_COLOR isn't set.
func show(_ line: String) {
    print(useColor ? Output.colored(line) : line)
}

private let useColor = isatty(STDOUT_FILENO) == 1 && (ProcessInfo.processInfo.environment["NO_COLOR"] ?? "").isEmpty

/// What System Integrity Protection keeps where it is (e.g. `com.apple.WebKit.GPU+<bundle ID>` in the temp
/// folder), so it's not in the list. Nothing when there's nothing to say.
func showSIPNote(_ paths: [String]) {
    guard !paths.isEmpty else { return }
    show("")
    show("Not in the list: protected by System Integrity Protection, nothing can move these:")
    Output.grouped(paths) { _, name in "      " + name }.forEach(show)
}

/// What macOS privacy protection kept out of the list (`protected` items, and `notSearched` folders
/// taydic couldn't look in at all), and how to let taydic in. Nothing when there's nothing to say.
func showPrivacyNotes(protected: [String], notSearched: [(path: String, reason: String)] = []) {
    guard !protected.isEmpty || !notSearched.isEmpty else { return }
    show("")
    if !protected.isEmpty {
        show("Not in the list: macOS won't let taydic touch these without Full Disk Access:")
        Output.grouped(protected) { _, name in "      " + name }.forEach(show)
    }
    let privacy = notSearched.filter { $0.reason == RemovalPlan.privacyReason }
    if !notSearched.isEmpty && !protected.isEmpty && privacy.count == notSearched.count {
        show("Not searched, same reason:")
        notSearched.forEach { show(Output.folderLine($0.path)) }
    } else if !notSearched.isEmpty {
        show("Not searched, so leftovers in there aren't in the list either:")
        notSearched.forEach { show(Output.folderLine($0.path) + "  (\($0.reason))") }
    }
    if !protected.isEmpty || !privacy.isEmpty {
        show("To include them: System Settings → Privacy & Security → Full Disk Access → add your terminal app.")
    }
}

/// Why some apps are "unknown" (brew didn't answer, or a cask's app can't be found), or formulae are missing.
/// Nothing when brew answered everything, or isn't there at all.
func showBrewProblem(_ found: Candidates.Found) {
    guard found.unknownReason != nil || found.formulaeProblem != nil else { return }
    show("")
    if let reason = found.unknownReason {
        show("Careful: \(reason)")
        show("Apps that may be Homebrew's are \"unknown\" in this list, and can't be uninstalled now.")
    }
    if let problem = found.formulaeProblem {
        show("\(problem) Its formulae aren't in this list.")
    }
    show("")
}
