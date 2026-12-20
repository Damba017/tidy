import Foundation
import TidyCore

/// `taydic uninstall [name...]`: find what to remove, quit running apps, then the .app part (review +
/// safety core) and after that the brew flow per package. Saying no in one part skips only that part.
func runUninstall(names: [String], dryRun: Bool) -> Int32 {
    let interactive = isatty(STDIN_FILENO) == 1 && isatty(STDOUT_FILENO) == 1
    if Brew.isInstalled { print("Asking Homebrew what's installed…") }
    let found = Candidates.all()
    let candidates = found.list
    showBrewProblem(found)
    var targets: [Candidate] = []
    var refused = false
    func add(_ candidate: Candidate) {
        if candidate.source == .unknown {
            show("Skipped: " + (candidate.refusal ?? candidate.name))
            refused = true
            return
        }
        // One run of brew removes every app of a cask.
        if !targets.contains(where: { $0 == candidate || ($0.package != nil && $0.package == candidate.package) }) {
            targets.append(candidate)
        }
    }

    if names.isEmpty {
        guard interactive else {
            FileHandle.standardError.write(Data("taydic: give one or more names when not running in a terminal.\n".utf8))
            return 2
        }
        print("Measuring \(candidates.count) apps and packages…")
        let sizes = measure(candidates.map(\.path))
        Terminal.start()
        let picked = pick(candidates, sizes: sizes, dryRun: dryRun)
        Terminal.stop()
        guard let picked, !picked.isEmpty else {
            print("Nothing selected; nothing was changed.")
            return 0
        }
        picked.forEach(add)
    } else {
        for name in names {
            // A path to an app bundle is taken as is; one a cask owns still goes via brew. Any other path is refused.
            if name.contains("/") || name.lowercased().hasSuffix(".app") {
                if let candidate = Candidates.app(at: name, in: found) {
                    add(candidate)
                    continue
                }
                if name.contains("/") {
                    print("Not an app (a folder ending in .app, with an Info.plist): \(Paths.display(Paths.normalize(name))); skipped.")
                    continue
                }
            }
            let matches = Candidates.matches(name, in: candidates)
            switch matches.count {
            case 0: print("Nothing matches \"\(name)\"; skipped.")
            case 1: add(matches[0])
            default:
                if let choice = pickOne(name, from: matches, interactive: interactive) { add(choice) } else { print("Skipped \"\(name)\".") }
            }
        }
    }
    guard !targets.isEmpty else {
        print("Nothing to uninstall.")
        return refused ? 1 : 0
    }

    show("")
    show("Found \(targets.count):")
    for candidate in targets {
        show("  \(candidate.name)  ·  \(candidate.source.rawValue)  ·  \(candidate.path)")
        let others = found.others(with: candidate)
        if let package = candidate.package, !others.isEmpty {
            show("    brew removes every app of \(package.name), so this goes too: \(others.map(\.name).joined(separator: ", "))")
        }
    }

    // Of a cask with more apps: all of them, as brew removes them together.
    func runningApps(of candidate: Candidate) -> [App] {
        ([candidate.app].compactMap { $0 } + found.others(with: candidate)).filter(RunningApps.isRunning)
    }
    let running = targets.filter { !runningApps(of: $0).isEmpty }
    if !running.isEmpty {
        let names = running.flatMap(runningApps).map(\.name)
        let list = names.joined(separator: ", ")
        let one = names.count == 1
        show("")
        if dryRun {
            show("--dry-run: would ask to quit \(list) first.")
        } else if ask("\(list) \(one ? "is" : "are") running. Quit \(one ? "it" : "them") now?") {
            for candidate in running {
                for app in runningApps(of: candidate) {
                    if RunningApps.quit(app) {
                        show("  quit    \(app.name)")
                    } else {
                        show("\(app.name) didn't quit, so it's skipped. Quit it yourself and run taydic again.")
                        targets.removeAll { $0 == candidate }
                    }
                }
            }
        } else {
            show("Skipped \(list): \(one ? "it's" : "they're") still running.")
            targets.removeAll { running.contains($0) }
        }
    }

    var ok = true
    let apps = targets.filter { $0.package == nil }
    let viaBrew = targets.filter { $0.package != nil }
    if !apps.isEmpty {
        // Brew packages aren't in the review list (brew removes them, not taydic), so say they come next.
        let note = viaBrew.isEmpty ? nil
            : "After this list: " + viaBrew.map { "\($0.name) (\($0.source.rawValue))" }.joined(separator: ", ")
                + ", via brew with " + (viaBrew.count == 1 ? "its" : "their") + " own questions."
        ok = uninstallApps(apps, dryRun: dryRun, interactive: interactive, note: note)
    }
    for candidate in viaBrew {
        show("")
        _ = BrewFlow.run(candidate, dryRun: dryRun, say: show, ask: ask, choose: choose)
    }
    return ok && !refused ? 0 : 1
}

