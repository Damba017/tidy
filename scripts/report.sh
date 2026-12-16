#!/bin/bash -p
# report.sh: the report of the test lab of phase 11 (docs/plan.md). It only READS and prints.
#
#   scripts/report.sh LABEL     after "scripts/snap.sh after LABEL", and again after "gone LABEL"
#
# Compares the snapshots that scripts/snap.sh wrote in /tmp/tidy-lab/LABEL/ and prints what is
# new since "before", folded: a new folder shows once, with how many paths and how big. Each list
# is split into "probably the app" and "probably noise" (macOS itself, and the apps that are
# running during every test: Claude, Claude Code, macshot). Noise is counted per rule, never
# hidden. Then what went, the changed files, the launchd labels, receipts and system extension
# lines that came or went, and once "gone" exists, what is still there after the uninstall.
#
# It writes nothing at all: no file, no folder, no temp file. Everything goes to the terminal.
# It measures new things with du, which reads them (reading a folder sets its access time;
# nothing else changes). Claude may run it (Damba, 2026-12-16); the steps of snap.sh stay his.
# Tests/TidyCoreTests/ReportScriptTests.swift checks these rules and runs it on fixtures.
#
# Only for that test: SNAP_TEST_DIR=/tmp/tidy-test/ID reads the lab, the home folder and the
# other folders inside that test folder, the way scripts/snap.sh does.

set -u            # an unset variable is an error, never an empty path
set -C            # noclobber: if a redirect ever slipped in, it could not overwrite a file
export LC_ALL=C   # byte order, the order snap.sh wrote its lists in, and a plain a-z in the label
export PATH=/usr/bin:/bin:/usr/sbin:/sbin   # only the tools of macOS itself, never a look-alike
umask 077         # it makes no files; this is only in case one ever slipped in

# Stops with a message: a printf format and its arguments.
die() {
    printf 'report.sh: ' >&2
    printf "$@" >&2
    printf '\n' >&2
    exit 1
}

usage() {
    printf 'usage: scripts/report.sh LABEL\n' >&2
    printf '  LABEL: a label of scripts/snap.sh with a finished "before" and "after"\n' >&2
    exit 2
}

# A path this script builds on: absolute; no . or .. parts, no // and no / at the end; no
# wildcard characters or backslash.
check_path() {
    case $1 in
        /*) ;;
        *) die 'not an absolute path: %s' "$1" ;;
    esac
    case $1 in
        */ | *//* | */./* | */. | *..* | *'*'* | *'?'* | *'['* | *']'* | *'\'*)
            die 'unexpected characters in %s' "$1" ;;
    esac
}

# --- What to report -----------------------------------------------------------------------

[ $# -eq 1 ] || usage
label=$1
case $label in
    '' | *[!a-z0-9-]*) usage ;;
esac
[ ${#label} -le 40 ] || usage

[ "$EUID" -ne 0 ] || die 'do not run this as root: your own rights are enough'

# --- Where: the same folders as scripts/snap.sh -------------------------------------------

if [ -n "${SNAP_TEST_DIR:-}" ]; then
    # Test mode: everything inside the test's own folder, by its real path (links resolved).
    check_path "$SNAP_TEST_DIR"
    test_dir=$(cd -P "$SNAP_TEST_DIR" 2>/dev/null && pwd -P) || die 'SNAP_TEST_DIR is not a folder: %s' "$SNAP_TEST_DIR"
    case $test_dir in
        /private/tmp/tidy-test/?*) ;;
        *) die 'SNAP_TEST_DIR must be inside /tmp/tidy-test/: %s' "$SNAP_TEST_DIR" ;;
    esac
    check_path "$test_dir"
    home=$test_dir/home
    sys=$test_dir/sys
    var=$sys/private/var/folders/xx/yyy
    base=$test_dir/lab
else
    home=$HOME
    case $home in
        /Users/*/*) die 'unexpected home folder: %s' "$home" ;;
        /Users/?*) ;;
        *) die 'unexpected home folder: %s' "$home" ;;
    esac
    sys=
    # His own temp and cache folders live in /private/var/folders/XX/YYY/ (T, C, X and 0).
    var=$(dirname "$(getconf DARWIN_USER_TEMP_DIR)")
    case $var in
        /var/*) var=/private$var ;;
    esac
    case $var in
        /private/var/folders/*/*/*) die 'unexpected temp folder: %s' "$var" ;;
        /private/var/folders/?*/?*) ;;
        *) die 'unexpected temp folder: %s' "$var" ;;
    esac
    base=/tmp/tidy-lab
