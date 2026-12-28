"""Builds the Rust printer for the silk golden: python3 build_rust.py <build_dir>.

Mounts upstream rune-audio silk tables/math/resample/nlsf_lpc as modules (inner `//!` docs
turned into `//` so they can be included), adds the golden printers as child modules so they
can read private items, and compiles with rustc. Output binary: <build_dir>/silk_rust.
"""
import json
import os
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
UP = os.path.normpath(os.path.join(HERE, "../../../../upstream/src/crates/rune-audio/src/opus/silk"))
MODS = [("tables", "golden_rust_tables.rs"), ("math", "golden_rust_math.rs"),
        ("resample", "golden_rust_resample.rs"), ("nlsf_lpc", "golden_rust_nlsf.rs")]


def stripped(name):
    with open(os.path.join(UP, name + ".rs"), encoding="utf-8") as f:
        return "".join(("//" + line[3:] if line.startswith("//!") else line) for line in f)


def main():
    build = os.path.abspath(sys.argv[1])
    os.makedirs(build, exist_ok=True)
    parts = ["#![allow(warnings)]", "pub mod rng { include!(%s); }" % json.dumps(os.path.join(HERE, "golden_rust_rng.rs")),
             "pub mod silk {"]
    for mod, golden in MODS:
        parts.append("pub mod %s {\n%s\npub mod golden { use super::*; include!(%s); }\n}"
                     % (mod, stripped(mod), json.dumps(os.path.join(HERE, golden))))
    parts.append("}")
    parts.append("fn main() {")
    for mod, _ in MODS:
        parts.append("    silk::%s::golden::run();" % mod)
    parts.append("}")
    src = os.path.join(build, "silk_main.rs")
    with open(src, "w", encoding="utf-8") as f:
        f.write("\n".join(parts) + "\n")
    subprocess.run(["rustc", "--edition", "2021", "-O", "-A", "warnings", src, "-o",
                    os.path.join(build, "silk_rust")], check=True)


if __name__ == "__main__":
    main()