/// The .app part: one review list for all apps and their leftovers, then the safety core.
/// False if something failed to move.
private func uninstallApps(_ apps: [Candidate], dryRun: Bool, interactive: Bool, note: String?) -> Bool {
    show("")
    show("Looking for leftovers…")
    let found = UninstallList.find(for: apps)
    let list = ReviewList(groups: found.groups)
    let selected: [String]
    if interactive {
        Terminal.start()
        let result = review(list, title: "uninstall", dryRun: dryRun, note: note)
        Terminal.stop()
        guard let result else {
            print("Cancelled; no apps were changed.")
            return true
        }
        selected = result
    } else {
        printPlain(list)
        if let note { print(note) }
        selected = list.selectedPaths
    }
    // What of the helpers' files stayed, and why (another app of the same maker, a program running from it).
    if !found.kept.isEmpty {
        show("")
        found.kept.forEach(show)
    }
    showSIPNote(found.sipProtected)
    showPrivacyNotes(protected: found.privacyProtected, notSearched: Leftovers.unreadable(Leftovers.locations()))
    guard !selected.isEmpty else {
        print("Nothing selected; no apps were changed.")
        return true
    }

    let plan = found.plan(for: selected)
    show("")
    let result = Remover.run(plan, dryRun: dryRun, say: show, ask: ask, choose: choose)
    return result.failed == 0
}

/// Several candidates match `name`: let the user pick one by number.
private func pickOne(_ name: String, from candidates: [Candidate], interactive: Bool) -> Candidate? {
    print("\"\(name)\" matches \(candidates.count):")
    for (index, candidate) in candidates.enumerated() {
        print("  \(index + 1)  \(fit(candidate.name, 24))  \(fit(candidate.source.rawValue, 16))  \(candidate.path)")
    }
    guard interactive else { return nil }
    print("Which one? (number, Enter to skip) ", terminator: "")
    fflush(stdout)
    guard let line = readLine(), let number = Int(line.trimmingCharacters(in: .whitespaces)),
          candidates.indices.contains(number - 1) else { return nil }
    return candidates[number - 1]
}

/// The multi-select list of apps and brew packages: type to filter, space to select, Enter to continue.
private func pick(_ candidates: [Candidate], sizes: [String: Int64], dryRun: Bool) -> [Candidate]? {
    var picker = AppPicker(candidates: candidates)
    var top = 0
    while true {
        let (height, width) = Terminal.size()
        let w = max(20, width - 1)
        let shown = picker.visible
        var lines = [
            fit("taydic uninstall  pick what to remove" + (dryRun ? "   [dry-run]" : ""), w),
            fit(picker.filter.isEmpty ? "type to filter" : "filter: \(picker.filter)▏", w),
            String(repeating: "─", count: w),
        ]
        let listHeight = max(1, height - lines.count - 3)
        if picker.cursor < top { top = picker.cursor }
        if picker.cursor >= top + listHeight { top = picker.cursor - listHeight + 1 }
        for index in shown.indices.dropFirst(top).prefix(listHeight) {
            let candidate = shown[index]
            let mark = picker.selected.contains(candidate.path) ? "[x]" : "[ ]"
            let size = rightAligned(Size.format(sizes[candidate.path] ?? 0), 8)
            let line = fit("  \(mark) \(fit(candidate.name, 32))  \(size)  \(candidate.source.rawValue)", w)
            lines.append(index == picker.cursor ? reverseVideo + line + resetStyle : line)
        }
        if shown.isEmpty { lines.append(fit("  (nothing matches \"\(picker.filter)\")", w)) }
        while lines.count < height - 3 { lines.append("") }
        lines.append(String(repeating: "─", count: w))
        lines.append(fit("\(shown.count) of \(candidates.count) · \(picker.selected.count) selected", w))
        lines.append(fit("type to filter · ↑↓ move · space select · enter continue · esc cancel", w))
        Terminal.draw(lines)

        switch Terminal.waitForKey() {
        case .up: picker.move(by: -1)
        case .down: picker.move(by: 1)
        case .pageUp: picker.move(by: -listHeight)
        case .pageDown: picker.move(by: listHeight)
        case .char(" "): picker.toggle()
        case .backspace: picker.backspace()
        case .enter: return picker.chosen
        case .escape, .interrupt: return nil
        case .char(let c) where !c.isWhitespace && !(c.asciiValue.map { $0 < 32 } ?? false): picker.type(c)
        default: break
        }
    }
}

/// Holds sizes measured on several threads at once.
private final class SizeBox: @unchecked Sendable {
    private let lock = NSLock()
    private var sizes: [String: Int64] = [:]

    func set(_ path: String, _ size: Int64) {
        lock.lock()
        sizes[path] = size
        lock.unlock()
    }

    var all: [String: Int64] {
        lock.lock()
        defer { lock.unlock() }
        return sizes
    }
}

private func measure(_ paths: [String]) -> [String: Int64] {
    let box = SizeBox()
    DispatchQueue.concurrentPerform(iterations: paths.count) { index in
        box.set(paths[index], Size.allocated(paths[index]))
    }
    return box.all
}
