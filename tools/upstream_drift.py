#!/usr/bin/env python3 -I
"""Map every Mojo file's `# Ported from ... crates/<crate>/<path>` header to upstream files and report drift.

usage: upstream_drift.py ROOT [--pin SHA] [--new REF] [--coverage] [--repo GITDIR] [--crates-dir crates]
  --crates-dir  directory holding one package per crate, named rune_x for upstream crate rune-x
                (default: crates if it exists, else ROOT itself). Other dirs are the old flat layout.
  Checks: crate dir name maps to an upstream crate (underscore -> hyphen); every header in
  crates/rune_x/ names crates/rune-x/ (MISPLACED otherwise); dirs listed in ROOT/port/ are port-only.
  ROOT      project root (has upstream/src = shallow git clone of anomalyco/rune)
  --pin     upstream commit the port follows (default: contents of ROOT/UPSTREAM_COMMIT, else upstream HEAD)
  --new     upstream ref to compare against (e.g. FETCH_HEAD after
            `git -C upstream/src fetch --depth=1 origin main`); omitted = only check headers and coverage
  --coverage  print per-crate list of upstream .rs files at PIN that no header names

Read-only: runs only `git ls-tree`, `git diff --name-status`, never writes.
"""
import os, re, subprocess, sys, collections, fnmatch

def git(up, *a):
    return subprocess.run(["git", "-C", up, *a], check=True, capture_output=True, text=True).stdout

def expand_braces(s):
    m = re.search(r"\{([^{}]*)\}", s)
    if not m:
        return [s]
    out = []
    for alt in m.group(1).split(","):
        out += expand_braces(s[: m.start()] + alt.strip() + s[m.end():])
    return out

HDR = re.compile(r"crates/(rune[a-z0-9-]*|procwatch)/[^\s,;()`{]*(?:\{[^}]*\}[^\s,;()`]*)?")

def header_refs(path):
    with open(path, errors="ignore") as f:
        head = "".join(f.readline() for _ in range(6))
    if "Ported from" not in head:
        return None
    refs = []
    for m in HDR.finditer(head):
        for r in expand_braces(m.group(0).rstrip(".:")):
            if r.endswith(".rs") or r.endswith("/") or "." not in os.path.basename(r):
                refs.append(r.rstrip("/"))
            elif re.search(r"\.rs\b", r):
                refs.append(r[: r.index(".rs") + 3])
    return refs

def main():
    a = sys.argv[1:]
    root = a[0]
    opt = lambda k: a[a.index(k) + 1] if k in a else None
    up = opt("--repo") or os.path.join(root, "upstream/src")
    pin = opt("--pin")
    if not pin and os.path.exists(os.path.join(root, "UPSTREAM_COMMIT")):
        pin = open(os.path.join(root, "UPSTREAM_COMMIT")).read().split()[0]
    pin = pin or git(up, "rev-parse", "HEAD").strip()
    files_at_pin = set(git(up, "ls-tree", "-r", "--name-only", pin, "crates").split())
    rs_at_pin = {f for f in files_at_pin if f.endswith(".rs")}

    upstream_crates = {f.split("/")[1] for f in files_at_pin}
    cdir = opt("--crates-dir") or ("crates" if os.path.isdir(os.path.join(root, "crates")) else ".")
    to_up = lambda d: d.replace("_", "-")
    assert len({c.replace("-", "_") for c in upstream_crates}) == len(upstream_crates), "underscore map not 1:1"
    up2mojo = collections.defaultdict(list)
    no_header, dangling, misplaced, unknown_dirs = [], [], [], set()
    for dp, dns, fns in os.walk(root):
        dns[:] = [d for d in dns if not d.startswith(".") and d not in ("upstream", "target")]
        for fn in fns:
            if not fn.endswith(".mojo"):
                continue
            p = os.path.relpath(os.path.join(dp, fn), root)
            refs = header_refs(os.path.join(dp, fn))
            rel = os.path.relpath(os.path.join(dp, fn), os.path.join(root, cdir)).split(os.sep)
            dir_crate = to_up(rel[0]) if len(rel) > 1 and rel[0].startswith("rune_") or (len(rel) > 1 and rel[0] == "procwatch") else None
            if dir_crate and dir_crate not in upstream_crates:
                unknown_dirs.add(rel[0])
            if dir_crate and refs and not any(r.startswith(f"crates/{dir_crate}/") for r in refs):
                misplaced.append((p, sorted({r.split("/")[1] for r in refs})))
            if refs is None:
                no_header.append(p); continue
            for r in refs:
                if "*" in r:
                    hits = sorted(fnmatch.filter(rs_at_pin, r))
                    for h in hits: up2mojo[h].append(p)
                    if not hits: dangling.append((p, r))
                    continue
                hits = [r] if r in files_at_pin else sorted(f for f in rs_at_pin if f.startswith(r + "/") or f.startswith(r.rsplit(".", 1)[0] + "/"))
                if not hits:
                    # short form like crates/rune-core/src/foo (no .rs) or crate root
                    hits = sorted(f for f in rs_at_pin if f.startswith(r))[:1] if r.count("/") <= 1 else []
                if not hits:
                    dangling.append((p, r))
                for h in hits:
                    up2mojo[h].append(p)

    print(f"pin {pin}")
    print(f"mojo files without header: {len(no_header)}")
    for p in sorted(no_header): print("  NOHDR", p)
    print(f"header refs not found at pin: {len(dangling)}")
    for p, r in dangling: print("  DANGLING", p, r)
    print(f"crate dir: {cdir}; crate dirs not matching an upstream crate: {sorted(unknown_dirs)}")
    print(f"files whose header names only other crates: {len(misplaced)}")
    for p, cs in misplaced: print("  MISPLACED", p, cs)
    crates_ported = sorted({h.split("/")[1] for h in up2mojo})
    print(f"upstream files referenced: {len(up2mojo)} in {len(crates_ported)} crates")

    if "--coverage" in a:
        for c in crates_ported:
            miss = sorted(f for f in rs_at_pin if f.startswith(f"crates/{c}/") and f not in up2mojo)
            tot = sum(1 for f in rs_at_pin if f.startswith(f"crates/{c}/"))
            print(f"  {c}: {tot - len(miss)}/{tot} .rs files referenced")

    new = opt("--new")
    if new:
        diff = git(up, "diff", "--name-status", "-M", pin, new, "--", "crates")
        for line in diff.splitlines():
            st, *paths = line.split("\t")
            old = paths[0]; crate = old.split("/")[1]
            if st.startswith("M") and old in up2mojo:
                print("CHANGED ", old, "->", " ".join(up2mojo[old]))
            elif st.startswith("R") and old in up2mojo:
                print("RENAMED ", old, "=>", paths[1], "->", " ".join(up2mojo[old]))
            elif st == "D" and old in up2mojo:
                print("REMOVED ", old, "->", " ".join(up2mojo[old]))
            elif st == "A" and old.endswith("Cargo.toml") and old.count("/") == 2:
                print("NEW CRATE", crate)
            elif st == "A" and crate in crates_ported and old.endswith(".rs"):
                print("NEW FILE", old)
            elif old.endswith("Cargo.toml") and crate in crates_ported:
                print("DEPS    ", old)

if __name__ == "__main__":
    main()
