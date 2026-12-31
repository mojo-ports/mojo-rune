# Generates cases.tsv, the shared input of the canvas parity golden (Rust printer and Mojo driver).
# Usage: python3 -I make_cases.py
# 32 SVG bodies x 6 settings = 192 rows. Row format (TAB separated): name, view, px, color RGBA as
# 8 hex digits, stroke scale in thousandths, body. Filter bodies compile in Mojo (68.6) and export no canvas plan, as in Rust.
import os

bodies = [
    ("rects", '<rect x="2" y="2" width="20" height="20" fill="#ff0000"/><rect x="6" y="6" width="4" height="4" fill="#00ff00" stroke="#000" stroke-width="2"/>'),
    ("circle-ellipse", '<circle cx="12" cy="12" r="9" fill="currentColor"/><ellipse cx="12" cy="12" rx="4" ry="2" fill="none" stroke="currentColor"/>'),
    ("path-arcs", '<path d="M3 3 A8 8 0 1 1 3 21 Q12 12 21 3 Z" fill="currentColor" fill-rule="evenodd"/>'),
    ("path-smooth", '<path d="M2 20 C2 2 22 2 22 20 S2 38 2 20 T10 10 H14 V16 Z" fill="#abc"/>'),
    ("stroke-dash", '<path d="M2 12 L22 12" stroke="#f00" stroke-width="3" stroke-dasharray="4 2 1" stroke-dashoffset="1.5" fill="none"/>'),
    ("stroke-caps", '<path d="M4 4 L20 4" stroke="#0f0" stroke-width="4" stroke-linecap="round" fill="none"/><path d="M4 12 L20 12" stroke="#00f" stroke-width="4" stroke-linecap="square" fill="none"/>'),
    ("stroke-joins", '<path d="M3 20 L12 3 L21 20" stroke="#333" stroke-width="2" stroke-linejoin="bevel" stroke-miterlimit="2" fill="none"/><path d="M3 20 L12 3 L21 20" stroke="#999" stroke-width="2" stroke-linejoin="round" fill="none"/>'),
    ("linear-gradient", '<defs><linearGradient id="g" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="#ff0000"/><stop offset="0.5" stop-color="#00ff00" stop-opacity="0.5"/><stop offset="1" stop-color="#0000ff"/></linearGradient></defs><rect width="24" height="24" fill="url(#g)"/>'),
    ("radial-gradient", '<defs><radialGradient id="r" cx="0.3" cy="0.3" r="0.6" fx="0.2" fy="0.2"><stop offset="0" stop-color="#fff"/><stop offset="1" stop-color="#012"/></radialGradient></defs><circle cx="12" cy="12" r="10" fill="url(#r)" stroke="url(#r)" stroke-width="1"/>'),
    ("gradient-user-space", '<defs><linearGradient id="g" gradientUnits="userSpaceOnUse" x1="2" y1="2" x2="22" y2="2" gradientTransform="rotate(30 12 12)"><stop offset="0.2" stop-color="#900"/><stop offset="0.8" stop-color="#090"/></linearGradient></defs><path d="M2 2H22V12H2Z" fill="url(#g)"/>'),
    ("group-opacity", '<g opacity="0.5"><rect x="0" y="0" width="12" height="24" fill="#f00"/><g opacity="0.5"><rect x="12" y="0" width="12" height="24" fill="#00f"/></g></g>'),
    ("clip-rect", '<clipPath id="c"><rect x="4" y="4" width="10" height="10"/></clipPath><rect width="24" height="24" fill="#123" clip-path="url(#c)"/>'),
    ("clip-path-bbox", '<clipPath id="c" clipPathUnits="objectBoundingBox"><circle cx="0.5" cy="0.5" r="0.5"/></clipPath><rect x="2" y="2" width="20" height="20" fill="#135" clip-path="url(#c)"/>'),
    ("mask-luminance", '<mask id="m"><rect width="24" height="12" fill="#fff"/><rect y="12" width="24" height="12" fill="#808080"/></mask><rect width="24" height="24" fill="#c00" mask="url(#m)"/>'),
    ("mask-alpha", '<mask id="m" style="mask-type:alpha"><rect x="3" y="3" width="18" height="18" fill-opacity="0.25"/></mask><rect width="24" height="24" fill="#0a0" mask="url(#m)"/>'),
    ("use-transform", '<defs><path id="p" d="M0 0h8v8H0z" fill="#765"/></defs><use href="#p" x="2" y="2"/><use href="#p" transform="translate(12 12) rotate(45 4 4) scale(1.5)"/>'),
    ("transforms", '<g transform="matrix(0.5 0.2 -0.2 0.5 6 6)"><rect width="10" height="10" fill="#4a4"/></g><g transform="skewX(20) translate(1 0)"><circle cx="16" cy="16" r="3" fill="#a4a"/></g>'),
    ("non-scaling-stroke", '<path d="M2 2 L22 22" stroke="#000" stroke-width="1" vector-effect="non-scaling-stroke" fill="none"/>'),
    ("hairline", '<path d="M0 6 H24 M0 12 H24 M0 18 H24" stroke="#000" stroke-width="0.5" fill="none"/>'),
    ("css-style", '<style>.a { fill: #c33 } #b { stroke: #33c; stroke-width: 2 } rect:not(.z) { fill-opacity: 0.8 }</style><rect class="a" width="12" height="12"/><circle id="b" cx="16" cy="16" r="6" fill="none"/>'),
    ("display-none", '<g display="none"><rect width="24" height="24"/></g><path d="M1 1h4v4H1z" fill="#00c" visibility="hidden"/><path d="M8 8h4v4H8z" fill="#c00"/>'),
    ("current-color-stroke", '<path d="M4 4 L20 20" stroke="currentColor" stroke-width="2" fill="none"/><rect x="0" y="0" width="3" height="3" fill="currentColor" fill-opacity="0.5"/>'),
    ("stroke-width-scale", '<path d="M2 12 H22" stroke="#000" stroke-width="2" fill="none" stroke-dasharray="3"/>'),
    ("empty-body", ''),
    ("unknown-element", '<blink><rect width="4" height="4"/></blink><polygon points="0,0 10,0 5,8" fill="#fa0"/>'),
    ("malformed-path", '<path d="M 0 0 L nan 5 Z" fill="#000"/>'),
    ("zero-size", '<rect width="0" height="0" fill="#000"/>'),
    ("stop-budget-nested", "".join('<g opacity="0.9">' for _ in range(12)) + '<rect width="24" height="24" fill="#345"/>' + "</g>" * 12),
    ("degenerate-arc", '<path d="M0 0 A0 0 0 0 0 5 5" stroke="#000" fill="none"/><path d="M2 2 A4 4 0 0 0 2 2" stroke="#000" fill="none"/>'),
    ("use-cycle", '<defs><g id="a"><use href="#a"/></g></defs><use href="#a"/><rect width="4" height="4"/>'),
    ("clip-nested", '<g clip-path="url(#c1)"><clipPath id="c1"><rect width="20" height="20"/></clipPath><clipPath id="c2"><circle cx="10" cy="10" r="8"/></clipPath><rect width="24" height="24" fill="#282" clip-path="url(#c2)"/></g>'),
    ("filter-blur", '<defs><filter id="f"><feGaussianBlur stdDeviation="1"/></filter></defs><rect width="12" height="12" fill="#c00" filter="url(#f)"/>'),
]
assert len(bodies) == 32, len(bodies)

# Six settings: (px, RGBA, stroke scale in thousandths).
settings = [
    ("24", "336699ff", "1000"),
    ("48", "ff000080", "1500"),
    ("16", "00ff00ff", "2000"),
    ("64", "000000ff", "2500"),
    ("24", "ffffffff", "500"),
    ("32", "12345678", "1000"),
]

rows = []
for name, body in bodies:
    assert "\t" not in body and "\n" not in body
    for px, color, scale in settings:
        rows.append((name + "@" + px + "/" + color[:2], "24", px, color, scale, body))

out = os.path.join(os.path.dirname(os.path.abspath(__file__)), "cases.tsv")
with open(out, "w", encoding="utf-8") as f:
    for r in rows:
        f.write("\t".join(r) + "\n")
print(len(rows), "rows written to", out)
