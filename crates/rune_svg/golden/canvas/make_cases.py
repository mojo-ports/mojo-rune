# Generates cases.tsv, the shared input for the canvas golden (Rust reference and Mojo driver).
# Usage: python3 -I make_cases.py <repo-root>
# Rows with <filter>, <image> or <text> are skipped (steps 69 and later; see the end of this file).
# Row format (TAB separated): name, view, px, color RGBA as 8 hex digits, stroke scale in thousandths, body.
# Bundled icons come from the opencode theme and rune-knobs static Icon bodies (raw string literals).
# The hand-written rows cover resvg-style features that the canvas exporter supports (no filter, image or text).
import os
import re
import sys

root = sys.argv[1]
rows = []

icon_re = re.compile(
    r'Icon \{\s*name: "([^"]*)",\s*view: ([0-9]+)\.0,\s*body: r(#*)"(.*?)"\3\s*,?\s*\}',
    re.S,
)
icon_dirs = [os.path.join(root, "upstream/src/themes/opencode/src"),
             os.path.join(root, "upstream/src/crates/rune-knobs/src")]
for d in icon_dirs:
    for dp, _, files in sorted(os.walk(d)):
        for f in sorted(files):
            if not f.endswith(".rs"):
                continue
            text = open(os.path.join(dp, f), encoding="utf-8").read()
            for m in icon_re.finditer(text):
                name, view, body = m.group(1), m.group(2), m.group(4)
                rel = os.path.relpath(os.path.join(dp, f), root)
                # Rows are one line: TAB and newline become a space (SVG attribute whitespace).
                body = body.replace("\t", " ").replace("\r", " ").replace("\n", " ")
                rows.append(("icon:" + name, view, "24", "336699ff", "1000", body))
                rows.append(("icon64:" + name, view, "64", "ff000080", "2500", body))

