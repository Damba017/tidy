import Foundation
import Testing
@testable import TidyCore

// scripts/snap.sh, the read-only test lab of phase 11 (docs/plan.md). Every run here has
// SNAP_TEST_DIR set to a fixture in /tmp/tidy-test/, so the script only lists and writes in there.
// The one exception to "no test reaches launchctl or brew" (Damba, 2026-12-12): the script runs
// its read-only queries (launchctl list, pkgutil --pkgs, systemextensionsctl list) for real. Homebrew is
// never run (dropped 2026-12-12).

private let scriptPath = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .appendingPathComponent("scripts/snap.sh").path

/// Runs the script the way its first line does (`/bin/bash -p`), with SNAP_TEST_DIR = `testDir`
/// (never without it), and a locale that would sort differently, so the script has to set its own.
private func snap(_ arguments: [String], testDir: String, environment extra: [String: String] = [:]) throws -> (status: Int32, output: String) {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/bin/bash")
    process.arguments = ["-p", scriptPath] + arguments
    var environment = ProcessInfo.processInfo.environment
    environment["LC_ALL"] = nil
    environment["LANG"] = "en_US.UTF-8"
    environment.merge(extra) { $1 }
    environment["SNAP_TEST_DIR"] = testDir
    process.environment = environment
    process.standardInput = FileHandle.nullDevice
    let pipe = Pipe()
    process.standardOutput = pipe
    process.standardError = pipe
    try process.run()
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    return (process.terminationStatus, String(decoding: data, as: UTF8.self))
}

private func lines(_ path: String) throws -> [String] {
    try String(contentsOfFile: path, encoding: .utf8).split(separator: "\n").map(String.init)
}

private func exists(_ path: String) -> Bool { FileManager.default.fileExists(atPath: path) }

private func setModified(_ path: String, _ date: Date) throws {
    try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: path)
}

/// Sets a symlink's own modification time, not that of what it points to.
private func setLinkModified(_ path: String, _ date: Date) {
    let time = timeval(tv_sec: Int(date.timeIntervalSince1970), tv_usec: 0)
    var times = [time, time]
    #expect(lutimes(path, &times) == 0)
}

private func mode(_ path: String) throws -> Int? {
    try FileManager.default.attributesOfItem(atPath: path)[.posixPermissions] as? Int
}