fi
check_path "$home"
check_path "$var"

label_dir=$base/$label
before=$label_dir/before
after=$label_dir/after
gone=$label_dir/gone

# Reads only from folders and files of his own that are not links.
own() { [ -e "$1" ] && [ ! -L "$1" ] && [ -O "$1" ]; }
own "$base" && [ -d "$base" ] && own "$label_dir" && [ -d "$label_dir" ] ||
    die 'no lab of yours for %s in %s (or it is a link): run scripts/snap.sh before %s first' "$label" "$base" "$label"
finished() {
    own "$1" && [ -d "$1" ] && own "$1/summary.txt" && own "$1/files.txt" && own "$1/launchd.txt" &&
        own "$1/pkgs.txt" && own "$1/sysext.txt"
}
finished "$before" || die 'no finished "before" in %s' "$before"
finished "$after" && own "$after/changed.txt" ||
    die 'no finished "after" in %s: run scripts/snap.sh after %s first' "$after" "$label"
with_gone=0
if [ -e "$gone" ] || [ -L "$gone" ]; then
    finished "$gone" && with_gone=1
fi

# --- Folding ------------------------------------------------------------------------------

tab=$(printf '\t')

# Reads paths (one per line, sorted; from the file given, or else from the pipe) and prints them folded: a path whose folder is new too
# counts for that folder. Lines out: "A", tab, the text, tab, the path itself (to measure), for
# what is probably the app; "L", tab, a text line, for the rest. Names are shown with ~ for the
# home folder, and with a ? for every control character (no escape codes reach the terminal).
# A path with the app's name in it (the label up to its first -, at least 3 letters, case
# ignored) is always "probably the app", even under a noise rule: macOS keeps some things per app
# in its own folders. New paths inside a folder that was there before and is named after the app
# (a whole word of its name, like Vivaldi or com.vivaldi.Vivaldi) show once, as +N on that folder. The noise rules are prefixes, tuned on Damba's baseline and the CotEditor
# test (2026-12-16): change them here.
fold_paths() {
    awk -v h="$home" -v s="$sys" -v v="$var" -v l="$label" '
        function shown(p) {
            if (p == h) p = "~"
            else if (index(p, h "/") == 1) p = "~" substr(p, length(h) + 1)
            gsub(/[\001-\037\177]/, "?", p)
            return p
        }
        function named_after(p,    base, parts, n, i) {
            base = tolower(substr(p, match(p, /[^\/]*$/)))
            n = split(base, parts, /[^a-z0-9]+/)
            for (i = 1; i <= n; i++) if (parts[i] == name) return 1
            return 0
        }
        BEGIN {
            name = tolower(l)
            sub(/-.*/, "", name)
            if (length(name) < 3) name = ""
            k = 0
            # macOS itself
            rule[++k] = h "/Library/Metadata/CoreSpotlight/"
            rule[++k] = h "/Library/Biome/"
            rule[++k] = h "/Library/DuetExpertCenter/"
            rule[++k] = h "/Library/IdentityServices/"
            rule[++k] = h "/Library/IntelligencePlatform/"
            rule[++k] = h "/Library/Assistant/"
            rule[++k] = h "/Library/Daemon Containers/"
            rule[++k] = h "/Library/Keychains/"
            rule[++k] = h "/Library/Caches/CloudKit/"
            rule[++k] = h "/Library/Application Support/Knowledge/"
            rule[++k] = h "/Library/Application Support/networkserviceproxy/"
            rule[++k] = h "/Library/Preferences/com.apple."
            rule[++k] = h "/Library/Preferences/ContextStoreAgent.plist"
            rule[++k] = h "/Library/Containers/com.apple."
            rule[++k] = h "/Library/Group Containers/group.com.apple."
            rule[++k] = h "/Library/Caches/com.apple."
            rule[++k] = h "/Library/Caches/GameKit/"
            rule[++k] = h "/Library/Caches/PassKit/"
            rule[++k] = h "/Library/HTTPStorages/com.apple."
            rule[++k] = h "/Library/AppleMediaServices/"
            rule[++k] = h "/Library/Application Support/CloudDocs/"
            rule[++k] = h "/Library/Application Support/FileProvider/"
            rule[++k] = h "/Library/Application Support/com.apple.sharedfilelist/"
            rule[++k] = h "/Library/Passes/"
            rule[++k] = h "/Library/Preferences/ByHost/com.apple."
            rule[++k] = h "/Library/Shortcuts/"
            rule[++k] = s "/Library/Catacomb/"
            rule[++k] = s "/Library/Application Support/App Store/"
            rule[++k] = v "/T/gamed/"
            rule[++k] = h "/Library/PersonalizationPortrait/"
            rule[++k] = s "/Library/Logs/DiagnosticReports/"
            # Homebrew updating itself (its own repository: the dot entries in /opt/homebrew; its
            # API lists and caches)
            rule[++k] = s "/opt/homebrew/."
            rule[++k] = s "/opt/homebrew/var/homebrew/locks/"
            rule[++k] = h "/Library/Caches/Homebrew/api/"
            rule[++k] = h "/Library/Caches/Homebrew/bootsnap/"
            rule[++k] = h "/Library/Caches/Homebrew/all_commands_list.txt"
            rule[++k] = h "/Library/Caches/Homebrew/external_commands_list.txt"
            rule[++k] = s "/Library/Bluetooth/"
            rule[++k] = s "/Library/Preferences/com.apple."
            rule[++k] = v "/T/com.apple."
            rule[++k] = v "/C/com.apple."
            rule[++k] = v "/X/com.apple."
            rule[++k] = v "/0/com.apple."
            # Claude, the desktop app
            rule[++k] = h "/Library/Application Support/Claude/"
            rule[++k] = h "/Library/Logs/Claude/"
            rule[++k] = v "/C/com.anthropic.claudefordesktop"
            # Claude Code
            rule[++k] = h "/.claude/"
            rule[++k] = h "/.claude.json"
            rule[++k] = h "/.local/state/claude/"
            rule[++k] = h "/Library/Caches/claude-cli-nodejs/"
            # What Claude Code builds and tests in this project (swift test leaves ~5 empty
            # TemporaryDirectory.* folders in T per run; macOS clears them)
            rule[++k] = h "/tidy/.build/"
            rule[++k] = v "/T/TemporaryDirectory."
            # macshot, his screenshot app
            rule[++k] = h "/Library/Containers/com.sw33tlie.macshot.offline/"
            # His shell in the Terminal
            rule[++k] = h "/.zsh_sessions/"
            rule[++k] = h "/.zsh_history"
        }
        { path[NR] = $0; listed[$0] = 1 }
        END {
            for (i = 1; i <= NR; i++) {
                top = path[i]; up = path[i]
                while (1) {
                    cut = match(up, /\/[^\/]*$/)
                    if (cut <= 1) break
                    up = substr(up, 1, cut - 1)
                    if (up in listed) top = up
                }
                if (!(top in count)) order[++tops] = top
                count[top]++
            }
            apps = 0; noisy = 0
            for (i = 1; i <= tops; i++) {
                top = order[i]; hit = 0
                named = (name != "" && index(tolower(top), name) != 0)
                if (!named) for (j = 1; j <= k; j++) if (index(top "/", rule[j]) == 1) { hit = j; break }
                if (hit == 0) { app[++apps] = top; continue }
                if (noise[hit] == 0) noisy++
                noise[hit] += count[top]
            }
            groups = 0; inside = 0
            for (i = 1; i <= apps; i++) {
                top = app[i]; key = top; up = top
                while (name != "") {
                    cut = match(up, /\/[^\/]*$/)
                    if (cut <= 1) break
                    up = substr(up, 1, cut - 1)
                    if (up == h) break
                    if (index(h, up "/") == 1) break
                    if (up == v) break
                    if (index(v, up "/") == 1) break
                    if (named_after(up)) key = up
                }
                if (!(key in total)) group[++groups] = key
                total[key] += count[top]
                if (key != top) { before_app[key] = 1; inside++ }
            }
            printf "L\t  %d %s in all\n", NR, (NR == 1 ? "path" : "paths")
            if (groups == 0) printf "L\t  Probably the app: nothing\n"
            else printf "L\t  Probably the app (%d):\n", groups
            if (inside != 0) printf "L\t    (+N: new paths inside a folder named after the app that was there before)\n"
            for (i = 1; i <= groups; i++) {
                key = group[i]; c = total[key]
                if (key in before_app)
                    printf "A\t%+7d %-5s  %s/\t%s\n", c, (c == 1 ? "path" : "paths"), shown(key), key
                else
                    printf "A\t%7d %-5s  %s%s\t%s\n", c, (c == 1 ? "path" : "paths"), shown(key), (c == 1 ? "" : "/"), key
            }
            if (noisy == 0) printf "L\t  Probably noise: nothing\n"
            else printf "L\t  Probably noise (%d rules; counted, never hidden):\n", noisy
            for (j = 1; j <= k; j++) if (noise[j] != 0)
                printf "L\t    %7d %-5s  %s*\n", noise[j], (noise[j] == 1 ? "path" : "paths"), shown(rule[j])
        }
    ' "$@"
}

