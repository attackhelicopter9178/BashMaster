#!/usr/bin/env python3
"""End-to-end tests for the opt-in ghost acceptance keys.

The normal test suite is pure Bash. Ghost text is drawn by a `bind -x` helper
after readline redraws, so these tests need a real PTY and a small terminal
screen renderer; both are provided by the Python 3 standard library.

Run directly:

    python3 tests/test_accept_keys.py

Requires Bash 4.0+ (the autocomplete plugin disables itself on older shells).
It installs BashMaster into a temporary HOME, so it never touches the real
~/.bashrc or ~/.bashmaster.
"""

import fcntl
import os
import pty
import re
import select
import shutil
import signal
import struct
import subprocess
import sys
import tempfile
import termios
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
ROWS, COLS = 40, 120


class Screen:
    """Minimal ANSI screen buffer; marks SGR 38;5;244 cells as ghost text."""

    def __init__(self):
        self.g = [[" "] * COLS for _ in range(ROWS)]
        self.dim = [[False] * COLS for _ in range(ROWS)]
        self.r = 0
        self.c = 0
        self.sgr_dim = False

    def _clear_row(self, r):
        self.g[r] = [" "] * COLS
        self.dim[r] = [False] * COLS

    def feed(self, data):
        text = data.decode("utf-8", "replace")
        i = 0
        while i < len(text):
            ch = text[i]
            if ch == "\x1b":
                if i + 1 < len(text) and text[i + 1] == "[":
                    m = re.match(r"\x1b\[([0-9;?]*)([A-Za-z])", text[i:])
                    if m:
                        params, cmd = m.group(1), m.group(2)
                        nums = [
                            int(x)
                            for x in params.replace("?", "").split(";")
                            if x.isdigit()
                        ]
                        n = nums[0] if nums else 1
                        if cmd == "K":
                            for c in range(self.c, COLS):
                                self.g[self.r][c] = " "
                                self.dim[self.r][c] = False
                        elif cmd == "D":
                            self.c = max(0, self.c - n)
                        elif cmd == "C":
                            self.c = min(COLS - 1, self.c + n)
                        elif cmd == "A":
                            self.r = max(0, self.r - n)
                        elif cmd == "B":
                            self.r = min(ROWS - 1, self.r + n)
                        elif cmd == "G":
                            self.c = max(0, n - 1)
                        elif cmd == "H":
                            self.r = (nums[0] - 1) if nums else 0
                            self.c = (nums[1] - 1) if len(nums) > 1 else 0
                        elif cmd == "J":
                            for rr in range(ROWS):
                                self._clear_row(rr)
                        elif cmd == "m":
                            if "38;5;244" in params:
                                self.sgr_dim = True
                            elif params in ("0", "", "00"):
                                self.sgr_dim = False
                        i += len(m.group(0))
                        continue
                elif i + 1 < len(text) and text[i + 1] == "]":
                    j = i + 2
                    while j < len(text) and text[j] != "\x07":
                        j += 1
                    i = j + 1
                    continue
                i += 2
                continue
            elif ch == "\r":
                self.c = 0
            elif ch == "\n":
                self.r = min(ROWS - 1, self.r + 1)
            elif ch == "\b":
                self.c = max(0, self.c - 1)
            elif ord(ch) >= 32:
                if self.c >= COLS:
                    self.c = 0
                    self.r = min(ROWS - 1, self.r + 1)
                self.g[self.r][self.c] = ch
                self.dim[self.r][self.c] = self.sgr_dim
                self.c += 1
            i += 1

    def last_marked(self):
        for r in range(ROWS - 1, -1, -1):
            out = ""
            ghost = False
            for c in range(COLS):
                d = self.dim[r][c]
                if d and not ghost:
                    out += "⟦"
                    ghost = True
                if not d and ghost:
                    out += "⟧"
                    ghost = False
                out += self.g[r][c]
            if ghost:
                out += "⟧"
            line = out.rstrip()
            if line:
                return line
        return ""

    def text(self):
        return "\n".join("".join(row).rstrip() for row in self.g)


def plain(line):
    return re.sub(r"⟦.*?⟧", "", line)


def bash_major():
    try:
        out = subprocess.check_output(
            ["bash", "-c", 'echo "${BASH_VERSINFO[0]}"'], text=True
        ).strip()
        return int(out)
    except (OSError, ValueError, subprocess.CalledProcessError):
        return 0


def setup_home(tmp):
    home = os.path.join(tmp, "home")
    os.makedirs(home)
    env = dict(os.environ, HOME=home)
    subprocess.run(
        ["bash", str(ROOT / "install.sh")],
        cwd=str(ROOT),
        env=env,
        check=True,
        stdout=subprocess.DEVNULL,
    )
    cli = os.path.join(home, ".bashmaster", "bashmaster.sh")
    subprocess.run(
        ["bash", cli, "autocomplete", "ghost", "on"],
        env=env,
        check=True,
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
    )
    conf = Path(home) / ".bashmaster" / "config" / "bm.conf"
    text = conf.read_text(encoding="utf-8")
    if not re.search(r'^AUTOCOMPLETE_GHOST="?1"?$', text, re.M):
        raise RuntimeError("ghost mode was not written to config")
    return home


