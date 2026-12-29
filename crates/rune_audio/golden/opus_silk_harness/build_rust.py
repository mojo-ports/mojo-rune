"""Builds the Rust side of the SILK harness: python3 build_rust.py <build_dir> [printer.rs ...].

Mounts upstream rune-audio `opus/range.rs` as `range`, and the silk children (math, tables,
resample, nlsf_lpc, plc, pulses, stereo, decode) under `silk`, with inner `//!` docs turned into
`//` so they can be included. `silk` re-exports `RangeDecoder`, as upstream silk/mod.rs does.

`golden_rust_state.rs` is always mounted as `silk::rand` (random ChannelState generator). Each
extra printer file is mounted under its file stem inside `silk`. `main` calls `silk::rand::run()`
and then `run()` of each extra printer, in argument order. Output binary: <build_dir>/silk_rust.
The Rust RNG is the Lcg in crates/rune_audio/golden/opus_silk_tables/golden_rust_rng.rs.
"""
import json
import os
import re
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
UP = os.path.normpath(os.path.join(HERE, "../../../../upstream/src/crates/rune-audio/src/opus"))
RNG = os.path.join(HERE, "../opus_silk_tables/golden_rust_rng.rs")
RAND = os.path.join(HERE, "golden_rust_state.rs")
SILK_MODS = ["math", "tables", "resample", "nlsf_lpc", "plc", "pulses", "stereo", "decode"]


def stripped(path):
    with open(path, encoding="utf-8") as f:
        text = "".join(("//" + line[3:] if line.startswith("//!") else line) for line in f)
    if os.path.basename(path) == "resample.rs":
        # Resampler's fields are private upstream; the golden generator fills them, so make them pub.
        text = re.sub(r"^    (s_iir|s_fir|delay_buf|fs_in_khz|input_delay|inv_ratio_q16):",
                      r"    pub \1:", text, flags=re.M)
    return text


def main():
    args = sys.argv[1:]
    if not args:
        sys.exit("usage: build_rust.py <build_dir> [printer.rs ...]")
    build = os.path.abspath(args[0])
    printers = [os.path.abspath(p) for p in args[1:]]
    os.makedirs(build, exist_ok=True)
    parts = ["#![allow(warnings)]",
             "pub mod rng { include!(%s); }" % json.dumps(os.path.abspath(RNG)),
             "pub mod range {\n%s\n}" % stripped(os.path.join(UP, "range.rs")),
             "pub mod silk {",
             "pub use crate::range::RangeDecoder;"]
    for mod in SILK_MODS:
        parts.append("pub mod %s {\n%s\n}" % (mod, stripped(os.path.join(UP, "silk", mod + ".rs"))))
    parts.append("pub mod rand { use super::*; include!(%s); }" % json.dumps(RAND))
    stems = []
    for path in printers:
        stem = os.path.splitext(os.path.basename(path))[0]
        stems.append(stem)
        parts.append("pub mod %s { use super::*; include!(%s); }" % (stem, json.dumps(path)))
    parts.append("}")
    parts.append("fn main() {")
    parts.append("    silk::rand::run();")
    for stem in stems:
        parts.append("    silk::%s::run();" % stem)
    parts.append("}")
    src = os.path.join(build, "silk_main.rs")
    with open(src, "w", encoding="utf-8") as f:
        f.write("\n".join(parts) + "\n")
    subprocess.run(["rustc", "--edition", "2021", "-O", "-A", "warnings", src, "-o",
                    os.path.join(build, "silk_rust")], check=True)


if __name__ == "__main__":
    main()
