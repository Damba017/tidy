import Foundation

public struct BrewPackage: Sendable, Equatable {
    public enum Kind: String, Sendable {
        case formula, cask
    }

    public let name: String
    public let kind: Kind
    /// Casks only: the .app bundles it installs, by folder name (e.g. "Discord.app").
    public internal(set) var apps: [String]
    /// Casks only: the names it went by before brew renamed it; its folder in the Caskroom may still have one.
    var oldNames: [String] = []
    /// Casks only: the full paths brew says its apps are at (`--appdir` included).
    var appPaths: [String] = []
    /// Casks only: what else it puts in place or deletes when it's uninstalled, as brew gives it (`~` and
    /// wildcards still in it): a suite's folder, an `artifact`, its uninstall stanza's `delete` and `trash`.
    var places: [String] = []
    /// Casks only: the .pkg receipts of its uninstall stanza, as the patterns brew passes to pkgutil.
    var receipts: [String] = []
    /// Casks only: it installs with a .pkg, an installer or a suite, so `apps` may not name every app it installs.
    var hasInstaller = false
}

/// What Homebrew has installed, and what its answer didn't say.
struct BrewInventory: Sendable {
    var packages: [BrewPackage] = []
    /// Why brew's answer about its casks is missing or incomplete, or nil: an app may then be a cask's without
    /// taydic knowing it.
    var casksProblem: String?
    /// The same for its formulae.
    var formulaeProblem: String?

    /// A whole sentence, or nil when brew answered everything.
    var problem: String? {
        var seen = Set<String>()
        let problems = [casksProblem, formulaeProblem].compactMap { $0 }.filter { seen.insert($0).inserted }
        return problems.isEmpty ? nil : problems.joined(separator: " ")
    }
}

/// Read-only Homebrew queries, plus running `brew uninstall` once the user said yes.
public enum Brew {
    static let executable = "/opt/homebrew/bin/brew"

    /// Whether there is a brew at all. One that's there but can't be run counts: it then fails to answer, which
    /// is something else than a Mac without Homebrew.
    public static var isInstalled: Bool { isThere(executable) }

    static func isThere(_ executable: String) -> Bool {
        var st = stat()
        return lstat(executable, &st) == 0 || (errno != ENOENT && errno != ENOTDIR)
    }

    /// Where brew keeps its casks, one folder per cask.
    static let caskroom = "/opt/homebrew/Caskroom"

    /// What brew has installed, and what it didn't tell. Nothing, and no problem, without Homebrew.
    static func inventory() -> BrewInventory {
        isInstalled ? inventory(query: answer, caskroom: caskFolders(in: caskroom)) : BrewInventory()
    }

    /// Same, with brew's answers passed in: `query` gives nil when the command failed. brew skips a cask it can't
    /// load without a word and still exits 0 (`Caskroom.casks` in Homebrew's caskroom.rb), so its answer is also
    /// held against `caskroom`: the folders of its casks, nil when those couldn't be read.
    static func inventory(query: ([String]) -> String?, caskroom: [String]?) -> BrewInventory {
        var inventory = BrewInventory()
        let formulae = query(["list", "--formula"])
        if formulae == nil { inventory.formulaeProblem = "Homebrew didn't answer (brew list --formula failed)." }
        let listed = query(["list", "--cask"]).map(lines)
        let info = query(["info", "--cask", "--json=v2", "--installed"])
        let read = info.flatMap(readCasks)
        let casks = Dictionary((read?.casks ?? []).map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first })

        // When only the list is missing, what brew told about its casks still counts.
        let names = listed ?? casks.keys.sorted()
        inventory.packages = lines(formulae ?? "").map { BrewPackage(name: $0, kind: .formula, apps: []) }
            + names.map { casks[$0] ?? BrewPackage(name: $0, kind: .cask, apps: []) }

