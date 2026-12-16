#!/bin/bash -p
# snap.sh: the test lab of phase 11 (docs/plan.md). It only READS.
#
# Lists every path under the folders where apps put things, plus the launchd labels, installer
# receipts and system extensions, so snapshots can be compared later. (Homebrew packages show up
# as their folders in /opt/homebrew/Caskroom and Cellar: Homebrew itself is never run.)
#
#   scripts/snap.sh before LABEL     before installing an app
#   scripts/snap.sh after LABEL      after installing, starting, using and quitting it
#   scripts/snap.sh gone LABEL       after uninstalling it
#
# It writes nothing but its own new files in /tmp/tidy-lab/LABEL/STEP/, never overwrites,
# moves or deletes anything (its own files included), and stops if that step folder already
# exists. The hard rules are in docs/plan.md (phase 11); Tests/TidyCoreTests/SnapScriptTests.swift
# checks them and runs this script on fixtures.
#
# Run it in the terminal app that has Full Disk Access (his Terminal), and keep that access
# from 'before' until 'gone'. Otherwise ~/Library/Containers, Group Containers and the like are
# readable in one snapshot and not in the next, and the comparison fills up with differences
# that aren't real.
#
# What it can't see or change (docs/plan.md): reading a folder sets that folder's access time
# (macOS does that; files keep theirs); names with a newline in them break into two lines;
# changed.txt means "modification time newer", so a file replaced with its old time is missed.
#
# Only for that test: SNAP_TEST_DIR=/tmp/tidy-test/ID puts every folder this script uses
# (the home folder, the other folders it lists, the output) inside that test folder.

set -u            # an unset variable is an error, never an empty path
set -C            # noclobber: a plain redirect can never overwrite an existing file
export LC_ALL=C   # byte order when sorting and comparing lists, and a plain a-z in the label check
export PATH=/usr/bin:/bin:/usr/sbin:/sbin   # only the tools of macOS itself, never a look-alike
umask 077         # its files are for him only: they hold the names of all his files

# Stops with a message: a printf format and its arguments.
die() {
    printf 'snap.sh: ' >&2
    printf "$@" >&2
    printf '\n' >&2
    exit 1
}

usage() {
    printf 'usage: scripts/snap.sh before|after|gone LABEL\n' >&2
    printf '  LABEL: only a-z, 0-9 and -, at most 40 characters (e.g. zen, baseline-1)\n' >&2
    printf '  Run it in the terminal with Full Disk Access, and keep that from "before" until "gone":\n' >&2
    printf '  without it, protected folders (~/Library/Containers, ...) differ between snapshots.\n' >&2
    exit 2
}

# A path this script builds on: absolute; no . or .. parts, no // and no / at the end; no
# wildcard characters or backslash (find -path would read those as a pattern).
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

# --- What to do ---------------------------------------------------------------------------

[ $# -eq 2 ] || usage
step=$1
label=$2
case $step in
    before | after | gone) ;;
    *) usage ;;
esac
case $label in
    '' | *[!a-z0-9-]*) usage ;;
