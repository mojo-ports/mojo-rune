# Generates cases.tsv, the shared input of the compile-images golden (Rust printer and Mojo driver).
# Usage: python3 -I make_cases.py
# 1000 rows, deterministic (fixed seed). Each row is an icon body with one or more <image> elements
# holding data: URIs (valid, truncated, oversized probe headers, percent-encoded, wrong MIME, empty),
# external hrefs, and wrappers (group opacity, display none, clip-path, transform, bad sizes).
# Row format (TAB separated): name, view, px, color RGBA as 8 hex digits, stroke scale in thousandths,
# body. Bodies have no TAB or newline.
import base64
import os
import random
import urllib.parse

PNG_1X1_B64 = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGP4z8AAAAMBAQDJ/pLvAAAAAElFTkSuQmCC"
GIF_1X1_B64 = "R0lGODlhAQABAIAAAAAAAP///yH5BAEAAAAALAAAAAABAAEAAAIBRAA7"
JPEG_SMALL = bytes([0xFF, 0xD8, 0xFF, 0xC0, 0x00, 0x0B, 0x08, 0x00, 0x10, 0x00, 0x10, 0x01, 0x01, 0x11, 0x00, 0xFF, 0xD9])
# SOF0 declaring 20000 x 20000: refused by the probe (same bytes as test_compile_images.mojo).
JPEG_BIG = bytes([0xFF, 0xD8, 0xFF, 0xC0, 0x00, 0x0B, 0x08, 0x4E, 0x20, 0x4E, 0x20, 0x01, 0x01, 0x11, 0x00, 0xFF, 0xD9])
WEBP_BIG = b"RIFF" + bytes([22, 0, 0, 0]) + b"WEBPVP8X" + bytes([10, 0, 0, 0, 0, 0, 0, 0]) + bytes([0x9F, 0x4E, 0x00, 0x9F, 0x4E, 0x00])
SVG_PAYLOAD = b'<svg xmlns="http://www.w3.org/2000/svg" width="4" height="4"><rect width="4" height="4" fill="#f00"/></svg>'

PAYLOADS = {
    "png": ("image/png", base64.b64decode(PNG_1X1_B64), True),
    "gif": ("image/gif", base64.b64decode(GIF_1X1_B64), True),
    "jpeg_small": ("image/jpeg", JPEG_SMALL, True),
    "jpeg_big": ("image/jpeg", JPEG_BIG, True),
    "webp_big": ("image/webp", WEBP_BIG, True),
    "png_trunc": ("image/png", base64.b64decode(PNG_1X1_B64)[:20], True),
    "svg": ("image/svg+xml", SVG_PAYLOAD, False),
    "bmp_as_png": ("image/bmp", base64.b64decode(PNG_1X1_B64), True),
    "empty": ("image/png", b"", True),
}
PAYLOAD_KEYS = sorted(PAYLOADS)
SIZES = ["", ' width="16" height="16"', ' width="0" height="8"', ' width="-4" height="4"', ' width="abc" height="8"', ' width="24"']
PARS = ["", ' preserveAspectRatio="none"', ' preserveAspectRatio="xMidYMid meet"', ' preserveAspectRatio="xMinYMax slice"', ' preserveAspectRatio="bogus"']
ATTRS = ["href", "xlink:href"]
WRAPS = [
    ("", ""),
    ('<g opacity="0.5">', "</g>"),
    ('<g display="none">', "</g>"),
    ('<g transform="matrix(0.5 0.2 -0.2 0.5 3 3)">', "</g>"),
    ('<g clip-path="url(#c)">', "</g>"),
    ('<g opacity="0">', "</g>"),
]
CLIP_DEFS = '<defs><clipPath id="c"><rect x="2" y="2" width="16" height="16"/></clipPath></defs>'
EXTRA = [
    "",
    '<rect x="1" y="1" width="8" height="8" fill="#135"/>',
    '<path d="M2 20 L12 2 L22 20 Z" fill="currentColor"/>',
]
COLORS = ["336699ff", "ff000080", "00ff00ff", "000000ff"]
PXS = ["16", "24", "48", "64"]


def image_element(rng):
    key = rng.choice(PAYLOAD_KEYS)
    mime, data, b64_ok = PAYLOADS[key]
    if rng.random() < 0.1:
        href = rng.choice(["image.png", "https://example.invalid/a.png", "#nope", ""])
    elif b64_ok and rng.random() < 0.6:
        href = "data:" + mime + ";base64," + base64.b64encode(data).decode("ascii")
    else:
        href = "data:" + mime + "," + urllib.parse.quote(data, safe="")
    attr = rng.choice(ATTRS)
    x = rng.choice(["0", "2", "-1", "1.5"])
    y = rng.choice(["0", "3"])
    return (
        "<image x=\"" + x + "\" y=\"" + y + "\"" + rng.choice(SIZES) + rng.choice(PARS)
        + " " + attr + "=\"" + href + "\"/>"
    )


def body(rng):
    parts = []
    if rng.random() < 0.3:
        parts.append(rng.choice(EXTRA))
    if rng.random() < 0.2:
        parts.append(CLIP_DEFS)
    n = rng.choice([1, 1, 1, 2])
    inner = "".join(image_element(rng) for _ in range(n))
    open_tag, close_tag = rng.choice(WRAPS)
    parts.append(open_tag + inner + close_tag)
    if rng.random() < 0.3:
        parts.append(rng.choice(EXTRA))
    s = "".join(parts)
    assert "\t" not in s and "\n" not in s
    return s


def main():
    rng = random.Random(0x68_2)
    rows = []
    for i in range(1000):
        px = rng.choice(PXS)
        color = rng.choice(COLORS)
        scale = rng.choice(["1000", "1500"])
        rows.append(("img-%04d" % i, "24", px, color, scale, body(rng)))
    out = os.path.join(os.path.dirname(os.path.abspath(__file__)), "cases.tsv")
    with open(out, "w", encoding="utf-8") as f:
        for r in rows:
            f.write("\t".join(r) + "\n")
    print(len(rows), "rows written to", out)


main()