@Test func snapListsEveryPathAndWhatChangedSinceBefore() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let home = fx.home
    try setModified(try fx.file("home/Library/Preferences/old.plist"), Date(timeIntervalSince1970: 1_600_000_000))
    try fx.file("home/.zprofile")
    for name in ["Zeta", "alpha", ".dot", "-dash"] { try fx.file("home/" + name) }  // C order: - . Z a
    try fx.file("sys/Applications/Old.app/Contents/Info.plist")
    try fx.file("sys/private/var/folders/xx/yyy/T/tmpfile")
    // Never listed: the Trash, cloud folders, Desktop and Documents.
    let skipped = [".Trash", "Library/Mobile Documents", "Library/CloudStorage", "Desktop", "Documents"]
    for folder in skipped { try fx.file("home/" + folder + "/inside") }
    // A link to a folder outside the roots: listed as the link, never followed.
    try fx.file("outside/secret")
    try FileManager.default.createSymbolicLink(atPath: home + "/link", withDestinationPath: fx.root + "/outside")

    let first = try snap(["before", "zen"], testDir: fx.root)
    #expect(first.status == 0, "\(first.output)")
    let before = fx.root + "/lab/zen/before"
    let files = try lines(before + "/files.txt")
    #expect(files == files.sorted { $0.utf8.lexicographicallyPrecedes($1.utf8) })
    #expect(files.contains(home))
    #expect(files.contains(home + "/Library/Preferences/old.plist"))
    #expect(files.contains(home + "/.zprofile"))
    #expect(files.contains(fx.root + "/sys/Applications/Old.app/Contents/Info.plist"))
    #expect(files.contains(fx.root + "/sys/private/var/folders/xx/yyy/T/tmpfile"))
    #expect(files.contains(home + "/link"))
    #expect(!files.contains { $0.hasPrefix(home + "/link/") || $0.hasPrefix(fx.root + "/outside") })
    for folder in skipped {
        let path = home + "/" + folder
        #expect(!files.contains { $0 == path || $0.hasPrefix(path + "/") }, "\(folder)")
    }
    #expect(!files.contains { $0.hasPrefix(fx.root + "/lab") })  // its own output isn't a root
    let names = try FileManager.default.contentsOfDirectory(atPath: before).sorted()
    #expect(names == ["errors.txt", "files.txt", "launchd.txt", "marker", "pkgs.txt", "summary.txt", "sysext.txt"])
    #expect(!exists(before + "/changed.txt"))
    #expect(try lines(before + "/errors.txt").contains("not found: " + fx.root + "/sys/Users/Shared"))
    #expect(first.output.contains(" s  ~\n"))  // the home folder is shown as ~
    // Its folders and files are for him only (they hold the names of all his files).
    for folder in [fx.root + "/lab", fx.root + "/lab/zen", before] {
        #expect(try mode(folder) == 0o700, "\(folder)")
    }
    #expect(try mode(before + "/files.txt") == 0o600)
    // The summary counts the lines of each list.
    let pkgs = try lines(before + "/pkgs.txt")
    let counted = try lines(before + "/summary.txt").first { $0.hasPrefix("  pkgs.txt ") }
        .flatMap { $0.split(separator: " ").dropFirst().first }.flatMap { Int($0) }
    #expect(counted == pkgs.count)
    // The marker comes after the listing: what changed while 'before' ran doesn't count as changed.
    let modified = { (path: String) in
        try FileManager.default.attributesOfItem(atPath: path)[.modificationDate] as? Date
    }
    #expect(try modified(before + "/marker")! > modified(before + "/files.txt")!)

    // The app arrives, an existing file changes, an existing link is made again, and an
    // existing folder changes (something inside it came or went).
    try fx.file("home/Library/Application Support/Zen/profile.db")
    try fx.file("sys/Applications/Zen.app/Contents/Info.plist")
    let later = Date().addingTimeInterval(120)
    try setModified(home + "/.zprofile", later)
    setLinkModified(home + "/link", later)
    try setModified(home + "/Library/Preferences", later)
    let second = try snap(["after", "zen"], testDir: fx.root)
    #expect(second.status == 0, "\(second.output)")
    let after = fx.root + "/lab/zen/after"
    let afterFiles = try lines(after + "/files.txt")
    #expect(afterFiles.contains(home + "/Library/Application Support/Zen/profile.db"))
    #expect(afterFiles.contains(fx.root + "/sys/Applications/Zen.app/Contents/Info.plist"))
    let changed = try lines(after + "/changed.txt")
    #expect(changed.contains(home + "/.zprofile"))
    #expect(changed.contains(home + "/link"))                   // links stay
    #expect(!changed.contains(home + "/Library/Preferences"))   // folders don't
    #expect(try changed.allSatisfy {
        try FileManager.default.attributesOfItem(atPath: $0)[.type] as? FileAttributeType != .typeDirectory
    })
    #expect(!changed.contains(home + "/Library/Preferences/old.plist"))
    #expect(!changed.contains { $0.contains("Zen") })  // new, not changed
    #expect(!exists(after + "/marker"))

    // The same step again: refused, and nothing in it changes.
    let filesBefore = try Data(contentsOf: URL(fileURLWithPath: after + "/files.txt"))
    let namesBefore = try FileManager.default.contentsOfDirectory(atPath: after).sorted()
    let again = try snap(["after", "zen"], testDir: fx.root)
    #expect(again.status == 1)
    #expect(again.output.contains("already exists, so nothing was done: pick a new label"))
    #expect(!again.output.contains("did not finish"))
    #expect(try Data(contentsOf: URL(fileURLWithPath: after + "/files.txt")) == filesBefore)
    #expect(try FileManager.default.contentsOfDirectory(atPath: after).sorted() == namesBefore)

    // Uninstalled: gone no longer lists it.
    try FileManager.default.removeItem(atPath: fx.root + "/sys/Applications/Zen.app")
    let third = try snap(["gone", "zen"], testDir: fx.root)
    #expect(third.status == 0, "\(third.output)")
    let goneFiles = try lines(fx.root + "/lab/zen/gone/files.txt")
    #expect(!goneFiles.contains { $0.contains("Zen.app") })
    #expect(goneFiles.contains(home + "/Library/Preferences/old.plist"))
}

