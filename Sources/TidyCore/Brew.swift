import Foundation

public struct BrewPackage: Sendable, Equatable {
    public enum Kind: String, Sendable {
        case formula, cask
    }

    public let name: String
    public let kind: Kind
    /// Casks only: the .app bundles it installs, by folder name (e.g. "Discord.app").
    public let apps: [String]
}

/// Read-only Homebrew queries, plus running `brew uninstall` once the user said yes.
public enum Brew {
    public static let executable = "/opt/homebrew/bin/brew"

    public static var isInstalled: Bool {
        FileManager.default.isExecutableFile(atPath: executable)
    }

    public static func installed() -> [BrewPackage] {
        installed(query: query)
    }

    static func installed(query: ([String]) -> String) -> [BrewPackage] {
        let formulae = lines(query(["list", "--formula"])).map { BrewPackage(name: $0, kind: .formula, apps: []) }
        let caskApps = Dictionary(parseCasks(query(["info", "--cask", "--json=v2", "--installed"])).map { ($0.name, $0) },
                                  uniquingKeysWith: { first, _ in first })
        let casks = lines(query(["list", "--cask"])).map { caskApps[$0] ?? BrewPackage(name: $0, kind: .cask, apps: []) }
        return formulae + casks
    }

    /// Casks and their .app artifacts from `brew info --cask --json=v2`.
    static func parseCasks(_ json: String) -> [BrewPackage] {
        guard let root = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any],
              let casks = root["casks"] as? [[String: Any]] else { return [] }
        return casks.compactMap { cask in
            guard let token = cask["token"] as? String else { return nil }
            var apps: [String] = []
            for artifact in cask["artifacts"] as? [[String: Any]] ?? [] {
                guard let entries = artifact["app"] as? [Any] else { continue }
                // {"app": ["Discord.app"], "target": "/Applications/Discord.app"}: the target wins.
                if let target = artifact["target"] as? String {
                    apps.append((target as NSString).lastPathComponent)
                    continue
                }
                for entry in entries {
                    if let name = entry as? String { apps.append((name as NSString).lastPathComponent) }
                    if let options = entry as? [String: Any], let target = options["target"] as? String {
                        apps.append((target as NSString).lastPathComponent)
                    }
                }
            }
            return BrewPackage(name: token, kind: .cask, apps: Array(Set(apps)).sorted())
        }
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
    public static func location(of package: BrewPackage) -> String {
        "/opt/homebrew/" + (package.kind == .formula ? "Cellar/" : "Caskroom/") + package.name
    }

    /// Where brew keeps the formulae, one folder per formula.
    public static let cellar = "/opt/homebrew/Cellar"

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

    /// Runs a read-only brew query and returns what it printed. No auto-update.
    static func query(_ arguments: [String]) -> String {
        let process = brewProcess(arguments)
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return "" }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }

    /// Runs brew in the user's terminal (its output shows, and it can ask for a password) and returns
    /// the exit status. No auto-update.
    public static func run(_ arguments: [String]) -> Int32 {
        Spawn.run(executable, arguments, environment: noAutoUpdate)
    }

    private static let noAutoUpdate = ["HOMEBREW_NO_AUTO_UPDATE": "1"]

    private static func brewProcess(_ arguments: [String]) -> Process {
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
