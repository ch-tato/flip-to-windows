#!/usr/bin/env python3
"""Swap Noctalia's "Lock & Suspend" session button for a "Flip" button, or back.

Usage: noctalia-session.py add|remove|status <config.toml>

'add' turns the [[shell.session.actions]] entry with action = "lock_and_suspend"
into a custom command button that runs flip-to-windows. 'remove' turns it back.
Only those lines are touched; everything else in the file stays as it is.
A timestamped backup is written next to the file before any change.
"""
import re
import shutil
import sys
import time

COMMAND = "sudo /usr/local/bin/flip-to-windows"
EXTRA_KEYS = ("command", "label", "glyph")
HEADER = re.compile(r"^\s*\[\[\s*shell\.session\.actions\s*\]\]\s*$")
ANY_HEADER = re.compile(r"^\s*\[")
KEY = re.compile(r"^(\s*)([A-Za-z_]+)\s*=\s*(.*?)\s*$")


def blocks(lines):
    """Yield (start, end) line ranges of each session-action entry."""
    i = 0
    while i < len(lines):
        if HEADER.match(lines[i]):
            j = i + 1
            while j < len(lines) and not ANY_HEADER.match(lines[j]):
                j += 1
            yield i, j
            i = j
        else:
            i += 1


def keys(lines, start, end):
    out = {}
    for k in range(start + 1, end):
        m = KEY.match(lines[k])
        if m:
            out[m.group(2)] = (k, m.group(1), m.group(3))
    return out


def find(lines, pred):
    for s, e in blocks(lines):
        kv = keys(lines, s, e)
        if pred(kv):
            return s, e, kv
    return None


def is_flip(kv):
    return "command" in kv and "flip-to-windows" in kv["command"][2]


def is_lock_suspend(kv):
    return "action" in kv and kv["action"][2].strip("\"'") == "lock_and_suspend"


def backup(path):
    dst = f"{path}.bak-flip-to-windows-{time.strftime('%Y%m%d-%H%M%S')}"
    shutil.copy2(path, dst)
    return dst


def add(path, lines):
    if find(lines, is_flip):
        print("Flip button already present.")
        return 0
    hit = find(lines, is_lock_suspend)
    if not hit:
        print("No 'lock_and_suspend' entry found in the session menu config.\n"
              "Add a Flip button by hand (see README, 'Noctalia session menu').")
        return 1
    s, e, kv = hit
    k, indent, _ = kv["action"]
    drop = {kv[x][0] for x in EXTRA_KEYS if x in kv}
    new = []
    for n in range(s, e):
        if n in drop:
            continue
        if n == k:
            new += [f'{indent}action = "command"\n',
                    f'{indent}command = "{COMMAND}"\n',
                    f'{indent}label = "Flip"\n',
                    f'{indent}glyph = "brand-windows-filled"\n']
        else:
            new.append(lines[n])
    print("Backup:", backup(path))
    write(path, lines[:s] + new + lines[e:])
    print("Session menu: 'Lock & Suspend' replaced by 'Flip'.")
    return 0


def remove(path, lines):
    hit = find(lines, is_flip)
    if not hit:
        print("No Flip button found; nothing to remove.")
        return 0
    s, e, kv = hit
    k, indent, _ = kv["action"]
    drop = {kv[x][0] for x in EXTRA_KEYS if x in kv}
    new = []
    for n in range(s, e):
        if n in drop:
            continue
        new.append(f'{indent}action = "lock_and_suspend"\n' if n == k else lines[n])
    print("Backup:", backup(path))
    write(path, lines[:s] + new + lines[e:])
    print("Session menu: 'Flip' replaced by 'Lock & Suspend'.")
    return 0


def write(path, lines):
    with open(path, "w") as f:
        f.writelines(lines)


def main():
    if len(sys.argv) != 3 or sys.argv[1] not in ("add", "remove", "status"):
        sys.exit(__doc__)
    cmd, path = sys.argv[1], sys.argv[2]
    with open(path) as f:
        lines = f.readlines()
    if lines and not lines[-1].endswith("\n"):
        lines[-1] += "\n"
    if cmd == "status":
        print("present" if find(lines, is_flip) else "absent")
        return 0
    return add(path, lines) if cmd == "add" else remove(path, lines)


if __name__ == "__main__":
    sys.exit(main())
