# Golden side for lib.rs: prints the names lib.rs re-exports (every `pub use` item), in source
# order, one per line. Reads upstream lib.rs as text (the crate itself needs workspace deps).
# Usage: python3 -I extract_lib_rs.py > rust_out.txt
import re
import sys

LIB_RS = "upstream/src/crates/rune-preview/src/lib.rs"

src = open(LIB_RS, encoding="utf-8").read()
names = []
for m in re.finditer(r"pub use [\w:]+::(\{[^}]*\}|\w+);", src):
    body = m.group(1)
    if body.startswith("{"):
        body = body[1:-1]
    for n in body.split(","):
        n = n.strip()
        if n:
            names.append(n)
for n in names:
    sys.stdout.write(n + "\n")
