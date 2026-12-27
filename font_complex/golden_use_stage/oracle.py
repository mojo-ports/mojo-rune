"""Prepare the private Rune routing functions and their inputs for rustc."""

from itertools import product
from pathlib import Path
import re
import sys


output = Path(sys.argv[1])
font = Path("upstream/src/crates/rune-font/src")
complex_dir = font / "ot/complex"
use = (complex_dir / "use_shaper/mod.rs").read_text()
be = (font / "be.rs").read_text()
complex_source = (complex_dir / "mod.rs").read_text()


def extract(source, signature):
    # Top-level items have their closing brace at column zero.
    start = source.index(signature)
    end = source.index("\n}", start)
    return source[start:end + 2]


items = [
    extract(use, "pub(crate) const fn is_use_script"),
    extract(use, "const fn has_arabic_joining"),
    extract(use, "pub(crate) fn gsub_feature_stage"),
    extract(use, "pub(crate) fn gpos_feature_stage"),
]
stage_names = "\n".join(re.findall(r"^const \w+_STAGE: u8 = \d+;", use, re.M))
needed = set(re.findall(r"tags::(\w+)", "\n".join(items)))
tags = [
    line for line in re.findall(r"pub const (\w+): Tag = Tag::new\(\*b\"(.{4})\"\);", be)
    if line[0] in needed
]
assert {name for name, _ in tags} == needed

tag_constants = "\n".join(f'    pub const {name}: Tag = Tag::new(*b"{tag}");' for name, tag in tags)
module = "\n\n".join([
    "#[derive(Clone, Copy, PartialEq, Eq)]\nstruct Tag([u8; 4]);",
    extract(be, "impl Tag"),
    f"mod tags {{\n    use super::Tag;\n{tag_constants}\n}}",
    extract(complex_source, "pub mod glyph_mask"),
    stage_names,
    *items,
])
(output / "use_stage.rs").write_text(module)
with (output / "tags.txt").open("w") as fixture:
    # Cover every lowercase four-letter/space tag and the Indic version digits.
    for tag in product("abcdefghijklmnopqrstuvwxyz 23", repeat=4):
        print("".join(tag), file=fixture)
    for tag in ("DFLT", "NKO ", "RTLM", "INIT", "Bng3", "nko\t"):
        print(tag, file=fixture)
