import Foundation
import Testing
@testable import TidyCore

// scripts/report.sh, the report of the test lab of phase 11 (docs/plan.md). It must write nothing
// at all. Every run here has SNAP_TEST_DIR set to a fixture in /tmp/tidy-test/; the snapshots it
// reads are made by scripts/snap.sh in that fixture (with its read-only queries, as in
// SnapScriptTests).

private let scriptsFolder = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .appendingPathComponent("scripts").path
private let reportPath = scriptsFolder + "/report.sh"

/// Runs scripts/`name` the way its first line does (`/bin/bash -p`), with SNAP_TEST_DIR =
/// `testDir` (never without it) and a locale that would sort differently.
private func run(_ name: String, _ arguments: [String], testDir: String,
                 environment extra: [String: String] = [:], in folder: String? = nil) throws -> (status: Int32, output: String) {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/bin/bash")
    process.arguments = ["-p", scriptsFolder + "/" + name] + arguments
    var environment = ProcessInfo.processInfo.environment
    environment["LC_ALL"] = nil
    environment["LANG"] = "en_US.UTF-8"
    environment.merge(extra) { $1 }
    environment["SNAP_TEST_DIR"] = testDir
    process.environment = environment
    if let folder { process.currentDirectoryURL = URL(fileURLWithPath: folder) }
    process.standardInput = FileHandle.nullDevice
    let pipe = Pipe()
    process.standardOutput = pipe
    process.standardError = pipe
    try process.run()
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    return (process.terminationStatus, String(decoding: data, as: UTF8.self))
}

private func snap(_ step: String, _ fx: Fixture) throws {
    let result = try run("snap.sh", [step, "zen"], testDir: fx.root)
    #expect(result.status == 0, "snap.sh \(step): \(result.output)")
}

/// A file with this text in the fixture (for look-alike programs and BASH_ENV).
private func script(_ fx: Fixture, _ relative: String, _ text: String) throws -> String {
    let path = try fx.file(relative)
    try Data(text.utf8).write(to: URL(fileURLWithPath: path))
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path)
    return path
}

/// The part of the report from `title` up to the next blank line.
private func section(_ output: String, _ title: String) -> [String] {
    guard let start = output.range(of: "\n" + title + "\n") else { return [] }
    let rest = output[start.upperBound...]
    return rest.components(separatedBy: "\n\n").first.map { $0.split(separator: "\n").map(String.init) } ?? []
}

/// Every path under `root` with its size, modification time and permissions: what "nothing
/// written, changed or deleted" compares.
private func tree(_ root: String) throws -> [String] {
    let manager = FileManager.default
    var found: [String] = []
    let enumerator = manager.enumerator(atPath: root)
    while let path = enumerator?.nextObject() as? String {
        let attributes = try manager.attributesOfItem(atPath: root + "/" + path)
        let modified = (attributes[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        found.append("\(path) \(attributes[.size] ?? 0) \(modified) \(attributes[.posixPermissions] ?? 0)")
    }
    return found.sorted()
}

/// A fixture with a before and an after: an app folder, a file, noise, a changed file and one
/// that went.
private func labWithAnApp() throws -> Fixture {
    let fx = try Fixture()
    let home = fx.home
    for folder in ["Library/Preferences", "Library/Application Support", "Library/Biome", ".claude"] {
        _ = try fx.folder("home/" + folder)
    }
    _ = try fx.folder("sys/private/var/folders/xx/yyy/C")
    _ = try fx.file("home/Library/Preferences/com.example.old.plist")
    _ = try fx.file("home/Library/Preferences/goes.plist")
    _ = try fx.file("home/Library/Caches/Zen/old")
    try snap("before", fx)

    _ = try fx.file("home/Library/Application Support/Zen/big.db", bytes: 300_000)
    _ = try fx.file("home/Library/Application Support/Zen/Profiles/a")
    _ = try fx.file("home/Library/Preferences/app.zen.plist")
    _ = try fx.file("home/Library/Preferences/evil\u{1b}]0;pwned\u{07}")
    _ = try fx.file("home/Library/Biome/x")
    _ = try fx.file("home/Library/Biome/app.zen.db")
    _ = try fx.file("home/Library/Caches/Zen/new")
    _ = try fx.file("home/Library/Caches/Zen/sub/new")
    _ = try fx.file("home/.claude/projects/y")
    try FileManager.default.removeItem(atPath: home + "/Library/Preferences/goes.plist")
    try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(120)],
                                          ofItemAtPath: home + "/Library/Preferences/com.example.old.plist")
    try snap("after", fx)
    return fx
}

