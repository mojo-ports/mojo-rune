# Generates icons.tsv, the shared input of the icons-compile golden (Rust printer and Mojo driver).
# Usage: python3 -I make_icons.py
# Source: the bundled icon string tables of upstream themes/opencode (src/*.rs, src/*/catalog.rs):
# every `Icon { name, view, body }` literal, with bodies read from raw strings (r#"..."#, r##"..."##)
# or from the `static_body!(NAME, br##"..."##)` byte tables they refer to, and the struct-update
# aliases `Icon { name, ..BASE }` that take view and body from BASE.
# Row format (TAB separated): name, view as 8 hex digits of the f32 bits, px, color RGBA as 8 hex digits,
# stroke scale in thousandths, body. Each icon is emitted at three settings.
import os
import re
import struct

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.abspath(os.path.join(HERE, "..", "..", "..", ".."))
SRC = os.path.join(REPO, "upstream", "src", "themes", "opencode", "src")
OUT = os.path.join(HERE, "icons.tsv")

SETTINGS = [(16, "336699ff", 1000), (24, "00000080", 1500), (20, "ff0000ff", 1000)]

STATIC_BODY_RE = re.compile(r"static_body!\(\s*(\w+)\s*,\s*")
ICON_RE = re.compile(r"static\s+(\w+)\s*:\s*Icon\s*=\s*Icon\s*\{\s*name:\s*\"([^\"]*)\"\s*,\s*view:\s*([0-9.]+)\s*,\s*body:\s*")
ALIAS_RE = re.compile(r"static\s+(\w+)\s*:\s*Icon\s*=\s*Icon\s*\{\s*name:\s*\"([^\"]*)\"\s*,\s*\.\.(\w+)\s*\}")
BODY_REF_RE = re.compile(r"(\w+)\s*\}")


def read_literal(text, pos):
    """Reads an r#"..."# or br##"..."## literal starting at pos; returns (content, end) or None."""
    m = re.match(r"b?r(#*)\"", text[pos:])
    if not m:
        return None
    close = '"' + m.group(1)
    start = pos + m.end()
    end = text.index(close, start)
    return text[start:end], end + len(close)


def rs_files():
    out = []
    for root, dirs, files in os.walk(SRC):
        dirs.sort()
        for f in sorted(files):
            if f.endswith(".rs") and f != "tests.rs":
                out.append(os.path.join(root, f))
    return out


def view_hex(view):
    return "%08x" % struct.unpack(">I", struct.pack(">f", float(view)))[0]


def main():
    entries = []  # (rel path, name, view_hex, body) in source order
    for path in rs_files():
        text = open(path, encoding="utf-8").read()
        rel = os.path.relpath(path, SRC)
        statics = {}
        for m in STATIC_BODY_RE.finditer(text):
            lit = read_literal(text, m.end())
            assert lit is not None, (path, m.group(1))
            statics[m.group(1)] = lit[0]
        icons = {}
        for m in ICON_RE.finditer(text):
            ident, name, view = m.group(1), m.group(2), m.group(3)
            pos = m.end()
            ref = re.match(r"(\w+)\s*,?\s*\}", text[pos:])
            if ref and ref.group(1) in statics:
                body = statics[ref.group(1)]
            else:
                lit = read_literal(text, pos)
                assert lit is not None, (path, name)
                body = lit[0]
            assert "\t" not in body and "\n" not in body, name
            icons[ident] = (name, view_hex(view), body)
            entries.append((rel, ident, name, icons[ident][1], body))
        for m in ALIAS_RE.finditer(text):
            ident, name, base = m.group(1), m.group(2), m.group(3)
            assert base in icons, (path, base)
            entries.append((rel, ident, name, icons[base][1], icons[base][2]))
    lines = []
    for rel, ident, name, vhex, body in entries:
        for px, color, scale in SETTINGS:
            lines.append("\t".join([rel + ":" + name, vhex, str(px), color, str(scale), body]))
    with open(OUT, "w", encoding="utf-8", newline="\n") as f:
        f.write("\n".join(lines) + "\n")
    print("icons:", len(entries), "rows:", len(lines))


if __name__ == "__main__":
    main()
