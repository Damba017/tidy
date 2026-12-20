import Foundation
import TidyCore

/// `taydic junk [category]`: find junk, review it grouped per category, then the safety core.
/// Orphans are asked about separately (all / one by one / none).
func runJunk(category: JunkCategory?, options: JunkOptions, dryRun: Bool) -> Int32 {
    let interactive = isatty(STDIN_FILENO) == 1 && isatty(STDOUT_FILENO) == 1
    let categories = category.map { Set([$0]) } ?? Set(JunkCategory.allCases)
    let walks = categories.contains(.large) || categories.contains(.dev)
    print("Looking for junk" + (walks ? " (this reads your home folder, except ~/Library)…" : "…"))
    let found = Junk.find(categories, options: options)

    if let problem = found.brewProblem {
        show("Careful: \(problem) So no orphan is called \"high confidence\": one may be of something brew installed.")
    }
    print("Measuring \(found.items.count) items…")
    let junk = JunkList(found, options: options)
    let list = ReviewList(groups: junk.groups)
    guard !list.groups.isEmpty else {
        print("No junk found.")
        return 0
    }

    let note = junk.largeLeftOut > 0
        ? "…and \(junk.largeLeftOut) more large files not shown, biggest first. Use --min-size to narrow it down."
        : nil
    let selected: [String]
    if interactive {
        Terminal.start()
        let result = review(list, title: "junk", dryRun: dryRun, note: note)
        Terminal.stop()
        guard let result else {
            print("Cancelled; nothing was changed.")
            return 0
        }
        selected = result
    } else {
        printPlain(list)
        if let note { print(note) }
        selected = list.selectedPaths
    }
    showPrivacyNotes(protected: junk.privacyProtected)
    guard !selected.isEmpty else {
        print("Nothing selected; nothing was changed.")
        return 0
    }

    show("")
    let result = Remover.run(junk.plan(for: selected), dryRun: dryRun, say: show, ask: ask, choose: choose)
    return result.failed > 0 ? 1 : 0
}