# Prints what fold_paths found. With "measure", each line that is probably the app gets the
# size of that path now (du; "-" when it is not there any more) and a / when it is a folder.
show() {
    while IFS= read -r line; do
        case $line in
            L"$tab"*)
                printf '%s\n' "${line#L"$tab"}" ;;
            A"$tab"*)
                line=${line#A"$tab"}
                text=${line%%"$tab"*}
                raw=${line#*"$tab"}
                if [ "$1" != measure ]; then
                    printf '    %s\n' "$text"
                    continue
                fi
                kb=
                case $raw in
                    /*) kb=$(du -P -s -k -x "$raw" 2>/dev/null) ;;
                esac
                kb=${kb%%[!0-9]*}
                case $text in
                    */) ;;
                    *) [ -d "$raw" ] && [ ! -L "$raw" ] && text=$text/ ;;
                esac
                printf '    %8s  %s\n' "$(human "$kb")" "$text" ;;
        esac
    done
}

# Kilobytes as K, M or G with one decimal; "-" for nothing.
human() {
    if [ -z "$1" ]; then printf '%s' -
    elif [ "$1" -lt 1024 ]; then printf '%dK' "$1"
    elif [ "$1" -lt 1048576 ]; then printf '%d.%dM' $(($1 / 1024)) $(($1 * 10 / 1024 % 10))
    else printf '%d.%dG' $(($1 / 1048576)) $(($1 * 10 / 1048576 % 10))
    fi
}