def run_cases(home):
    env = dict(
        os.environ,
        HOME=home,
        TERM="xterm-256color",
        COLUMNS=str(COLS),
        LINES=str(ROWS),
        PS1="bash$ ",
    )
    pid, fd = pty.fork()
    if pid == 0:
        os.execvpe("bash", ["bash", "-i"], env)
    fcntl.ioctl(fd, termios.TIOCSWINSZ, struct.pack("HHHH", ROWS, COLS, 0, 0))
    scr = Screen()
    failures = 0

    def send(s):
        os.write(fd, s.encode())

    def pump(seconds=0.7):
        end = time.time() + seconds
        while time.time() < end:
            r, _, _ = select.select([fd], [], [], 0.05)
            if not r:
                continue
            try:
                data = os.read(fd, 65536)
            except OSError:
                break
            if not data:
                break
            scr.feed(data)

    def check(name, ok, detail=""):
        nonlocal failures
        if ok:
            print("PASS %s" % name)
        else:
            failures += 1
            print("FAIL %s%s" % (name, (": " + detail) if detail else ""))

    try:
        pump(1.3)
        cases = [
            ("right-arrow", "\x1b[C", "echo ACCEPT_RIGHT", "echo ACCEPT_RIG", "HT", "ACCEPT_RIGHT"),
            ("right-app", "\x1bOC", "echo ACCEPT_APP", "echo ACCEPT_AP", "P", "ACCEPT_APP"),
            ("end", "\x1b[F", "echo ACCEPT_END", "echo ACCEPT_EN", "D", "ACCEPT_END"),
            ("end-app", "\x1bOF", "echo ACCEPT_ENDAPP", "echo ACCEPT_ENDAP", "P", "ACCEPT_ENDAPP"),
            ("end-csi4", "\x1b[4~", "echo ACCEPT_CSI4", "echo ACCEPT_CSI", "4", "ACCEPT_CSI4"),
            ("end-csi8", "\x1b[8~", "echo ACCEPT_CSI8", "echo ACCEPT_CSI", "8", "ACCEPT_CSI8"),
        ]
        for name, key, full, prefix, suffix, outword in cases:
            send("history -s %r\n" % full)
            pump(0.35)
            send(prefix)
            pump(0.9)
            before = scr.last_marked()
            check(name + " ghost", ("⟦%s⟧" % suffix) in before, before)
            send(key)
            pump(0.5)
            after = scr.last_marked()
            check(
                name + " accept",
                plain(after).strip().endswith(full) and "⟦" not in after,
                after,
            )
            send("\r")
            pump(0.6)
            check(name + " run", outword in scr.text())
            send("\x15")
            pump(0.3)

        send("echo NOMATCH_XYZ")
        pump(0.7)
        send("\x1b[C")
        pump(0.4)
        line = plain(scr.last_marked()).strip()
        check("no-ghost right-arrow is a no-op", line.endswith("echo NOMATCH_XYZ"), line)
        send("\x15")
        pump(0.3)

        send("history -s 'echo ACCEPT_MID'\n")
        pump(0.35)
        send("echo ACCEPT_MI")
        pump(0.9)
        send("\x1b[D")
        pump(0.3)
        send("\x1b[C")
        pump(0.4)
        line = plain(scr.last_marked()).strip()
        check("mid-line right-arrow does not accept", line.endswith("echo ACCEPT_MI"), line)
        send("\x03")
        pump(0.2)

        # Regression: turning ghost off from another process and re-sourcing
        # .bashrc must remove the already-installed ghost bindings. Before the
        # fix, _BM_AG_ON was reset to 0 on reload, startup never disabled the
        # stale bindings, and the ghost kept painting while status said off.
        cli = os.path.join(home, ".bashmaster", "bashmaster.sh")
        subprocess.run(
            ["bash", cli, "autocomplete", "ghost", "off"],
            env=dict(os.environ, HOME=home),
            check=True,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
        )
        send("source ~/.bashrc\n")
        pump(0.8)
        send("printf 'AGK=%s\\n' \"$(bind -X | grep -c _bm_ag_k)\"\n")
        pump(0.6)
        check(
            "ghost off after reload removes bindings",
            "AGK=0" in scr.text(),
            scr.text()[-200:],
        )
        send("history -s 'git push origin main'\n")
        pump(0.35)
        send("git pu")
        pump(0.9)
        line = scr.last_marked()
        check(
            "ghost off after reload paints nothing",
            "⟦" not in line and line.strip().endswith("git pu"),
            line,
        )
        send("\x15")
        pump(0.3)
        send("\x03")
        pump(0.2)
    finally:
        try:
            send("exit\n")
            pump(0.2)
        except OSError:
            pass
        try:
            os.close(fd)
        except OSError:
            pass
        for _ in range(20):
            try:
                done, _ = os.waitpid(pid, os.WNOHANG)
            except ChildProcessError:
                done = pid
            if done:
                break
            time.sleep(0.1)
        else:
            try:
                os.kill(pid, signal.SIGKILL)
            except OSError:
                pass

    return failures == 0


def main():
    if bash_major() < 4:
        print("SKIP: ghost acceptance keys require Bash 4.0+")
        return 0
    if not hasattr(os, "openpty"):
        print("SKIP: PTY support is unavailable on this platform")
        return 0

    tmp = tempfile.mkdtemp(prefix="bashmaster-accept-")
    try:
        home = setup_home(tmp)
        ok = run_cases(home)
        if ok:
            print("RESULT: PASS (ghost acceptance keys)")
            return 0
        print("RESULT: FAIL (ghost acceptance keys)")
        return 1
    except Exception as exc:  # noqa: BLE001 - report a clean CI failure
        print("ERROR: %s" % exc)
        return 1
    finally:
        shutil.rmtree(tmp, ignore_errors=True)


if __name__ == "__main__":
    sys.exit(main())
