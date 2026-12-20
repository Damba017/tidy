import Foundation

/// The Homebrew part of `taydic uninstall`, one package at a time: warn about dependents, ask,
/// `brew uninstall` (brew owns that step), then the leftovers through the safety core, and at the end
/// the download brew keeps in its cache (a cask's, or a formula's bottle), with a question of its own. What
/// brew autoremoves with it (formulae installed as dependencies that nothing needs any more) is named before
/// the question; their exact dotfiles and bottles are offered last, each with a question of their own.
package enum BrewFlow {
    /// True when the package was uninstalled, or would be in a dry run.
    package static func run(
        _ candidate: Candidate,
        dryRun: Bool,
        say: (String) -> Void,
        ask: (String) -> Bool,
        choose: (String) -> Remover.Choice
    ) -> Bool {
        run(candidate, dryRun: dryRun, say: say, ask: ask, home: Paths.home, temp: Paths.userTempFolders,
            toolFolders: Leftovers.macOSToolFolders, others: Leftovers.otherApps(than: candidate.app),
            processes: RunningApps.processPaths(), cellar: Brew.cellar, query: Brew.query, brew: Brew.run,
            remove: { plan in _ = Remover.run(plan, dryRun: dryRun, say: say, ask: ask, choose: choose) })
    }

    /// Same, with brew and the removal passed in. No defaults on purpose: tests must name their fakes.
    static func run(
        _ candidate: Candidate,
        dryRun: Bool,
        say: (String) -> Void,
        ask: (String) -> Bool,
        home: String,
        temp: [String],
        toolFolders: [String],
        others: [App],
        processes: [String],
        cellar: String,
        query: ([String]) -> String,
        brew: ([String]) -> Int32,
        remove: (RemovalPlan) -> Void
    ) -> Bool {
        guard let package = candidate.package else { return false }
        say("\(package.name) is installed via Homebrew (\(package.kind.rawValue)).")
        if package.kind == .formula {
            let users = Brew.lines(query(["uses", "--installed", package.name]))
            if !users.isEmpty {
                say("Warning: \(users.joined(separator: ", ")) \(users.count == 1 ? "depends" : "depend") on \(package.name), "
                    + "so brew will likely refuse to uninstall it.")
            }
        }
        // What brew's autoremove takes along, from brew's own dry run (it removes nothing).
        let wouldGo = Brew.autoremoveNames(query(Brew.dryRunArguments(package)))
        if !wouldGo.isEmpty {
            say("brew \(dryRun ? "would" : "will") also remove what was installed as a dependency and nothing needs any more "
                + "(\(wouldGo.count) \(wouldGo.count == 1 ? "formula" : "formulae")): \(wouldGo.joined(separator: ", ")).")
        }
        // The formulae it really removed: in a dry run what it would remove, otherwise `brew list` before and after.
        var autoremoved = wouldGo.map { ($0 as NSString).lastPathComponent }

        // The helpers inside the cask's app (its updater, say): read now, while brew certainly hasn't removed it.
        let helpers = candidate.app.map(Helpers.inside) ?? []
        var arguments = Brew.uninstallArguments(package, zap: false)
        // Without --zap, what the cask's zap list names is offered below, for the Trash. Read before the
        // uninstall, while brew certainly still has the cask. Nil: brew's answer couldn't be read.
        var zapList: [String]? = []
        let zapQuery = ["info", "--cask", "--json=v2", package.name]
        if dryRun {
            say("--dry-run: would run: brew \(arguments.joined(separator: " "))")
            if package.kind == .cask {
                say("(taydic would also ask whether to use --zap; the answer would default to No.)")
                zapList = Brew.zapPaths(query(zapQuery))
            }
        } else {
            guard ask("Uninstall \(package.name) (via brew)?") else {
                say("Skipped \(package.name); its leftovers stay too.")
                return false
            }
            if package.kind == .cask {
                say("brew can also --zap: it then deletes the files the cask lists as its own (settings, caches)")
                say("right away, NOT via the Trash. Without it, taydic offers those for the Trash below,")
                say("with what it finds itself; what may be another app's too is asked separately.")
                if ask("Use --zap?") {
                    arguments = Brew.uninstallArguments(package, zap: true)
                } else {
                    zapList = Brew.zapPaths(query(zapQuery))
                }
            }
            let before = Brew.lines(query(["list", "--formula"]))
            say("Running: brew \(arguments.joined(separator: " "))")
            let status = brew(arguments)
            guard status == 0 else {
                say("brew uninstall failed (exit \(status)), so the leftovers were left alone.")
                return false
            }
            autoremoved = Brew.removed(before: before, after: Brew.lines(query(["list", "--formula"])), besides: package,
                                       cellar: cellar)
        }

        // Dotfiles of a tool macOS has too (zsh, vim, git, …) are shared with macOS's own one: they stay.
        let dotfiles = Leftovers.dotfiles(for: package.name, home: home)
        let macOSTool = Leftovers.macOSTool(package.name, in: toolFolders)
        let kept = macOSTool == nil ? [] : dotfiles.map(\.path)
        if let macOSTool, !kept.isEmpty {
            say(keptMessage(kept, name: package.name, tool: macOSTool))
        }
        let notSearched = Leftovers.unreadable(Leftovers.locations(home: home, temp: temp))
        if !notSearched.isEmpty {
            say("Not searched, so leftovers in there can't be found:")
            notSearched.forEach { say(Output.folderLine($0.path) + "  (\($0.reason))") }
        }
        if zapList == nil {
            say("Couldn't read \(package.name)'s zap list from brew, so only what taydic finds itself is offered.")
        }
        // The cask's app (and so its bundle ID) came from before the uninstall, so it still counts.
        let own = Leftovers.merge(
            (macOSTool == nil ? dotfiles : [])
                + Leftovers.find(bundleID: candidate.app?.bundleID, names: candidate.names, home: home, temp: temp, others: others)
                + Leftovers.dotfileMatches(names: candidate.names, home: home, toolFolders: toolFolders, others: others)
                + Leftovers.inMakersFolder(bundleID: candidate.app?.bundleID, names: candidate.names, home: home, others: others))
        // What the zap list adds: only what taydic's own search didn't find.
        let found = Set(own.map { Paths.normalize($0.path) })
        let fromZap = ZapList.leftovers(zapList ?? [], bundleID: candidate.app?.bundleID, names: candidate.names,
                                        app: candidate.app?.path, home: home, others: others)
            .filter { !found.contains($0.path) }
        // What the files of the app's helpers add, after the rest: what's found already keeps its label.
        let helperFiles = candidate.app.map {
            Helpers.files(helpers, of: $0, home: home, temp: temp, others: others, processes: processes)
        } ?? Helpers.Files()
        helperFiles.kept.forEach(say)
        let all = helperFiles.added(to: Leftovers.merge(own + fromZap))
        var leftovers = all.leftovers
        // A program of that name still running (a formula's server, say) uses its temp files: they stay.
        let inTemp = leftovers.filter { leftover in temp.contains { leftover.path.hasPrefix($0 + "/") } }
        if let running = processes.first(where: { ($0 as NSString).lastPathComponent.lowercased() == package.name.lowercased() }),
           !inTemp.isEmpty {
            say("Kept \(inTemp.map(\.path).map(Paths.display).joined(separator: ", ")): \(package.name) is still running (\(running)).")
            leftovers.removeAll { leftover in inTemp.contains { $0.path == leftover.path } }
        }
        if leftovers.isEmpty {
            say("No \(kept.isEmpty ? "" : "other ")leftovers found for \(package.name).")
        } else {
            say("")
            say("Leftovers of \(package.name):")
            let fuzzy = leftovers.filter { $0.match == .fuzzy }.map(\.path)
            let unsure = leftovers.filter { $0.match == .zap }.map(\.path)
            let dotfiles = leftovers.filter { $0.match == .dotfile }.map(\.path)
            let notes = Dictionary(fromZap.map { ($0.path, "from the cask's zap list") }, uniquingKeysWith: { first, _ in first })
            remove(RemovalPlan(paths: leftovers.map(\.path),
                               doubtful: [unsure.isEmpty ? .fuzzy(fuzzy) : .uncertain(fuzzy: fuzzy, zap: unsure), .dotfiles(dotfiles),
                                          .helpers(all.notes)],
                               notes: notes, home: home))
        }
        offerDownload(of: package.name, kinds: [package.kind], home: home, say: say, remove: remove)
        offerAutoremoved(autoremoved, with: package.name, dryRun: dryRun, home: home, toolFolders: toolFolders,
                         say: say, remove: remove)
        return true
    }

    /// "Kept ~/.zshrc: macOS's own zsh (/bin/zsh) uses it too."
    static func keptMessage(_ kept: [String], name: String, tool: String) -> String {
        "Kept \(kept.map(Paths.display).joined(separator: ", ")): macOS's own \(name) (\(tool)) uses \(kept.count == 1 ? "it" : "them") too."
    }

    /// What's left of the formulae brew autoremoved with `package` (`names`), after its own leftovers and download:
    /// first the exact dotfiles of all of them (`Leftovers.dotfiles`, nothing fuzzy, no ~/Library) in one block,
    /// asked separately, then all their bottles with a y/N of their own. Dotfiles of a tool macOS has too stay.
    static func offerAutoremoved(_ names: [String], with package: String, dryRun: Bool, home: String, toolFolders: [String],
                                 say: (String) -> Void, remove: (RemovalPlan) -> Void) {
        guard !names.isEmpty else { return }
        let what = "the dependencies brew \(dryRun ? "would remove" : "removed") with \(package)"
        var dotfiles: [String] = []
        for name in names {
            let found = Leftovers.dotfiles(for: name, home: home).map(\.path)
            if let tool = Leftovers.macOSTool(name, in: toolFolders) {
                if !found.isEmpty { say(keptMessage(found, name: name, tool: tool)) }
            } else {
                dotfiles += found
            }
        }
        if !dotfiles.isEmpty {
            say("")
            say("Dotfiles of \(what):")
            remove(RemovalPlan(paths: dotfiles, doubtful: [.autoremoved(dotfiles)], home: home))
        }
        let bottles = names.flatMap { BrewDownload.formula($0, home: home) }
        if !bottles.isEmpty {
            say("")
            say("Homebrew's downloads of \(what), asked separately (brew keeps them in its cache after the uninstall):")
            remove(RemovalPlan(paths: bottles, home: home))
        }
    }

    /// The download brew keeps in its cache (see `BrewDownload`) of the cask or formula (`kinds`) called `name`,
    /// if any: at the end, after the uninstall and its leftovers, through the safety core with a y/N of its own.
    /// Shared with `leftovers`, which passes both kinds: they then come in one plan.
    package static func offerDownload(of name: String, kinds: [BrewPackage.Kind], home: String, say: (String) -> Void,
                                     remove: (RemovalPlan) -> Void) {
        let download = kinds.flatMap { $0 == .cask ? BrewDownload.cask(name, home: home) : BrewDownload.formula(name, home: home) }
        guard !download.isEmpty else { return }
        say("")
        say("Homebrew's download of \(name), asked separately (brew keeps it in its cache after the uninstall):")
        remove(RemovalPlan(paths: download, home: home))
    }
}