@Test func snapRefusesBadArgumentsAndWritesNothing() throws {
    let bad: [[String]] = [
        [], ["before"], ["before", "zen", "extra"], ["report", "zen"], ["BEFORE", "zen"],
        ["before", "Zen"], ["before", "../x"], ["before", "a/b"], ["before", ""], ["before", "a b"],
        ["before", "zen*"], ["before", "zén"], ["before", String(repeating: "a", count: 41)],
    ]
    for arguments in bad {
        let fx = try Fixture()
        defer { fx.remove() }
        let run = try snap(arguments, testDir: fx.root)
        #expect(run.status == 2, "\(arguments)")
        #expect(run.output.contains("usage:"), "\(arguments)")
        #expect(!exists(fx.root + "/lab"), "\(arguments)")
    }
}

@Test func snapNeedsAFinishedBefore() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    for step in ["after", "gone"] {
        let run = try snap([step, "zen"], testDir: fx.root)
        #expect(run.status == 1)
        #expect(run.output.contains("no finished \"before\""))
    }
    #expect(!exists(fx.root + "/lab"))

    // An interrupted before (no summary.txt) doesn't count, nor one without its marker.
    try fx.folder("lab/zen/before")
    #expect(try snap(["after", "zen"], testDir: fx.root).status == 1)
    try fx.file("lab/other/before/summary.txt")
    try fx.file("lab/other/before/files.txt")
    let run = try snap(["after", "other"], testDir: fx.root)
    #expect(run.status == 1)
    #expect(run.output.contains("no finished \"before\""))
    #expect(!exists(fx.root + "/lab/zen/after"))
    #expect(!exists(fx.root + "/lab/other/after"))
}

@Test func snapStopsAtAnUnfinishedStepAndLeavesItAlone() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    #expect(try snap(["before", "zen"], testDir: fx.root).status == 0)

    // An 'after' that was interrupted (Ctrl-C, crash): its folder is there, without summary.txt.
    let after = try fx.folder("lab/zen/after")
    try fx.file("lab/zen/after/files.txt", bytes: 5)
    let names = try FileManager.default.contentsOfDirectory(atPath: after).sorted()
    let data = try Data(contentsOf: URL(fileURLWithPath: after + "/files.txt"))
    let run = try snap(["after", "zen"], testDir: fx.root)
    #expect(run.status == 1)
    #expect(run.output.contains(after + " is from a run that did not finish (no summary.txt)"))
    #expect(run.output.contains("Remove that folder yourself, then run this step again."))
    #expect(!run.output.contains("pick a new label"))
    #expect(try FileManager.default.contentsOfDirectory(atPath: after).sorted() == names)
    #expect(try Data(contentsOf: URL(fileURLWithPath: after + "/files.txt")) == data)

    // The same for an interrupted 'before'.
    let other = try fx.folder("lab/other/before")
    let second = try snap(["before", "other"], testDir: fx.root)
    #expect(second.status == 1)
    #expect(second.output.contains("did not finish"))
    #expect(try FileManager.default.contentsOfDirectory(atPath: other).isEmpty)
}