# Prints lines of a list (launchd labels, receipts, system extension lines), each with a ? for
# every control character, or "none". Spotlight's workers (com.apple.mdworker.shared.*, they come
# and go all the time) are counted on one line.
listed() {
    awk '
        index($0, "com.apple.mdworker.shared.") == 1 { workers++; next }
        { gsub(/[\001-\037\177]/, "?"); print "    " $0; n++ }
        END {
            if (workers != 0) printf "    %d com.apple.mdworker.shared.* (Spotlight workers: noise)\n", workers
            if (n + workers == 0) print "    none"
        }
    '
}

# --- The report ---------------------------------------------------------------------------

printf 'report.sh %s: only reads; sizes are measured now\n' "$label"
for step in before after gone; do
    [ "$step" != gone ] || [ "$with_gone" = 1 ] || continue
    awk '{ print "  " $0 } NR == 1 { exit }' "$label_dir/$step/summary.txt"
done
if [ "$with_gone" = 0 ] && { [ -e "$gone" ] || [ -L "$gone" ]; }; then
    printf '  gone: not finished (no summary.txt), so left out\n'
fi

printf '\nNew since before (in after, not in before):\n'
comm -13 "$before/files.txt" "$after/files.txt" | fold_paths | show measure

printf '\nWent since before (in before, not in after):\n'
comm -23 "$before/files.txt" "$after/files.txt" | fold_paths | show plain

printf '\nChanged since before (existed before, newer time in after; no folders):\n'
fold_paths "$after/changed.txt" | show plain

for list in launchd.txt pkgs.txt sysext.txt; do
    printf '\nNew in %s:\n' "$list"
    comm -13 "$before/$list" "$after/$list" | listed
    printf 'Went from %s:\n' "$list"
    comm -23 "$before/$list" "$after/$list" | listed
done

if [ "$with_gone" = 1 ]; then
    printf '\nStill there after the uninstall (in gone, not in before):\n'
    comm -13 "$before/files.txt" "$gone/files.txt" | fold_paths | show measure
    for list in launchd.txt pkgs.txt sysext.txt; do
        printf '\nStill in %s after the uninstall:\n' "$list"
        comm -13 "$before/$list" "$gone/$list" | listed
    done
fi
