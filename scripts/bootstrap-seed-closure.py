#!/usr/bin/env python3
"""Compute the transitive dependency closure of bootstrap seed packages
from the .deb files the builder produced, and print the allowlist.

extract_debs() historically extracted every .deb in the output dir,
including subpackage debs nobody depends on (git-gui/git-gitk drag in
tk -> glib -> python -> the whole X11 stack). This script restricts
extraction to the seed closure so the bootstrap stays slim.

Usage:
  bootstrap-seed-closure.py --debs-dir DIR --seeds a,b,c --out FILE

Debian control parsing: minimal `ar` reader (no external deps), then
tarfile for control.tar.{xz,gz,bz2}. Alternatives (`a | b`) are treated
as edges to every alternative (over-approximation is safe: it can only
include an extra deb, never miss a needed one). Provides: maps virtual
names to the providing package.
"""
import argparse
import io
import os
import sys
import tarfile


def parse_ar(data):
    """Yield (name, bytes) for each member of an ar archive."""
    if not data.startswith(b"!<arch>\n"):
        raise ValueError("not an ar archive")
    off = 8
    long_names = b""
    while off + 60 <= len(data):
        header = data[off:off + 60]
        name = header[0:16].decode("utf-8", "replace").strip()
        try:
            size = int(header[48:58].decode("ascii", "replace").strip() or "0")
        except ValueError:
            break
        body = data[off + 60:off + 60 + size]
        if name == "//":
            long_names = body
        elif name.startswith("#1/"):
            name_len = int(name[3:])
            name = body[:name_len].decode("utf-8", "replace")
            body = body[name_len:]
        elif name.endswith("/") and len(name) > 1:
            name = name[:-1]
        yield name, body
        off += 60 + size + (size & 1)


def read_control(deb_path):
    with open(deb_path, "rb") as f:
        data = f.read()
    for name, body in parse_ar(data):
        if name.startswith("control.tar"):
            with tarfile.open(fileobj=io.BytesIO(body), mode="r:*") as tf:
                for member in tf.getmembers():
                    if member.name in ("./control", "control"):
                        fh = tf.extractfile(member)
                        if fh is not None:
                            return fh.read().decode("utf-8", "replace")
            return ""
    return ""


def parse_control(text):
    fields = {}
    current = None
    for line in text.splitlines():
        if line[:1] in (" ", "\t") and current:
            fields[current] += " " + line.strip()
            continue
        if ":" in line:
            current, value = line.split(":", 1)
            current = current.strip()
            fields[current] = value.strip()
        else:
            current = None
    return fields


def dep_names(depends):
    names = []
    for part in depends.split(","):
        for alt in part.split("|"):
            token = alt.strip().split()[0] if alt.strip() else ""
            token = token.split(":")[0].strip()  # drop arch qualifier
            if token:
                names.append(token)
    return names


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--debs-dir", required=True)
    ap.add_argument("--seeds", required=True, help="comma-separated seed packages")
    ap.add_argument("--out", required=True, help="allowlist output file")
    args = ap.parse_args()

    packages = {}   # name -> [dep names]
    provides = {}   # virtual name -> real package name
    for fname in sorted(os.listdir(args.debs_dir)):
        if not fname.endswith(".deb"):
            continue
        try:
            fields = parse_control(read_control(os.path.join(args.debs_dir, fname)))
        except Exception as e:
            print(f"warning: skipping {fname}: {e}", file=sys.stderr)
            continue
        name = fields.get("Package", "").strip()
        if not name:
            continue
        packages[name] = dep_names(fields.get("Depends", ""))
        for virt in dep_names(fields.get("Provides", "")):
            provides.setdefault(virt, name)

    seeds = [s.strip() for s in args.seeds.split(",") if s.strip()]
    closure = set()
    stack = list(seeds)
    missing = []
    while stack:
        name = stack.pop()
        name = provides.get(name, name)
        if name in closure:
            continue
        if name not in packages:
            missing.append(name)
            continue
        closure.add(name)
        stack.extend(packages[name])

    if missing:
        print(f"warning: closure references missing packages: {sorted(set(missing))}",
              file=sys.stderr)

    with open(args.out, "w") as f:
        for name in sorted(closure):
            f.write(name + "\n")
    print(f"seed closure: {len(closure)} packages from {len(packages)} built debs",
          file=sys.stderr)


if __name__ == "__main__":
    main()