@Test func snapOnlyWritesInsideTidyTestAndNeverThroughALink() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    // Outside /tmp/tidy-test, or odd forms of a path (/ at the end, . or .. parts, //, a backslash).
    try fx.folder("b\\x/home")
    for dir in ["/tmp/tidy-test-elsewhere/x", "/tmp/tidy-test/../tidy-test-x", "/tmp/tidy-test/", "/tmp/tidy-test",
                "tmp/tidy-test/x", fx.root + "/", fx.root + "/.", fx.root + "/./b", fx.root + "//b", fx.root + "/b\\x"] {
        let run = try snap(["before", "zen"], testDir: dir)
        #expect(run.status == 1, "\(dir)")
    }
    #expect(try FileManager.default.contentsOfDirectory(atPath: fx.root).sorted() == ["b\\x", "home", "trash"])

    // A link is followed to its real place, which must still be in /tmp/tidy-test. This one points
    // to an empty folder of macOS that nobody can write in, so even a broken check writes nothing.
    try FileManager.default.createSymbolicLink(atPath: fx.root + "/to-outside", withDestinationPath: "/private/var/empty")
    let outside = try snap(["before", "zen"], testDir: fx.root + "/to-outside")
    #expect(outside.status == 1)
    #expect(outside.output.contains("must be inside /tmp/tidy-test/"))

    // Its output folder is a link: stopped, nothing written where it points.
    try fx.folder("elsewhere")
    try FileManager.default.createSymbolicLink(atPath: fx.root + "/lab", withDestinationPath: fx.root + "/elsewhere")
    let run = try snap(["before", "zen"], testDir: fx.root)
    #expect(run.status == 1)
    #expect(run.output.contains("or it is a link"))
    #expect(try FileManager.default.contentsOfDirectory(atPath: fx.root + "/elsewhere").isEmpty)
}

@Test func snapOnlyRunsTheToolsOfMacOS() throws {
    // A look-alike find earlier in PATH, an exported function named find, and a BASH_ENV file:
    // each would leave a mark in the fixture if it ran. The script pins PATH, and bash -p ignores
    // the other two.
    let fx = try Fixture()
    defer { fx.remove() }
    try fx.file("home/Library/file")
    let mark = fx.root + "/look-alike-ran"
    let fake = try fx.file("fakebin/find")
    try "#!/bin/sh\nprintf x >> '\(mark)'\n".write(toFile: fake, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fake)
    let bashEnv = try fx.file("bash-env")
    try "printf x >> '\(mark)'\n".write(toFile: bashEnv, atomically: true, encoding: .utf8)

    let run = try snap(["before", "zen"], testDir: fx.root, environment: [
        "PATH": fx.root + "/fakebin:/usr/bin:/bin:/usr/sbin:/sbin",
        "BASH_FUNC_find%%": "() { printf x >> '\(mark)'; }",
        "BASH_ENV": bashEnv,
    ])
    #expect(run.status == 0, "\(run.output)")
    #expect(!exists(mark))
    #expect(try lines(fx.root + "/lab/zen/before/files.txt").contains(fx.home + "/Library/file"))
}

@Test func snapCarriesOnPastUnreadableFolders() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let locked = try fx.folder("home/Library/Locked")
    try fx.file("home/Library/Locked/hidden")
    try fx.file("home/Library/Later/visible")
    try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: locked)
    defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked) }

    let run = try snap(["before", "zen"], testDir: fx.root)
    #expect(run.status == 0, "\(run.output)")
    let before = fx.root + "/lab/zen/before"
    let files = try lines(before + "/files.txt")
    #expect(files.contains(locked))
    #expect(!files.contains(locked + "/hidden"))
    #expect(files.contains(fx.home + "/Library/Later/visible"))
    #expect(try lines(before + "/errors.txt").contains { $0.contains(locked) && $0.contains("Permission denied") })
}