esac
[ ${#label} -le 40 ] || usage

[ "$EUID" -ne 0 ] || die 'do not run this as root: your own rights are enough'

# --- Where: the home folder, the other folders it lists, the output -----------------------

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
[ -d "$home" ] || die 'home folder not found: %s' "$home"

# The folders it lists, everything under them.
roots=(
    "$home"
    "$sys/Users/Shared"
    "$sys/Applications"
    "$sys/Library"
    "$sys/usr/local"
    "$sys/opt/homebrew"
    "$sys/private/etc"
    "$sys/private/var/db/receipts"
    "$var/T"
    "$var/C"
    "$var/X"
    "$var/0"
)

# Never listed, nor anything inside: the Trash, iCloud Drive and other cloud folders, and
# Desktop and Documents (iCloud keeps those too; Damba looks after them himself).
skip=(
    -path "$home/.Trash" -o
    -path "$home/Library/Mobile Documents" -o
    -path "$home/Library/CloudStorage" -o
    -path "$home/Desktop" -o
    -path "$home/Documents"
)

label_dir=$base/$label
before=$label_dir/before
out=$label_dir/$step

# A path as it is printed: ~ for the home folder.
shown() {
    if [ "$1" = "$home" ]; then
        printf '~'
    elif [ "${1#"$home"/}" != "$1" ]; then
        printf '~/%s' "${1#"$home"/}"
    else
        printf '%s' "$1"
    fi
}

# $1 must be a folder of his own, not a link. Made (mode 700) when it is not there yet.
own_folder() {
    if [ ! -e "$1" ] && [ ! -L "$1" ]; then
        mkdir -m 700 "$1" || die 'cannot make %s' "$1"
    fi
    [ -d "$1" ] && [ ! -L "$1" ] && [ -O "$1" ] || die '%s is not a folder of yours, or it is a link: stopped' "$1"
}

# --- The step folder (new, or stop) -------------------------------------------------------

if [ "$step" != before ]; then
    [ -f "$before/summary.txt" ] && [ -f "$before/marker" ] && [ -f "$before/files.txt" ] ||
        die 'no finished "before" for %s in %s: run scripts/snap.sh before %s first' "$label" "$before" "$label"
fi
own_folder "$base"
own_folder "$label_dir"
if [ -e "$out" ] || [ -L "$out" ]; then
    [ -f "$out/summary.txt" ] ||
        die '%s is from a run that did not finish (no summary.txt), so nothing was done. Remove that folder yourself, then run this step again.' "$out"
    die '%s already exists, so nothing was done: pick a new label' "$out"
fi
mkdir -m 700 "$out" || die 'cannot make %s' "$out"

start=$SECONDS
: > "$out/errors.txt" || die 'cannot write in %s' "$out"

printf 'snap.sh %s %s: writing to %s\n' "$step" "$label" "$out"

# --- Queries (first, so whatever they write themselves is in files.txt of every snapshot) -

printf 'Queries: launchd labels, installer receipts, system extensions\n'
launchctl list 2>>"$out/errors.txt" | awk -F '\t' 'NR != 1 { print $3 }' |
    sort -T "$out" > "$out/launchd.txt" || die 'cannot write %s' "$out/launchd.txt"
pkgutil --pkgs 2>>"$out/errors.txt" |
    sort -T "$out" > "$out/pkgs.txt" || die 'cannot write %s' "$out/pkgs.txt"
systemextensionsctl list 2>>"$out/errors.txt" |
    sort -T "$out" > "$out/sysext.txt" || die 'cannot write %s' "$out/sysext.txt"

# --- Every path ---------------------------------------------------------------------------

printf 'Listing every path, per folder (unreadable folders go to errors.txt):\n'
for root in "${roots[@]}"; do
    t=$SECONDS
    if [ -d "$root" ]; then
        # awk passes every path on (to be sorted) and shows how many on the terminal.
        find -P -x "$root" \( "${skip[@]}" \) -prune -o -print 2>>"$out/errors.txt" |
            awk '{ print } END { printf "  %9d paths", NR > "/dev/stderr" }'
        printf ' %6d s  %s\n' $((SECONDS - t)) "$(shown "$root")" >&2
    else
        printf 'not found: %s\n' "$root" >> "$out/errors.txt"
        printf '  %-24s  %s\n' 'not found' "$(shown "$root")" >&2
    fi
done | sort -T "$out" > "$out/files.txt" || die 'listing failed: %s is not finished' "$out"

if [ "$step" = before ]; then
    # Written after the listing, so its modification time is the end of before: whatever
    # macOS touched while this run was listing does not show up as changed in after.
    date '+%Y-%m-%d %H:%M:%S' > "$out/marker" || die 'cannot write %s' "$out/marker"
fi

# --- after: existing files changed since before -------------------------------------------

if [ "$step" = after ]; then
    printf 'Files changed since before (a second, faster pass)\n'
    for root in "${roots[@]}"; do
        [ -d "$root" ] || continue
        # The same folders as above: their permission errors are already in errors.txt.
        # No folders (! -type d): their time changes whenever something inside comes or goes,
        # and files.txt already shows that. Files and links stay.
        find -P -x "$root" \( "${skip[@]}" \) -prune -o ! -type d -newer "$before/marker" -print 2>/dev/null
    done | sort -T "$out" | comm -12 "$before/files.txt" - > "$out/changed.txt" ||
        die 'comparing failed: %s is not finished' "$out"
fi

# --- Summary (its file also marks the step as finished) -----------------------------------

count() { awk 'END { print NR }' "$1"; }

seconds=$((SECONDS - start))
summary=$(
    printf 'snap.sh %s %s: %s, %d s\n' "$step" "$label" "$(date '+%Y-%m-%d %H:%M')" "$seconds"
    printf '  files.txt          %9d paths\n' "$(count "$out/files.txt")"
    if [ "$step" = after ]; then
        printf '  changed.txt        %9d paths (existed before, changed since; no folders)\n' "$(count "$out/changed.txt")"
    fi
    printf '  launchd.txt        %9d labels\n' "$(count "$out/launchd.txt")"
    printf '  pkgs.txt           %9d receipts\n' "$(count "$out/pkgs.txt")"
    printf '  sysext.txt         %9d lines\n' "$(count "$out/sysext.txt")"
    printf '  errors.txt         %9d lines (unreadable folders are normal)\n' "$(count "$out/errors.txt")"
    printf '  size of the folder %9s\n' "$(du -sh "$out" | awk '{ print $1 }')"
)
printf '%s\n' "$summary" > "$out/summary.txt" || die 'cannot write %s' "$out/summary.txt"
printf '\n%s\n' "$summary"

if [ "$step" = before ]; then
    printf '\nNow install, start, use and quit the app. Then: scripts/snap.sh after %s\n' "$label"
fi