@Test func reportShowsWhatCameWentAndChangedFolded() throws {
    let fx = try labWithAnApp()
    defer { fx.remove() }
    let report = try run("report.sh", ["zen"], testDir: fx.root)
    #expect(report.status == 0, "\(report.output)")
    let out = report.output

    let new = section(out, "New since before (in after, not in before):")
    #expect(new.contains("  13 paths in all"))
    #expect(new.contains("  Probably the app (5):"))
    // New paths in a folder named after the app that was there before: once, as +N.
    #expect(new.contains("    (+N: new paths inside a folder named after the app that was there before)"))
    #expect(new.contains { $0.contains(try! Regex(#"^ +\d+K +\+3 paths  ~/Library/Caches/Zen/$"#)) })
    #expect(!new.contains { $0.contains("Caches/Zen/new") || $0.contains("Caches/Zen/sub") })
    // The new folder shows once, with its size now and how many paths it holds.
    #expect(new.contains { $0.contains(try! Regex(#"^ +\d+K +4 paths  ~/Library/Application Support/Zen/$"#)) })
    #expect(!new.contains { $0.contains("Zen/big.db") || $0.contains("Zen/Profiles") })
    #expect(new.contains { $0.hasSuffix("1 path   ~/Library/Preferences/app.zen.plist") })
    // The app's name wins over a noise rule: macOS keeps some things per app in its own folders.
    #expect(new.contains { $0.hasSuffix("1 path   ~/Library/Biome/app.zen.db") })
    // Control characters in a name never reach the terminal.
    #expect(new.contains { $0.hasSuffix("1 path   ~/Library/Preferences/evil?]0;pwned?") })
    #expect(!out.contains("\u{1b}") && !out.contains("\u{07}"))
    // Noise is counted per rule, not hidden.
    #expect(new.contains("  Probably noise (2 rules; counted, never hidden):"))
    #expect(new.contains("          1 path   ~/Library/Biome/*"))
    #expect(new.contains("          2 paths  ~/.claude/*"))

    let went = section(out, "Went since before (in before, not in after):")
    #expect(went.contains("          1 path   ~/Library/Preferences/goes.plist"))
    let changed = section(out, "Changed since before (existed before, newer time in after; no folders):")
    #expect(changed.contains("          1 path   ~/Library/Preferences/com.example.old.plist"))
    #expect(section(out, "New in launchd.txt:").first == "    none")
    #expect(!out.contains("Still there after the uninstall"))

    // After the uninstall: what is still there, and the size of what went is "-".
    try FileManager.default.removeItem(atPath: fx.home + "/Library/Application Support/Zen")
    try snap("gone", fx)
    let second = try run("report.sh", ["zen"], testDir: fx.root)
    #expect(second.status == 0, "\(second.output)")
    #expect(second.output.contains("  snap.sh gone zen: "))
    #expect(section(second.output, "New since before (in after, not in before):")
        .contains { $0.contains(try! Regex(#"^ +- +4 paths  ~/Library/Application Support/Zen/$"#)) })
    let still = section(second.output, "Still there after the uninstall (in gone, not in before):")
    #expect(still.contains { $0.hasSuffix("1 path   ~/Library/Preferences/app.zen.plist") })
    #expect(!still.contains { $0.contains("Application Support/Zen") })
    #expect(still.contains { $0.hasSuffix("+3 paths  ~/Library/Caches/Zen/") })
    #expect(section(second.output, "Still in pkgs.txt after the uninstall:").first == "    none")
}

@Test func reportWritesNothing() throws {
    let fx = try labWithAnApp()
    defer { fx.remove() }
    try snap("gone", fx)
    let temp = try fx.folder("temp")
    let here = try fx.folder("here")
    let treeBefore = try tree(fx.root)
    let report = try run("report.sh", ["zen"], testDir: fx.root, environment: ["TMPDIR": temp + "/"], in: here)
    #expect(report.status == 0, "\(report.output)")
    #expect(try tree(fx.root) == treeBefore)
    #expect(try FileManager.default.contentsOfDirectory(atPath: temp).isEmpty)
    #expect(try FileManager.default.contentsOfDirectory(atPath: here).isEmpty)
}

@Test func reportRefusesBadArguments() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let bad: [[String]] = [[], ["zen", "after"], ["Zen"], ["../zen"], [""], ["zen/x"], [String(repeating: "a", count: 41)]]
    for arguments in bad {
        let result = try run("report.sh", arguments, testDir: fx.root)
        #expect(result.status == 2, "\(arguments)")
        #expect(result.output.contains("usage: scripts/report.sh LABEL"), "\(arguments)")
    }
}

@Test func reportNeedsFinishedSnapshots() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    let none = try run("report.sh", ["zen"], testDir: fx.root)
    #expect(none.status == 1)
    #expect(none.output.contains("no lab of yours for zen"))

    try snap("before", fx)
    let onlyBefore = try run("report.sh", ["zen"], testDir: fx.root)
    #expect(onlyBefore.status == 1)
    #expect(onlyBefore.output.contains("no finished \"after\""))

    // A gone step that did not finish is left out, and said so.
    try snap("after", fx)
    _ = try fx.folder("lab/zen/gone")
    let unfinished = try run("report.sh", ["zen"], testDir: fx.root)
    #expect(unfinished.status == 0, "\(unfinished.output)")
    #expect(unfinished.output.contains("  gone: not finished (no summary.txt), so left out"))
    #expect(!unfinished.output.contains("Still there after the uninstall"))
}

@Test func reportReadsOnlyInsideTidyTestAndNeverThroughALink() throws {
    let fx = try Fixture()
    defer { fx.remove() }
    for testDir in ["/tmp", fx.root + "/", fx.root + "/../x", "relative"] {
        let result = try run("report.sh", ["zen"], testDir: testDir)
        #expect(result.status == 1, "\(testDir)")
    }
    // A lab folder that is a link to somewhere else is refused.
    let elsewhere = try fx.folder("elsewhere/zen")
    try FileManager.default.createSymbolicLink(atPath: fx.root + "/lab", withDestinationPath: fx.root + "/elsewhere")
    #expect(FileManager.default.fileExists(atPath: elsewhere))
    let linked = try run("report.sh", ["zen"], testDir: fx.root)
    #expect(linked.status == 1)
    #expect(linked.output.contains("(or it is a link)"))
}

@Test func reportOnlyRunsTheToolsOfMacOS() throws {
    let fx = try labWithAnApp()
    defer { fx.remove() }
    let mark = fx.root + "/look-alike-ran"
    for name in ["awk", "comm", "du"] {
        _ = try script(fx, "fakebin/" + name, "#!/bin/sh\necho ran >> \(mark)\n")
    }
    let bashEnv = try script(fx, "bash-env", "echo ran >> \(mark)\n")
    let report = try run("report.sh", ["zen"], testDir: fx.root, environment: [
        "PATH": fx.root + "/fakebin:/usr/bin:/bin",
        "BASH_ENV": bashEnv,
        "BASH_FUNC_comm%%": "() { echo ran >> \(mark); }",
    ])
    #expect(report.status == 0, "\(report.output)")
    #expect(report.output.contains("  13 paths in all"))
    #expect(!FileManager.default.fileExists(atPath: mark))
}

// MARK: - The text rules

/// Splits shell text into its code (comments removed, every single-quoted string replaced by '')
/// and the single-quoted strings themselves (formats and awk programs). `closed` is false when a
/// quote is never closed.
private func splitShell(_ text: String) -> (code: [String], quoted: [String], closed: Bool) {
    enum State { case plain, single, double, comment }
    var state = State.plain
    var code = "", current = ""
    var quoted: [String] = []
    var previous: Character = "\n"
    var escaped = false
    for character in text {
        switch state {
        case .plain:
            if escaped { code.append(character); escaped = false }
            else if character == "\\" { code.append(character); escaped = true }
            else if character == "'" { state = .single; current = ""; code += "''" }
            else if character == "\"" { state = .double; code.append(character) }
            else if character == "#", previous.isWhitespace { state = .comment }
            else { code.append(character) }
        case .single:
            if character == "'" { state = .plain; quoted.append(current) } else { current.append(character) }
        case .double:
            code.append(character)
            if escaped { escaped = false } else if character == "\\" { escaped = true } else if character == "\"" { state = .plain }
        case .comment:
            if character == "\n" { state = .plain; code.append(character) }
        }
        previous = character
    }
    let lines = code.split(separator: "\n", omittingEmptySubsequences: false)
        .map { String($0.reversed().drop { $0 == " " || $0 == "\t" }.reversed()) }
        .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
    return (lines, quoted, state == .plain || state == .comment)
}

/// The rules of report.sh that can be read from its text: it runs only an allowlist of programs
/// (checked against what exists on this Mac), each in one read-only form; it has no redirect but
/// to the terminal or nowhere, no input redirect, no awk that writes or runs anything, and its
/// safety settings first. Returns what breaks them; empty when it keeps them all.
private func reportRuleBreaks(_ text: String) throws -> [String] {
    var breaks: [String] = []
    func flag(_ rule: String, _ lines: [String]) { breaks += lines.map { rule + ": " + $0 } }
    let all = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
    if all.first != "#!/bin/bash -p" { flag("first line", [all.first ?? ""]) }

    // Not even in a comment, a message or an awk program, in any case (APFS ignores case).
    let forbidden = try Regex(#"(?i)\b(sudo|rm|rmdir|mv|cp|ln|unlink|touch|chmod|chown|chgrp|chflags|xattr|defaults|tccutil|curl|wget|nc|ssh|scp|rsync|osascript|open|kill|killall|pkill|dd|tee|eval|exec|source|builtin|enable|trap|ditto|diskutil|tmutil|python3?|perl|ruby|node|zsh|git|xargs|brew|mkdir|mktemp|sort|find|launchctl|pkgutil|systemextensionsctl)\b"#)
    flag("forbidden word", all.filter { $0.contains(forbidden) })
    let misc = try Regex(#"(?i)>\||\bset \+|\bset -o\b|\bshopt\b|system\(|getline|\bfflush\b|\bclose\(|\|&|\|\s*"|<<|<\(|>\(|`|\bsed\b"#)
    flag("forbidden construct", all.filter { $0.contains(misc) })
    // Output goes to the terminal or nowhere: no other > anywhere, awk programs included.
    let allowed = try Regex(#">&2|2>/dev/null"#)
    flag("redirect", all.filter { $0.replacing(allowed, with: "").contains(">") })

    let (code, quoted, closed) = splitShell(text)
    if !closed { flag("unclosed quote", [""]) }
    // No input redirect (<> would make a file), and no pipe in an awk program or format.
    flag("input redirect", code.filter { $0.contains("<") })
    flag("pipe in a quoted string", quoted.filter { $0.contains("|") })

    // The safety settings come first.
    let settings = ["set -u", "set -C", "export LC_ALL=C", "export PATH=/usr/bin:/bin:/usr/sbin:/sbin", "umask 077"]
    let first = code.prefix(5).map { $0.trimmingCharacters(in: .whitespaces) }
    if first != settings { flag("settings first", first) }

    // Every word that names a program on this Mac (case ignored, like APFS) is on the allowlist.
    let programs: Set<String> = ["printf", "comm", "awk", "du", "getconf", "dirname", "cd", "pwd", "umask", "read"]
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
            if isProgram(path) { flag("program not on the allowlist (\(path))", [line]) }
        }
    }

    // Each program only in its read-only form.
    let forms = [
        #"\bcomm\b(?! -(13|23) "\$before/(files\.txt|\$list)" "\$(after|gone)/(files\.txt|\$list)" \| )"#,
        #"\bdu\b(?! -P -s -k -x "\$raw" 2>/dev/null\) ;;$)"#,
        #"\bawk\b(?!( -v [a-z]="\$[a-z]+")* ''( "\$@"| "\$label_dir/\$step/summary\.txt")?$)"#,
        #"\bgetconf\b(?! DARWIN_USER_TEMP_DIR\)")"#,
        #"\bdirname\b(?! "\$\(getconf )"#, #"\bcd\b(?! -P "\$SNAP_TEST_DIR" 2>/dev/null && pwd -P\))"#,
        #"\bpwd\b(?! -P\))"#, #"\bumask\b(?! 077$)"#,
        #"\bfor (?!(step|list) in )"#, #"\bexport (?!(LC_ALL=C|PATH=/usr/bin:/bin:/usr/sbin:/sbin)$)"#,
        // No file read in as code.
        #"(^\s*|[;&|]\s*|\b(then|do|else)\s+)\.\s"#,
    ]
    for pattern in forms {
        let regex = try Regex(pattern)
        flag("form \(pattern)", code.filter { $0.contains(regex) })
    }
    let reads = code.filter { $0.contains(try! Regex(#"(?i)\bread\b"#)) }.map { $0.trimmingCharacters(in: .whitespaces) }
    if reads != ["while IFS= read -r line; do"] { flag("read", reads) }

    // No command taken from a variable.
    let fromVariable = try Regex(#"(^\s*|[;&|]\s*|\$\(\s*|\b(then|do|else)\s+)"?\$"#)
    flag("command from a variable", code.filter { $0.contains(fromVariable) })

    // The paths it reads are set once, here and nowhere else.
    let assignment = try NSRegularExpression(pattern: #"(?<![\w$-])(label|test_dir|home|sys|var|base|label_dir|before|after|gone|raw|step|list)=(\S*)"#)
    let assigned = code.flatMap { line in
        assignment.matches(in: line, range: NSRange(line.startIndex..., in: line)).map { String(line[Range($0.range, in: line)!]) }
    }
    let expected = [
        "label=$1", "test_dir=$(cd", "home=$test_dir/home", "sys=$test_dir/sys",
        "var=$sys/private/var/folders/xx/yyy", "base=$test_dir/lab", "home=$HOME", "sys=", "var=$(dirname",
        "var=/private$var", "base=/tmp/tidy-lab", "label_dir=$base/$label", "before=$label_dir/before",
        "after=$label_dir/after", "gone=$label_dir/gone", #"raw=${line#*"$tab"}"#,
    ]
    if assigned.sorted() != expected.sorted() { flag("path variables", assigned) }
    return breaks
}

@Test func reportScriptTextKeepsTheReadOnlyRules() throws {
    let breaks = try reportRuleBreaks(String(contentsOfFile: reportPath, encoding: .utf8))
    #expect(breaks == [], "\(breaks.joined(separator: "\n"))")
}

/// The test of the test: lines that would break a rule, each put into a copy of the script (in
/// memory, never run), must each be caught.
@Test func reportRulesCatchWhatWouldBreakThem() throws {
    let script = try String(contentsOfFile: reportPath, encoding: .utf8)
    let anchor = "tab=$(printf '\\t')\n"
    #expect(script.components(separatedBy: anchor).count == 2)
    let bad = [
        #"printf x > "$after/x""#, #"printf x >> /tmp/x"#, #"printf x >| y"#, #": <> "$home/x""#, #"exec 3<>x"#,
        #"awk '{ print }' < x"#, #"awk '{ print > "x" }'"#, #"awk '{ print | "sh" }'"#, #"awk 'BEGIN { system("x") }'"#,
        #"awk '{ "id" | getline y }'"#, #"awk -f x"#, #"awk "$prog""#, #"awk '{ print }' "$home/x""#,
        #"Sort -o x y"#, #"mkdir x"#, #"MkDir x"#, #"find / -print"#, #"du -sh "$home""#,
        #"du -P -s -k -x "$home" 2>/dev/null) ;;"#, #"comm -12 a b"#, #"comm -13 "$before/files.txt" "$home/x" | x"#,
        #"Rm -rf x"#, #"rm -rf "$raw""#, #"eval x"#, #". x"#, #""$cmd" x"#, #"x=1; $cmd"#, #"home=/"#,
        #"raw=/Users/damba"#, #"before=/"#, #"set +C"#, #"set +o noclobber"#, #"launchctl list"#, #"/usr/bin/true"#,
        #"tee x"#, #"cp a b"#, #"xargs x"#, #"while read x; do :; done"#, #"read -r raw"#, #"export X=1"#,
        #"cd "$home""#, #"bash -c x"#, #"x | sh"#, #"cat <<EOF"#, #"x=`id`"#, #"osascript -e x"#, #"open x"#,
        #"install a b"#, #"link a b"#, #"mktemp"#, #"command -p x"#, #"env X=1 y"#, #"for raw in /; do :; done"#,
        #"trap x EXIT"#, #"x=$(touch y)"#, #"cat x"#, #"umask 000"#,
    ]
    for line in bad {
        let broken = script.replacingOccurrences(of: anchor, with: anchor + line + "\n")
        #expect(try !reportRuleBreaks(broken).isEmpty, "not caught: \(line)")
    }
    for setting in ["set -C", "umask 077", "export PATH=/usr/bin:/bin:/usr/sbin:/sbin", "set -u"] {
        let lines = script.split(separator: "\n", omittingEmptySubsequences: false)
        let without = lines.filter { !$0.hasPrefix(setting) }.joined(separator: "\n")
        #expect(try !reportRuleBreaks(without).isEmpty, "not caught without: \(setting)")
    }
    #expect(try !reportRuleBreaks(script.replacingOccurrences(of: "#!/bin/bash -p\n", with: "#!/bin/bash\n")).isEmpty)
    // An awk program that never closes its quote is caught too.
    #expect(try !reportRuleBreaks(script + "\nawk '{ print }\n").isEmpty)
}