        let known = Set(casks.values.flatMap { [$0.name] + $0.oldNames })
        let untold = Set((listed ?? []) + (caskroom ?? [])).subtracting(known).sorted()
        if listed == nil {
            inventory.casksProblem = "Homebrew didn't answer (brew list --cask failed)."
        } else if info == nil {
            inventory.casksProblem = "Homebrew didn't answer (brew info --cask failed)."
        } else if read == nil {
            inventory.casksProblem = "Homebrew's answer couldn't be read (brew info --cask)."
        } else if caskroom == nil {
            inventory.casksProblem = "Homebrew's casks couldn't be checked (\(Self.caskroom) can't be read)."
        } else if !untold.isEmpty {
            inventory.casksProblem = "Homebrew's answer is incomplete: it says nothing about the "
                + "\(untold.count == 1 ? "cask" : "casks") \(untold.joined(separator: ", ")) (in \(Self.caskroom))."
        } else if read?.complete == false {
            inventory.casksProblem = "Homebrew's answer is incomplete: part of brew info --cask couldn't be read."
        }
        return inventory
    }

    /// The names of the folders in the Caskroom, as brew looks at them (no symlinks): [] when there's no
    /// Caskroom, nil when it can't be read.
    static func caskFolders(in caskroom: String) -> [String]? {
        guard isThere(caskroom) else { return [] }
        return (try? FileManager.default.contentsOfDirectory(atPath: caskroom))?
            .filter { !$0.hasPrefix(".") && AppFinder.isRealFolder(caskroom + "/" + $0) }.sorted()
    }

    /// Casks and what they install, from `brew info --cask --json=v2`.
    static func parseCasks(_ json: String) -> [BrewPackage] { readCasks(json)?.casks ?? [] }

    /// Same; nil when the answer can't be read at all, and not `complete` when one of its casks can't.
    static func readCasks(_ json: String) -> (casks: [BrewPackage], complete: Bool)? {
        guard let root = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any],
              let entries = root["casks"] as? [Any] else { return nil }
        let casks = entries.compactMap { ($0 as? [String: Any]).flatMap(cask) }
        return (casks, casks.count == entries.count)
    }

    private static func cask(_ json: [String: Any]) -> BrewPackage? {
        guard let token = json["token"] as? String, let artifacts = json["artifacts"] as? [[String: Any]] else { return nil }
        func strings(_ value: Any?) -> [String] {
            (value as? String).map { [$0] } ?? (value as? [Any])?.compactMap { $0 as? String } ?? []
        }
        var apps: [String] = []
        var package = BrewPackage(name: token, kind: .cask, apps: [])
        package.oldNames = strings(json["old_tokens"])
        for artifact in artifacts {
            let target = artifact["target"] as? String
            if artifact["suite"] != nil || artifact["artifact"] != nil { package.places += [target].compactMap { $0 } }
            if artifact["pkg"] != nil || artifact["installer"] != nil || artifact["suite"] != nil { package.hasInstaller = true }
            for stanza in artifact["uninstall"] as? [[String: Any]] ?? [] {
                package.places += strings(stanza["delete"]) + strings(stanza["trash"])
                package.receipts += strings(stanza["pkgutil"])
            }
            guard let entries = artifact["app"] as? [Any] else { continue }
            // {"app": ["Discord.app"], "target": "/Applications/Discord.app"}: the target wins.
            if let target {
                apps.append((target as NSString).lastPathComponent)
                if target.hasPrefix("/") { package.appPaths.append(target) }
                continue
            }
            for entry in entries {
                if let name = entry as? String { apps.append((name as NSString).lastPathComponent) }
                if let options = entry as? [String: Any], let target = options["target"] as? String {
                    apps.append((target as NSString).lastPathComponent)
                }
            }
        }
        package.apps = Array(Set(apps)).sorted()
        return package
    }

    /// The paths a cask's zap stanza trashes or deletes, as brew gives them (`~` and wildcards still in them), from
    /// `brew info --cask --json=v2 <cask>`: [] when it has none, nil when that answer can't be read. Its `rmdir`
    /// (empty folders), `launchctl`, `pkgutil`, `quit`, `script` and the like are left out.
    static func zapPaths(_ json: String) -> [String]? {
        guard let root = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any],
              let cask = (root["casks"] as? [[String: Any]])?.first else { return nil }
        var paths: [String] = []
        for artifact in cask["artifacts"] as? [[String: Any]] ?? [] {
            // {"zap": [{"trash": ["~/Library/Caches/Zen", …], "rmdir": "~/Library/Caches/Mozilla"}]}
            for stanza in artifact["zap"] as? [[String: Any]] ?? [] {
                for key in ["trash", "delete"] {
                    if let one = stanza[key] as? String { paths.append(one) }
                    paths += stanza[key] as? [String] ?? []
                }
            }
        }
        return paths
    }

    /// Where brew keeps the package itself.
    package static func location(of package: BrewPackage) -> String {
        "/opt/homebrew/" + (package.kind == .formula ? "Cellar/" : "Caskroom/") + package.name
    }

    /// Where brew keeps the formulae, one folder per formula.
    static let cellar = "/opt/homebrew/Cellar"

    /// `brew uninstall` arguments; casks get `--cask`, and `--zap` only when asked for.
    static func uninstallArguments(_ package: BrewPackage, zap: Bool) -> [String] {
        ["uninstall"] + (zap ? ["--zap"] : []) + (package.kind == .cask ? ["--cask"] : []) + [package.name]
    }

    /// `brew uninstall --dry-run` arguments: brew prints what it would uninstall and autoremove, and removes
    /// nothing. It does leave empty lock files in its own var/homebrew/locks, like its other commands (seen
    /// 2026-12-18 with ffmpeg; his OK: that's brew's housekeeping).
    static func dryRunArguments(_ package: BrewPackage) -> [String] {
        ["uninstall", "--dry-run"] + (package.kind == .cask ? ["--cask"] : []) + [package.name]
    }

    /// The formulae brew's dry run says it would autoremove: the lines under its "==> Would autoremove 11 unneeded
    /// formulae:" (`Cleanup.autoremove` in Homebrew's cleanup.rb), one name each, as brew gives them (a tap's
    /// formula with its tap, `user/tap/name`), up to the first line that isn't a formula's name. [] without that line.
    static func autoremoveNames(_ output: String) -> [String] {
        var names: [String] = []
        var inList = false
        for line in output.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = line.trimmingCharacters(in: .whitespaces)
            if inList {
                guard isFormulaName(line) else { break }
                names.append(line)
            } else if line.contains("Would autoremove ") && line.contains(" unneeded formula") {
                inList = true
            }
        }
        return names
    }

    /// Letters, digits and `@._+-`, with `/` between a tap and its formula: `python@3.14`, `user/tap/name`.
    static func isFormulaName(_ text: String) -> Bool {
        !text.isEmpty && !text.hasPrefix("/") && !text.hasSuffix("/") && !text.contains("//")
            && text.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "@._+-/".contains($0)) }
    }

    /// The formulae a `brew uninstall` removed besides the package itself (brew's autoremove): in `brew list
    /// --formula` before (`before`), not after (`after`), and without a folder in `cellar` any more, so a list
    /// brew couldn't give afterwards never makes a formula that's still there look removed.
    static func removed(before: [String], after: [String], besides package: BrewPackage, cellar: String) -> [String] {
        let still = Set(after)
        return before.filter { name in
            !still.contains(name) && !(package.kind == .formula && name == package.name)
                && isFormulaName(name) && !name.contains("/") && !Paths.exists(cellar + "/" + name)
        }
    }

    /// Runs a read-only brew query and returns what it printed, whatever its exit status. No auto-update.
    static func query(_ arguments: [String]) -> String { output(of: brewProcess(arguments)).text }

    /// Same, but nil when brew couldn't be run or says it failed.
    static func answer(_ arguments: [String]) -> String? { answer(of: brewProcess(arguments)) }

    static func answer(of process: Process) -> String? {
        let (status, text) = output(of: process)
        return status == 0 ? text : nil
    }

    /// What `process` printed and its exit status, -1 when it couldn't start.
    static func output(of process: Process) -> (status: Int32, text: String) {
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return (-1, "") }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        // A signal's number is no exit status: brew that was killed didn't answer.
        let status = process.terminationReason == .exit ? process.terminationStatus : 128 + process.terminationStatus
        return (status, String(decoding: data, as: UTF8.self))
    }

    /// Runs brew in the user's terminal (its output shows, and it can ask for a password) and returns
    /// the exit status. No auto-update.
    package static func run(_ arguments: [String]) -> Int32 {
        Spawn.run(executable, arguments, environment: noAutoUpdate)
    }

    /// For every brew that taydic starts: `brewProcess` (the queries) and `run`.
    static let noAutoUpdate = ["HOMEBREW_NO_AUTO_UPDATE": "1"]

    static func brewProcess(_ arguments: [String]) -> Process {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.environment = ProcessInfo.processInfo.environment.merging(noAutoUpdate) { $1 }
        return process
    }

    static func lines(_ text: String) -> [String] {
        text.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }
}
