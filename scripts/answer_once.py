"""A real run by the agent, only as Damba's exception (docs/rules.md): runs `taydic leftovers fastfetch` in a
pseudo-terminal, Enter in the review list, then answers every question "n", except the one question whose plan lists
exactly the items in EXPECTED (in exactly those folders) and asks exactly QUESTION. Anything unexpected or a timeout:
stop, and taydic reads end of input = No.

For another exception, first send Damba the exact list and get his yes to it; then edit the command (in `os.execv`),
HEADING, QUESTION and EXPECTED to exactly what a dry run of that command shows. Used once so far: 2026-12-18,
fastfetch's 4 cache items (651 KB), `~/.config/fastfetch` answered n.

usage: python3 -I scripts/answer_once.py .build/release/taydic [--dry-run]
"""
import fcntl, os, pty, re, select, struct, sys, termios, time

ANSI = re.compile(rb"\x1b\[[0-9;?]*[A-Za-z]|\x1b[()][A-Za-z0-9]|\x1b[=>]")
ENTER_ALT, LEAVE_ALT = b"\x1b[?1049h", b"\x1b[?1049l"
HEADING = "Homebrew's download of fastfetch, asked separately (brew keeps it in its cache after the uninstall):"
QUESTION = "Move 4 items, 651 KB to the Trash? (y/N)"
CACHE, DOWNLOADS = "~/Library/Caches/Homebrew/", "~/Library/Caches/Homebrew/downloads/"
EXPECTED = {
    (CACHE, "fastfetch--2.73.0"),
    (CACHE, "fastfetch_bottle_manifest--2.73.0"),
    (DOWNLOADS, "c3fd4ec6d290ce7874a50b24cd41908a90c2da3864d03cc4f0548970c06001cd--fastfetch--2.73.0.arm64_golden_gate.bottle.tar.gz"),
    (DOWNLOADS, "7aa8c78e18b25474afd69a80e19eeb52c232bea23242127231d44d3b2acaeb38--fastfetch-2.73.0.bottle_manifest.json"),
}
ITEM = re.compile(r"^\s+[0-9.,]+ (?:B|KB|MB|GB|TB)  (.+)$")
FOLDER = re.compile(r"^  (\S.*/)$")

taydic, rest = sys.argv[1], sys.argv[2:]
pid, fd = pty.fork()
if pid == 0:
    fcntl.ioctl(0, termios.TIOCSWINSZ, struct.pack("HHHH", 50, 200, 0, 0))
    os.environ["TERM"] = "xterm-256color"
    os.execv(taydic, [taydic, "leftovers", "fastfetch"] + rest)

out = b""
def pump(seconds, until=lambda: False):
    """Reads taydic's output for up to `seconds`, or until `until()`; False when taydic is done."""
    global out
    end = time.time() + seconds
    while time.time() < end and not until():
        ready, _, _ = select.select([fd], [], [], 0.05)
        if ready:
            try:
                data = os.read(fd, 1 << 16)
            except OSError:
                return False
            if not data:
                return False
            out += data
    return True

def plain(data):
    return ANSI.sub(b"", data).decode("utf-8", "replace").replace("\r\n", "\n").replace("\r", "")

def stop(reason):
    print("STOPPED:", reason)
    os.close(fd)  # taydic reads end of input: No
    os.waitpid(pid, 0)
    print(plain(out[out.rfind(LEAVE_ALT) + len(LEAVE_ALT):] if LEAVE_ALT in out else out))
    sys.exit(1)

# 1. The review list: wait for it, then Enter (continue with what's ticked).
pump(30, lambda: ENTER_ALT in out and b"Leftovers of" in out)
if ENTER_ALT not in out:
    stop("no review list")
time.sleep(0.5)
os.write(fd, b"\r")
pump(30, lambda: LEAVE_ALT in out)
if LEAVE_ALT not in out:
    stop("review list didn't close")
answered = out.rfind(LEAVE_ALT) + len(LEAVE_ALT)
answers = []

# 2. Every question: "n", except the expected one.
while True:
    # taydic ends each question with a space: strip it before looking.
    alive = pump(20, lambda: plain(out[answered:]).rstrip().endswith(("(y/N)", "N = none (Enter)")))
    text = plain(out[answered:])
    if not alive:
        break
    last = text.rstrip(" ").split("\n")[-1].strip()
    if not (last.endswith("(y/N)") or last.endswith("N = none (Enter)")):
        stop("timeout, no question")
    answer = b"n"
    if last == QUESTION and HEADING in text:
        block = text[text.index(HEADING) + len(HEADING):].split("\n")
        folder, seen, other = None, set(), []
        for line in block[:-1]:
            if FOLDER.match(line):
                folder = FOLDER.match(line).group(1)
            elif ITEM.match(line):
                seen.add((folder, ITEM.match(line).group(1)))
            elif line.strip() and not line.startswith("Move to the Trash: 4 items, 651 KB"):
                other.append(line)
        if seen == EXPECTED and not other:
            answer = b"y"
        else:
            print("NOT the expected plan, answering n:", sorted(seen ^ EXPECTED), other)
    answers.append((last, answer.decode()))
    time.sleep(0.5)  # taydic throws typed-ahead input away right after the question shows
    os.write(fd, answer + b"\r")
    answered = len(out)

os.waitpid(pid, 0)
print(plain(out[out.rfind(LEAVE_ALT) + len(LEAVE_ALT):]))
print("ANSWERS:", answers)