hand = [
    ("hand:rects", "24", '<rect x="2" y="2" width="20" height="20" fill="#ff0000"/><rect x="6" y="6" width="4" height="4" fill="#00ff00" stroke="#000" stroke-width="2"/>'),
    ("hand:circle-ellipse", "24", '<circle cx="12" cy="12" r="9" fill="currentColor"/><ellipse cx="12" cy="12" rx="4" ry="2" fill="none" stroke="currentColor"/>'),
    ("hand:path-arcs", "24", '<path d="M3 3 A8 8 0 1 1 3 21 Q12 12 21 3 Z" fill="currentColor" fill-rule="evenodd"/>'),
    ("hand:path-smooth", "24", '<path d="M2 20 C2 2 22 2 22 20 S2 38 2 20 T10 10 H14 V16 Z" fill="#abc"/>'),
    ("hand:stroke-dash", "24", '<path d="M2 12 L22 12" stroke="#f00" stroke-width="3" stroke-dasharray="4 2 1" stroke-dashoffset="1.5" fill="none"/>'),
    ("hand:stroke-caps", "24", '<path d="M4 4 L20 4" stroke="#0f0" stroke-width="4" stroke-linecap="round" fill="none"/><path d="M4 12 L20 12" stroke="#00f" stroke-width="4" stroke-linecap="square" fill="none"/>'),
    ("hand:stroke-joins", "24", '<path d="M3 20 L12 3 L21 20" stroke="#333" stroke-width="2" stroke-linejoin="bevel" stroke-miterlimit="2" fill="none"/><path d="M3 20 L12 3 L21 20" stroke="#999" stroke-width="2" stroke-linejoin="round" fill="none" transform="translate(0 0)"/>'),
    ("hand:linear-gradient", "24", '<defs><linearGradient id="g" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="#ff0000"/><stop offset="0.5" stop-color="#00ff00" stop-opacity="0.5"/><stop offset="1" stop-color="#0000ff"/></linearGradient></defs><rect width="24" height="24" fill="url(#g)"/>'),
    ("hand:radial-gradient", "24", '<defs><radialGradient id="r" cx="0.3" cy="0.3" r="0.6" fx="0.2" fy="0.2"><stop offset="0" stop-color="#fff"/><stop offset="1" stop-color="#012"/></radialGradient></defs><circle cx="12" cy="12" r="10" fill="url(#r)" stroke="url(#r)" stroke-width="1"/>'),
    ("hand:gradient-user-space", "24", '<defs><linearGradient id="g" gradientUnits="userSpaceOnUse" x1="2" y1="2" x2="22" y2="2" gradientTransform="rotate(30 12 12)"><stop offset="0.2" stop-color="#900"/><stop offset="0.8" stop-color="#090"/></linearGradient></defs><path d="M2 2H22V12H2Z" fill="url(#g)"/>'),
    ("hand:group-opacity", "24", '<g opacity="0.5"><rect x="0" y="0" width="12" height="24" fill="#f00"/><g opacity="0.5"><rect x="12" y="0" width="12" height="24" fill="#00f"/></g></g>'),
    ("hand:clip-rect", "24", '<clipPath id="c"><rect x="4" y="4" width="10" height="10"/></clipPath><rect width="24" height="24" fill="#123" clip-path="url(#c)"/>'),
    ("hand:clip-path-bbox", "24", '<clipPath id="c" clipPathUnits="objectBoundingBox"><circle cx="0.5" cy="0.5" r="0.5"/></clipPath><rect x="2" y="2" width="20" height="20" fill="#135" clip-path="url(#c)"/>'),
    ("hand:mask-luminance", "24", '<mask id="m"><rect width="24" height="12" fill="#fff"/><rect y="12" width="24" height="12" fill="#808080"/></mask><rect width="24" height="24" fill="#c00" mask="url(#m)"/>'),
    ("hand:mask-alpha", "24", '<mask id="m" style="mask-type:alpha"><rect x="3" y="3" width="18" height="18" fill-opacity="0.25"/></mask><rect width="24" height="24" fill="#0a0" mask="url(#m)"/>'),
    ("hand:use-transform", "24", '<defs><path id="p" d="M0 0h8v8H0z" fill="#765"/></defs><use href="#p" x="2" y="2"/><use href="#p" transform="translate(12 12) rotate(45 4 4) scale(1.5)"/>'),
    ("hand:transforms", "24", '<g transform="matrix(0.5 0.2 -0.2 0.5 6 6)"><rect width="10" height="10" fill="#4a4"/></g><g transform="skewX(20) translate(1 0)"><circle cx="16" cy="16" r="3" fill="#a4a"/></g>'),
    ("hand:non-scaling-stroke", "24", '<path d="M2 2 L22 22" stroke="#000" stroke-width="1" vector-effect="non-scaling-stroke" fill="none"/>'),
    ("hand:hairline", "24", '<path d="M0 6 H24 M0 12 H24 M0 18 H24" stroke="#000" stroke-width="0.5" fill="none"/>'),
    ("hand:css-style", "24", '<style>.a { fill: #c33 } #b { stroke: #33c; stroke-width: 2 } rect:not(.z) { fill-opacity: 0.8 }</style><rect class="a" width="12" height="12"/><circle id="b" cx="16" cy="16" r="6" fill="none"/>'),
    ("hand:display-none", "24", '<g display="none"><rect width="24" height="24"/></g><path d="M1 1h4v4H1z" fill="#00c" visibility="hidden"/><path d="M8 8h4v4H8z" fill="#c00"/>'),
    ("hand:current-color-stroke", "24", '<path d="M4 4 L20 20" stroke="currentColor" stroke-width="2" fill="none"/><rect x="0" y="0" width="3" height="3" fill="currentColor" fill-opacity="0.5"/>'),
    ("hand:stroke-width-scale", "24", '<path d="M2 12 H22" stroke="#000" stroke-width="2" fill="none" stroke-dasharray="3"/>'),
    ("hand:empty-body", "24", ''),
    ("hand:unknown-element", "24", '<blink><rect width="4" height="4"/></blink><polygon points="0,0 10,0 5,8" fill="#fa0"/>'),
    ("hand:malformed-path", "24", '<path d="M 0 0 L nan 5 Z" fill="#000"/>'),
    ("hand:zero-size", "24", '<rect width="0" height="0" fill="#000"/>'),
]
for name, view, body in hand:
    for px, color, scale in (("24", "336699ff", "1000"), ("48", "ff000080", "1500")):
        rows.append((name + "@" + px, view, px, color, scale, body))

# Filter rows are step 69 (the Mojo compile refuses <filter> while Rust compiles it and the canvas
# export returns None). Image and text rows are later steps. All are left out of this golden.
skipped = [r[0] for r in rows if re.search(r"<(filter|image|text)[\s>/]", r[5])]
rows = [r for r in rows if r[0] not in skipped]
out = os.path.join(os.path.dirname(os.path.abspath(__file__)), "cases.tsv")
with open(out, "w", encoding="utf-8") as f:
    for r in rows:
        f.write("\t".join(r) + "\n")
print(len(rows), "rows written to", out)
print(len(skipped), "rows skipped (filter/image/text):", " ".join(skipped))