/// The hard rules of docs/plan.md that can be read from the script's text: the programs it may
/// run (an allowlist, checked against what exists on this Mac), the exact form of each, where it
/// writes, and its safety settings. Returns what breaks them; empty when it keeps them all.
/// Not proof, but a change that breaks a rule fails the test below.
private func readOnlyRuleBreaks(_ text: String) throws -> [String] {
    var breaks: [String] = []
    func flag(_ rule: String, _ lines: [String]) { breaks += lines.map { rule + ": " + $0 } }
    let all = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
    if all.first != "#!/bin/bash -p" { flag("first line", [all.first ?? ""]) }

    // Not even in a comment or a message, in any case (APFS ignores case: Rm runs rm).
    let forbidden = try Regex(#"(?i)\b(sudo|rm|rmdir|mv|cp|ln|unlink|touch|chmod|chown|chgrp|chflags|xattr|defaults|tccutil|curl|wget|nc|ssh|scp|rsync|osascript|open|kill|killall|pkill|dd|tee|eval|exec|source|builtin|enable|trap|ditto|diskutil|tmutil|python3?|perl|ruby|node|zsh|git|xargs|brew)\b"#)
    flag("forbidden word", all.filter { $0.contains(forbidden) })
    // find primaries that act, noclobber switched off, awk running commands, here-documents,
    // process substitution, backquotes, sed.
    let misc = try Regex(#"(?i)-delete|-exec|-ok\b|-okdir|-fls|-fprint|-follow|>\||\bset \+|\bset -o\b|\bshopt\b|system\(|getline|\|&|\|\s*"|<<|<\(|>\(|`|\bsed\b"#)
    flag("forbidden construct", all.filter { $0.contains(misc) })

    // Every redirect writes a plain file name straight into the step folder, or to the terminal,
    // or nowhere.
    let allowed = try Regex(#">&2|2>/dev/null|(2>>|>>|>) ?"\$out/[a-z-]+(\.txt)?"|> "/dev/stderr""#)
    flag("redirect", all.filter { $0.replacing(allowed, with: "").contains(">") })

    // The code alone: no comment lines, no single-quoted text (formats, awk programs, patterns;
    // never across lines), no comment at the end of a line.
    var code: [String] = []
    for line in all where !line.trimmingCharacters(in: .whitespaces).hasPrefix("#") {
        if line.filter({ $0 == "'" }).count % 2 != 0 { flag("unpaired quote", [line]) }
        let stripped = line.replacing(try Regex(#"'[^']*'"#), with: "''").replacing(try Regex(#"\s+#.*$"#), with: "")
        if !stripped.trimmingCharacters(in: .whitespaces).isEmpty { code.append(stripped) }
    }

    // The safety settings come first.
    let settings = ["set -u", "set -C", "export LC_ALL=C", "export PATH=/usr/bin:/bin:/usr/sbin:/sbin", "umask 077"]
    let first = code.prefix(5).map { $0.trimmingCharacters(in: .whitespaces) }
    if first != settings { flag("settings first", first) }

    // Every word that names a program on this Mac (case ignored, like APFS) is on the allowlist.
    let programs: Set<String> = ["printf", "find", "sort", "comm", "awk", "du", "getconf", "date", "dirname",
                                 "mkdir", "umask", "cd", "pwd", "launchctl", "pkgutil", "systemextensionsctl"]
    let programPaths: Set<String> = []
    let binFolders = ["/bin", "/sbin", "/usr/bin", "/usr/sbin", "/usr/local/bin", "/usr/libexec",
                      "/opt/homebrew/bin", "/opt/homebrew/sbin", "/System/Cryptexes/App/usr/bin"]
    func isProgram(_ path: String) -> Bool {
        var isFolder: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isFolder) && !isFolder.boolValue
            && FileManager.default.isExecutableFile(atPath: path)
    }
    let word = try NSRegularExpression(pattern: #"(?<![-$/.\w{#=@%:])[A-Za-z_][\w.+-]*"#)
    let absolute = try NSRegularExpression(pattern: #"(?<![\w$}])/[\w./+-]+"#)
    for line in code {
        let range = NSRange(line.startIndex..., in: line)
        for match in word.matches(in: line, range: range) {
            let name = String(line[Range(match.range, in: line)!])
            if !programs.contains(name), binFolders.contains(where: { isProgram($0 + "/" + name) }) {
                flag("program not on the allowlist (\(name))", [line])
            }
        }
        for match in absolute.matches(in: line, range: range) {
            let path = String(line[Range(match.range, in: line)!])
            if !programPaths.contains(path), isProgram(path) { flag("program not on the allowlist (\(path))", [line]) }
        }
    }

    // Each program only in its read-only form.
    let forms = [
        #"\blaunchctl\b(?! list 2>>)"#, #"\bpkgutil\b(?! --pkgs 2>>)"#, #"\bsystemextensionsctl\b(?! list 2>>)"#,
        #"\bgetconf\b(?! DARWIN_USER_TEMP_DIR\)")"#,
        #"\bdirname\b(?! "\$\(getconf )"#, #"\bcd\b(?! -P "\$SNAP_TEST_DIR" 2>/dev/null && pwd -P\))"#,
        #"\bpwd\b(?! -P\))"#, #"\bumask\b(?! 077$)"#, #"\bdu\b(?! -sh "\$out" \| awk '')"#,
        #"\bcomm\b(?! -12 "\$before/files\.txt" - > )"#, #"\bdate\b(?! ''[ )])"#, #"\bawk\b(?! (-F '' )?'')"#,
        #"\bsort\b(?! -T "\$out"( [|>]|$))"#, #"\bmkdir\b(?! -m 700 "\$(1|out)" \|\| die)"#,
        // Loops only over the roots, and no other exports.
        #"\bfor (?!root in )"#, #"\bexport (?!(LC_ALL=C|PATH=/usr/bin:/bin:/usr/sbin:/sbin)$)"#,
        // No file read in as code.
        #"(^\s*|[;&|]\s*|\b(then|do|else)\s+)\.\s"#,
    ]
    for pattern in forms {
        let regex = try Regex(pattern)
        flag("form \(pattern)", code.filter { $0.contains(regex) })
    }
    // The two listings: no links followed, one volume, the skipped folders, nothing but -print.
    let findLines = code.filter { $0.contains(try! Regex(#"(?i)\bfind\b"#)) }.map { $0.trimmingCharacters(in: .whitespaces) }
    if findLines != [
        #"find -P -x "$root" \( "${skip[@]}" \) -prune -o -print 2>>"$out/errors.txt" |"#,
        #"find -P -x "$root" \( "${skip[@]}" \) -prune -o ! -type d -newer "$before/marker" -print 2>/dev/null"#,
    ] { flag("find", findLines) }

    // No command taken from a variable (the lines inside a list like roots=( … ) are values).
    var inList = false
    let commandLines = code.filter { line in
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        defer { if trimmed.hasSuffix("=(") { inList = true } else if trimmed == ")" { inList = false } }
        return !inList
    }
    let fromVariable = try Regex(#"(^\s*|[;&|]\s*|\$\(\s*|\b(then|do|else)\s+)"?\$"#)
    flag("command from a variable", commandLines.filter { $0.contains(fromVariable) })

    // The paths it builds on are set once, here and nowhere else.
    let assignment = try NSRegularExpression(pattern: #"(?<![\w$-])(step|label|test_dir|home|sys|var|base|label_dir|before|out|root)=(\S*)"#)
    let assigned = code.flatMap { line in
        assignment.matches(in: line, range: NSRange(line.startIndex..., in: line)).map { String(line[Range($0.range, in: line)!]) }
    }
    let expected = [
        "step=$1", "label=$2", "test_dir=$(cd", "home=$test_dir/home", "sys=$test_dir/sys",
        "var=$sys/private/var/folders/xx/yyy", "base=$test_dir/lab", "home=$HOME", "sys=", "var=$(dirname",
        "var=/private$var", "base=/tmp/tidy-lab", "label_dir=$base/$label", "before=$label_dir/before",
        "out=$label_dir/$step",
    ]
    if assigned.sorted() != expected.sorted() { flag("path variables", assigned) }
    return breaks
}

@Test func snapScriptTextKeepsTheReadOnlyRules() throws {
    #expect(try readOnlyRuleBreaks(String(contentsOfFile: scriptPath, encoding: .utf8)) == [])
}

/// The test of the test: lines that would break a rule, each put into a copy of the script (in
/// memory, never run), must each be caught. Most come from the independent review (2026-12-12).
@Test func snapRulesCatchWhatWouldBreakThem() throws {
    let script = try String(contentsOfFile: scriptPath, encoding: .utf8)
    let anchor = "start=$SECONDS\n"
    #expect(script.components(separatedBy: anchor).count == 2)
    let bad = [
        #"Rm -rf "$home""#, #"SUDO launchctl list"#, #"Launchctl bootout gui/501"#, #"launchctl bootout gui/501"#,
        #"/opt/homebrew/bin/brew uninstall --zap x"#, #"/opt/homebrew/bin/brew list --cask"#, #"/usr/bin/true"#, #"pkgutil --forget com.example"#,
        #"systemextensionsctl uninstall ABC com.example"#, #"set +o noclobber"#, #"set +C"#,
        #"printf x >> "$out/../../../../Users/damba/.zshrc""#, #"printf x > "$home/.zshrc""#,
        #"sort -T "$out" -o "$home/.zshrc" "$out/files.txt""#, #"sort -T "$out" --compress-program=sh"#,
        #"bash -c 'x'"#, #"printf x | sh"#, #"xargs -0 unlink"#, #". "$home/x""#, #"link a b"#, #"chgrp staff x"#,
        #"gzip "$home/x""#, #"install -m 600 a b"#, #"mktemp"#, #"command -p x"#, #"env X=1 y"#,
        #"awk '{ print | "sh" }'"#, #"awk 'BEGIN { system("x") }'"#, #"for out in /Users/damba; do :; done"#,
        #"read -r out"#, #"mkdir -m 700 "$home/x""#, #"cd "$home""#, #"find -P -x "$root" -newer x -fls y"#,
        #"FIND / -delete"#, #"git -C /opt/homebrew clean -fdx"#, #"/usr/bin/git status"#, #""$cmd" x"#,
        #"x=1; $cmd"#, #"out=/Users/damba"#, #"home=/"#, #"umask 000"#, #"date 0101000026"#, #"exec 3>x"#,
        #"chmod 777 "$out""#, #"cp "$out/files.txt" x"#, #"ln -s a b"#, #"tee x"#, #"export SNAP_TEST_DIR=x"#,
        #"cat <<EOF"#, #"x=`id`"#, #"du -sh "$home""#, #"comm -12 a b > "$home/x""#,
    ]
    for line in bad {
        let broken = script.replacingOccurrences(of: anchor, with: anchor + line + "\n")
        #expect(try !readOnlyRuleBreaks(broken).isEmpty, "not caught: \(line)")
    }
    // Moving or dropping a safety setting is caught too.
    for setting in ["set -C", "umask 077", "export PATH=/usr/bin:/bin:/usr/sbin:/sbin"] {
        let lines = script.split(separator: "\n", omittingEmptySubsequences: false)
        let without = lines.filter { !$0.hasPrefix(setting) }.joined(separator: "\n")
        #expect(try !readOnlyRuleBreaks(without).isEmpty, "not caught without: \(setting)")
    }
    #expect(try !readOnlyRuleBreaks(script.replacingOccurrences(of: "#!/bin/bash -p\n", with: "#!/bin/bash\n")).isEmpty)
}
