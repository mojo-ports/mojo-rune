"""Generates golden scene files (one instance per line as 32 hex u32 words) for the Rust
rune-cpu-boot reference and the Mojo port. Run with `python3 -I gen_scenes.py <outdir>`."""
import random
import struct
import sys

NO_CLIP = [-1e6, -1e6, 1e6, 1e6]
RECT, SHADOW, GLYPH, INSET, GRADIENT, SEGMENT, TRIANGLE, IMAGE, LAYER, LAYER_END, DASHED, RADIAL = range(12)


def f32bits(x):
    return struct.unpack("<I", struct.pack("<f", x))[0]


def half_bits(x):
    return struct.unpack("<H", struct.pack("<e", x))[0]


def inst(rect=(0, 0, 0, 0), radii=(0, 0, 0, 0), fill=(0, 0, 0, 0), border=(0, 0, 0, 0),
         params=(0, 0, 0, 1), uv=(0, 0, 0, 0), clip=NO_CLIP, fade=(0, 0, 0, 0)):
    return [list(rect), list(radii), list(fill), list(border), list(params), list(uv), list(clip), list(fade)]


def premul(r, g, b, a):
    return [r * a, g * a, b * a, a]


def line(i):
    words = [f32bits(v) for f in i[:7] for v in f] + [int(v) & 0xFFFFFFFF for v in i[7]]
    return " ".join("%08x" % w for w in words)


def write(path, w, h, clear, insts, flags=0, masks=()):
    """Header: W H r g b a [flags]; flags bit 0 turns dithering on.

    Mask rows use "mask page x y byte ...", with decimal coordinates and hex bytes.
    Atlas pages are zero-filled before writing these runs.
    """
    with open(path, "w") as f:
        f.write("%d %d %r %r %r %r %d\n" % (w, h, *clear, flags))
        for i in insts:
            f.write(line(i) + "\n")
        for page, x, y, row in masks:
            f.write(f"mask {page} {x} {y} " + " ".join(f"{v:02x}" for v in row) + "\n")


def uniform_clip_radius(clip, r):
    # pack_clip_radii for uniform corners: clamped f32 bits.
    half = min(clip[2] - clip[0], clip[3] - clip[1]) * 0.5
    r = min(abs(r), half) * (1 if r >= 0 else -1)
    return f32bits(r) if r != 0 else 0


def fade_word(widths, origin, clip, radius=0.0):
    """pack_fade (smoothstep/linear widths only) + clip radius."""
    ws = list(widths)
    if not any(ws) and radius == 0:
        return (0, 0, 0, 0)
    hs = []
    bs = []
    dist = [clip[0] - origin[0], clip[1] - origin[1], origin[2] - clip[2], origin[3] - clip[3]]
    for w, d in zip(ws, dist):
        hs.append(half_bits(max(-65504.0, min(65504.0, w))))
        aw = abs(w)
        off = 0.0 if aw <= 0 else max(0.0, min(1.0, d / aw))
        bs.append(min(int(off * 127.0 + 0.5), 127))
    w2 = bs[0] | (bs[1] << 8) | (bs[2] << 16) | (bs[3] << 24)
    return (hs[0] | (hs[1] << 16), hs[2] | (hs[3] << 16), w2, uniform_clip_radius(clip, radius))


def scene_rects():
    out = []
    pal = [premul(0.9, 0.2, 0.1, 1), premul(0.1, 0.5, 0.9, 0.6), premul(0.2, 0.8, 0.3, 1), premul(0.9, 0.9, 0.2, 0.35)]
    out.append(inst((0, 0, 200, 160), fill=premul(0.12, 0.13, 0.2, 1)))
    k = 0
    for row in range(4):
        for col in range(5):
            x = 8.3 + col * 38.7
            y = 6.6 + row * 38.2
            r = [0, 4.5, 12, 18, 0][col]
            rr = (r, r * 0.5, r, r * 1.5) if col == 4 else (r, r, r, r)
            out.append(inst((x, y, 31.4 + row, 28.6 + col), radii=rr, fill=pal[(row + col) % 4], params=(0, RECT, 0.0, 1)))
            k += 1
    # soft edge + clip rect + continuous radius
    out.append(inst((20.25, 120.5, 60, 30), radii=(10, 10, 10, 10), fill=pal[0], params=(0, RECT, 1.5, 1), clip=[30, 100, 70, 160]))
    out.append(inst((100.5, 120.25, 60, 30), radii=(-12, -12, -12, -12), fill=pal[2], params=(0, RECT, 0.0, 1)))
    # rounded clip + fades
    clip = [120.0, 20.0, 190.0, 90.0]
    out.append(inst((110, 10, 90, 90), radii=(6, 6, 6, 6), fill=premul(1, 1, 1, 1), clip=clip,
                    fade=fade_word((6, 0, 0, 10), (110, 10, 200, 100), clip, 14.0)))
    return 200, 160, [0.05, 0.06, 0.09, 1.0], out


def scene_borders():
    out = [inst((0, 0, 220, 160), fill=premul(0.95, 0.95, 0.97, 1))]
    bc = premul(0.1, 0.1, 0.5, 1)
    fc = premul(0.9, 0.5, 0.1, 1)
    out.append(inst((10.5, 10.5, 60, 40), radii=(8, 8, 8, 8), fill=fc, border=bc, params=(3.0, RECT, 0, 1)))
    out.append(inst((80, 10.25, 60, 40), radii=(0, 0, 0, 0), fill=fc, border=bc, params=(2.5, RECT, 0, 1)))
    out.append(inst((150, 10, 60, 40), radii=(20, 20, 20, 20), fill=fc, border=premul(0.1, 0.1, 0.5, 0.5), params=(5.0, RECT, 0, 1)))
    # per-side widths [top, right, bottom, left]
    out.append(inst((10, 60.5, 60, 40), radii=(6, 6, 6, 6), fill=fc, border=bc, params=(4.0, RECT, 0, 1), uv=(1, 4, 2, 3)))
    # slanted
    out.append(inst((80, 60, 60, 40), radii=(6, 6, 6, 6), fill=fc, border=bc, params=(2.0, RECT, 0, 1), uv=(0.3, 0, 0, -1)))
    out.append(inst((150, 60, 60, 40), radii=(0, 0, 0, 0), fill=fc, params=(0, RECT, 0, 1), uv=(-0.4, 0, 0, -1)))
    # continuous border
    out.append(inst((10, 110, 60, 40), radii=(-16, -16, -16, -16), fill=fc, border=bc, params=(3.0, RECT, 0, 1)))
    # faded opacity-carrying
    out.append(inst((80, 110, 60, 40), radii=(10, 10, 10, 10), fill=[v * 0.5 for v in fc], border=[v * 0.5 for v in bc], params=(3.0, RECT, 0, 0.5)))
    return 220, 160, [1, 1, 1, 1.0], out


def scene_gradients():
    out = [inst((0, 0, 200, 150), fill=premul(0.2, 0.2, 0.2, 1))]
    out.append(inst((10, 10, 80, 60), radii=(10, 10, 10, 10), fill=premul(1, 0.2, 0.2, 1), uv=premul(0.2, 0.2, 1, 1), params=(0, GRADIENT, 0, 1)))
    out.append(inst((110.5, 10.5, 80, 60), radii=(0, 20, 0, 20), fill=premul(1, 1, 0.2, 1), uv=premul(0.0, 0.8, 0.4, 0.2), params=(0, GRADIENT, 0, 1)))
    out.append(inst((10, 80, 80, 60), radii=(12, 12, 12, 12), fill=premul(1, 1, 1, 1), border=premul(0, 0, 0, 1), uv=premul(0.3, 0.3, 0.9, 1), params=(4, GRADIENT, 0, 1)))
    # angled linear (RADIAL kind, uv.z == 0): uv.xy = gradient vector per px; params.x t0, params.w t1
    out.append(inst((110, 80, 80, 60), radii=(8, 8, 8, 8), fill=premul(1, 0.1, 0.5, 1), border=premul(0.1, 0.9, 1, 1),
                    params=(0.0, RADIAL, 0, 1.0), uv=(0.008, 0.006, 0, 0)))
    # radial
    out.append(inst((20, 100, 60, 40), radii=(0, 0, 0, 0), fill=premul(1, 1, 1, 1), border=premul(0, 0, 0.3, 1),
                    params=(0.0, RADIAL, 0, 1.0), uv=(30, 20, 30, 20)))
    # conic
    out.append(inst((120, 90, 60, 50), radii=(0, 0, 0, 0), fill=premul(1, 0, 0, 1), border=premul(0, 0, 1, 1),
                    params=(0.0, RADIAL, 0, 1.0), uv=(30, 25, -1, 0.3)))
    return 200, 150, [0, 0, 0, 1.0], out


def scene_shadows():
    out = [inst((0, 0, 240, 160), fill=premul(0.93, 0.94, 0.96, 1))]
    sh = premul(0, 0, 0, 0.5)
    for k, (sigma, r) in enumerate([(2.0, 8), (5.0, 12), (9.0, 20), (0.2, 6)]):
        x = 20 + k * 56
        # a shadow quad covers the box expanded; instance rect is the box itself
        out.append(inst((x, 20, 40, 40), radii=(r, r, r, r), fill=sh, params=(0, SHADOW, sigma, 1), uv=(0, 0, 0, 0)))
        out.append(inst((x, 20, 40, 40), radii=(r, r, r, r), fill=premul(1, 1, 1, 1), params=(0, RECT, 0, 1)))
    # shadow with cutout hole: uv = offset x, y, hole w, h
    out.append(inst((20, 90, 60, 50), radii=(10, 10, 10, 10), fill=sh, params=(0, SHADOW, 4.0, 1), uv=(0, 6, 60, 50)))
    # inset shadows
    out.append(inst((100, 90, 60, 50), radii=(10, 10, 10, 10), fill=premul(0, 0, 0.5, 0.7), params=(2.0, INSET, 5.0, 1), uv=(3, 4, 0, 0)))
    out.append(inst((170, 90, 60, 50), radii=(10, 10, 10, 10), fill=premul(0.6, 0, 0, 0.8), params=(0.0, INSET, 0.0, 1), uv=(4, 4, 0, 0)))
    return 240, 160, [1, 1, 1, 1.0], out


def scene_strokes():
    out = [inst((0, 0, 160, 120), fill=premul(1, 1, 1, 1))]
    c = premul(0.1, 0.1, 0.1, 1)
    out.append(inst((0, 0, 160, 120), radii=(10.5, 10.5, 150.25, 100.5), fill=c, params=(1.0, SEGMENT, 0, 1)))
    out.append(inst((0, 0, 160, 120), radii=(10, 100, 150, 20), fill=premul(0.8, 0.1, 0.1, 1), params=(3.0, SEGMENT, 1.0, 1)))
    out.append(inst((0, 0, 160, 120), radii=(20, 60, 140, 60), fill=premul(0.1, 0.5, 0.8, 1), params=(0.25, SEGMENT, 0, 1)))
    # triangles
    out.append(inst((0, 0, 160, 120), radii=(20, 90, 60, 40), fill=premul(0.2, 0.7, 0.3, 1), params=(7, TRIANGLE, 0, 1), uv=(100, 90, 0, 0)))
    out.append(inst((0, 0, 160, 120), radii=(100, 20, 150, 60), fill=premul(0.9, 0.6, 0.1, 0.8), params=(0, TRIANGLE, 0, 1), uv=(110, 100, 0, 0)))
    return 160, 120, [1, 1, 1, 1.0], out


def scene_random(seed, n=120):
    rnd = random.Random(seed)
    w, h = 256, 192
    out = [inst((0, 0, w, h), fill=premul(0.5, 0.55, 0.6, 1))]
    for _ in range(n):
        kind = rnd.choice([RECT, RECT, RECT, GRADIENT, SHADOW, INSET, SEGMENT, TRIANGLE, RADIAL])
        x, y = rnd.uniform(-10, w), rnd.uniform(-10, h)
        bw, bh = rnd.uniform(4, 90), rnd.uniform(4, 70)
        r = rnd.choice([0, 0, 3, 8, 16, 40, -10, -20])
        radii = (r, r, r, r) if rnd.random() < 0.7 else tuple(rnd.choice([0, 4, 12]) for _ in range(4))
        col = premul(rnd.random(), rnd.random(), rnd.random(), rnd.choice([1, 1, 0.7, 0.3]))
        col2 = premul(rnd.random(), rnd.random(), rnd.random(), rnd.choice([1, 0.5]))
        clip = NO_CLIP if rnd.random() < 0.6 else [x + rnd.uniform(0, 10), y + rnd.uniform(0, 10), x + bw - rnd.uniform(0, 10), y + bh - rnd.uniform(0, 10)]
        fade = (0, 0, 0, 0)
        if rnd.random() < 0.35:
            cl = clip if clip != NO_CLIP else [x + 2, y + 2, x + bw - 2, y + bh - 2]
            wd = tuple(rnd.choice([0, 0, 4, 8, -6]) for _ in range(4))
            fade = fade_word(wd, (x, y, x + bw, y + bh), cl, rnd.choice([0, 0, 6.0, -9.0]))
            clip = cl
        if kind == RECT:
            border_w = rnd.choice([0, 0, 1, 2.5, 5])
            out.append(inst((x, y, bw, bh), radii=radii, fill=col, border=col2, params=(border_w, RECT, rnd.choice([0, 0, 1.0]), 1), clip=clip, fade=fade))
        elif kind == GRADIENT:
            out.append(inst((x, y, bw, bh), radii=radii, fill=col, uv=col2, border=col2 if rnd.random() < .3 else (0,0,0,0), params=(rnd.choice([0, 0, 3]), GRADIENT, 0, 1), clip=clip, fade=fade))
        elif kind == SHADOW:
            out.append(inst((x, y, bw, bh), radii=tuple(abs(v) for v in radii), fill=premul(0, 0, 0, rnd.uniform(0.2, 0.7)), params=(0, SHADOW, rnd.uniform(0.5, 10), 1), clip=clip, fade=fade))
        elif kind == INSET:
            out.append(inst((x, y, bw, bh), radii=tuple(abs(v) for v in radii), fill=premul(0, 0, 0, 0.5), params=(rnd.choice([0, 2]), INSET, rnd.choice([0, 4]), 1), uv=(rnd.uniform(-4, 4), rnd.uniform(-4, 4), 0, 0), clip=clip, fade=fade))
        elif kind == SEGMENT:
            out.append(inst((x, y, bw, bh), radii=(x, y, x + bw, y + bh), fill=col, params=(rnd.uniform(0.2, 4), SEGMENT, rnd.choice([0, 1]), 1), clip=clip, fade=fade))
        elif kind == TRIANGLE:
            out.append(inst((x, y, bw, bh), radii=(x, y, x + bw, y + rnd.uniform(0, bh)), fill=col, params=(rnd.choice([0, 7, 1, 5]), TRIANGLE, 0, 1), uv=(x + rnd.uniform(0, bw), y + bh, 0, 0), clip=clip, fade=fade))
        else:
            out.append(inst((x, y, bw, bh), radii=radii, fill=col, border=col2, params=(0.0, RADIAL, 0, 1.0), uv=(rnd.uniform(-0.01, 0.01), rnd.uniform(-0.01, 0.01), 0, 0), clip=clip, fade=fade))
    return w, h, [0.1, 0.1, 0.1, 1.0], out


DASHED = 10
LAYER_K = 8
LAYER_END_K = 9
MODES = ["normal", "plus", "multiply", "screen", "darken", "lighten", "dstover", "srcatop", "dstout", "xor", "srcin", "dstin"]


def layer(rect, opacity=1.0, clip=NO_CLIP, mode=0, additive=False, fade=(0, 0, 0, 0), isolated=False):
    flags = (1 if additive else 0) | (mode << 1) | (256 if isolated else 0)
    return inst(rect, fill=(0, 0, 0, opacity), params=(float(flags), LAYER_K, 0.0, 0.0), clip=clip, fade=fade)


def end_layer():
    return inst(params=(0, LAYER_END_K, 0, 0))


def scene_dashed():
    out = [inst((0, 0, 240, 170), fill=premul(0.97, 0.97, 0.95, 1))]
    fc = premul(0.9, 0.4, 0.1, 1)
    bc = premul(0.1, 0.2, 0.7, 1)
    # uv = (dash, gap, phase), params = (border width, DASHED, soft, 1)
    out.append(inst((10, 10, 70, 45), radii=(0, 0, 0, 0), fill=fc, border=bc, params=(3.0, DASHED, 0, 1), uv=(8, 5, 0, 0)))
    out.append(inst((90, 10, 70, 45), radii=(12, 12, 12, 12), fill=fc, border=bc, params=(2.5, DASHED, 0, 1), uv=(6, 6, 3, 0)))
    out.append(inst((170, 10, 60, 45), radii=(22, 22, 22, 22), fill=fc, border=bc, params=(4.0, DASHED, 0.5, 1), uv=(10, 4, 0, 0)))
    out.append(inst((10, 65, 70, 45), radii=(4, 14, 20, 0), fill=bc, border=bc, params=(2.0, DASHED, 0, 1), uv=(3, 3, 1.5, 0)))
    out.append(inst((90.5, 65.25, 70, 45), radii=(0, 0, 0, 0), fill=premul(0, 0, 0, 1), border=premul(0, 0, 0, 1), params=(1.0, DASHED, 0, 0.5), uv=(2, 2, 0, 0), clip=[95, 70, 150, 100]))
    out.append(inst((170, 65, 60, 45), radii=(30, 30, 30, 30), fill=fc, border=premul(0.2, 0.8, 0.3, 1), params=(5.0, DASHED, 0, 1), uv=(14, 9, 0, 0)))
    # text decorations (uv[3] > 0.5): kind 1 dotted, 2 dashed, 3 wavy
    for k, (kind, thick) in enumerate([(1.0, 2.0), (2.0, 2.0), (3.0, 1.5)]):
        out.append(inst((10 + k * 78, 125, 70, 8), fill=premul(0.1, 0.1, 0.1, 1), params=(thick, DASHED, 0, 1), uv=(6, 3, 0.7 * k, kind)))
    out.append(inst((10, 145, 220, 10), fill=premul(0.7, 0.1, 0.1, 1), params=(1.2, DASHED, 0, 1), uv=(8, 8, 0, 3.0)))
    return 240, 170, [1, 1, 1, 1.0], out


def scene_dither():
    out = [inst((0, 0, 220, 170), fill=premul(0.5, 0.5, 0.55, 1))]
    out.append(inst((10, 10, 90, 60), radii=(10, 10, 10, 10), fill=premul(0.2, 0.2, 0.25, 1), uv=premul(0.3, 0.3, 0.4, 1), params=(0, GRADIENT, 0, 1)))
    out.append(inst((110, 10, 90, 60), radii=(8, 8, 8, 8), fill=premul(1, 1, 1, 1), border=premul(0, 0, 0, 1), uv=premul(0.9, 0.9, 0.9, 1), params=(3, GRADIENT, 0, 1)))
    out.append(inst((10, 80, 60, 40), fill=premul(1, 1, 1, 1), border=premul(0.3, 0.3, 0.35, 1), params=(0.0, RADIAL, 0, 1.0), uv=(30, 20, 30, 20)))
    out.append(inst((80, 80, 60, 40), fill=premul(0.9, 0.9, 0.1, 1), border=premul(0.1, 0.1, 0.9, 1), params=(0.0, RADIAL, 0, 1.0), uv=(30, 20, -1, 0.2)))
    out.append(inst((150, 80, 60, 40), radii=(6, 6, 6, 6), fill=premul(0.1, 0.1, 0.12, 1), border=premul(0.4, 0.4, 0.45, 1), params=(0.0, RADIAL, 0, 1.0), uv=(0.008, 0.004, 0, 0)))
    sh = premul(0, 0, 0, 0.6)
    out.append(inst((20, 130, 40, 30), radii=(8, 8, 8, 8), fill=sh, params=(0, SHADOW, 6.0, 1)))
    out.append(inst((20, 130, 40, 30), radii=(8, 8, 8, 8), fill=premul(1, 1, 1, 1), params=(0, RECT, 0, 1)))
    out.append(inst((90, 130, 50, 30), radii=(10, 10, 10, 10), fill=premul(0, 0, 0.4, 0.7), params=(2.0, INSET, 5.0, 1), uv=(3, 4, 0, 0)))
    out.append(inst((160, 130, 50, 30), radii=(10, 10, 10, 10), fill=premul(1, 0.5, 0.2, 1), border=premul(0.1, 0.1, 0.5, 1), params=(3.0, DASHED, 0, 1), uv=(8, 4, 0, 0)))
    return 220, 170, [0.1, 0.1, 0.1, 1.0], out


def scene_layers():
    out = [inst((0, 0, 240, 180), fill=premul(0.9, 0.92, 0.95, 1))]
    red, blue, green = premul(0.9, 0.1, 0.1, 1), premul(0.1, 0.2, 0.9, 1), premul(0.1, 0.7, 0.2, 1)
    # a half-opaque group: overlapping rects fade together, not one by one
    out.append(layer((10, 10, 70, 60), 0.5))
    out.append(inst((10, 10, 40, 40), radii=(6, 6, 6, 6), fill=red, params=(0, RECT, 0, 1)))
    out.append(inst((30, 30, 40, 40), radii=(6, 6, 6, 6), fill=blue, params=(0, RECT, 0, 1)))
    out.append(end_layer())
    # the same, flat (opacity 1) with an integer scissor
    out.append(layer((90, 10, 60, 50), 1.0, clip=[95, 15, 145, 55]))
    out.append(inst((90, 10, 40, 40), fill=red, params=(0, RECT, 0, 1)))
    out.append(inst((110, 30, 40, 40), fill=blue, params=(0, RECT, 0, 1)))
    out.append(end_layer())
    # rounded clip + fade edges + partial opacity
    clip = [160, 10, 230, 70]
    out.append(layer((160, 10, 70, 60), 0.8, clip=clip, fade=fade_word((6, 0, 0, 10), (160, 10, 230, 70), clip, 12.0)))
    out.append(inst((155, 5, 80, 70), radii=(8, 8, 8, 8), fill=green, border=red, params=(4, RECT, 0, 1)))
    out.append(inst((170, 20, 50, 50), radii=(25, 25, 25, 25), fill=premul(1, 1, 0, 1), params=(0, RECT, 0, 1)))
    out.append(end_layer())
    # nested: outer 0.7, inner 0.5 with shadow and gradient inside
    out.append(layer((10, 90, 100, 80), 0.7))
    out.append(inst((10, 90, 100, 80), radii=(10, 10, 10, 10), fill=premul(0.2, 0.2, 0.3, 1), params=(0, RECT, 0, 1)))
    out.append(layer((25, 100, 70, 60), 0.5))
    out.append(inst((25, 100, 70, 60), radii=(0, 0, 0, 0), fill=red, uv=blue, params=(0, GRADIENT, 0, 1)))
    out.append(inst((35, 110, 40, 30), radii=(8, 8, 8, 8), fill=premul(0, 0, 0, 0.5), params=(0, SHADOW, 4.0, 1)))
    out.append(end_layer())
    out.append(end_layer())
    # additive layer: overlapping translucent discs add up
    out.append(layer((130, 90, 100, 80), 1.0, additive=True))
    out.append(inst((130, 90, 60, 60), radii=(30, 30, 30, 30), fill=premul(0.8, 0.1, 0.1, 0.8), params=(0, RECT, 0, 1)))
    out.append(inst((160, 100, 60, 60), radii=(30, 30, 30, 30), fill=premul(0.1, 0.8, 0.1, 0.8), params=(0, RECT, 0, 1)))
    out.append(inst((145, 120, 60, 50), radii=(25, 25, 25, 25), fill=premul(0.1, 0.1, 0.8, 0.8), params=(0, RECT, 0, 1)))
    out.append(end_layer())
    # hidden (opacity 0) layer and an unclosed layer
    out.append(layer((0, 0, 240, 180), 0.0))
    out.append(inst((0, 0, 240, 180), fill=premul(0, 0, 0, 1), params=(0, RECT, 0, 1)))
    out.append(end_layer())
    return 240, 180, [0.2, 0.2, 0.2, 1.0], out


def scene_blend(mode_rows=(0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11), opacity=1.0, nested=False):
    out = [inst((0, 0, 240, 180), fill=premul(0.85, 0.8, 0.5, 1))]
    # a translucent backdrop pattern for the layers to blend with
    for k in range(4):
        out.append(inst((k * 60, 0, 30, 180), fill=premul(0.2 + 0.2 * k, 0.4, 0.8 - 0.2 * k, 0.8), params=(0, RECT, 0, 1)))
    for n, mode in enumerate(mode_rows):
        x, y = 8 + (n % 4) * 58, 6 + (n // 4) * 58
        if nested:
            out.append(layer((x - 4, y - 4, 56, 56), 0.9))
            out.append(inst((x - 4, y - 4, 56, 56), radii=(4, 4, 4, 4), fill=premul(0.3, 0.3, 0.3, 0.6), params=(0, RECT, 0, 1)))
        out.append(layer((x, y, 48, 48), opacity, mode=mode))
        out.append(inst((x, y, 34, 34), radii=(8, 8, 8, 8), fill=premul(0.9, 0.3, 0.2, 0.9), params=(0, RECT, 0, 1)))
        out.append(inst((x + 12, y + 12, 34, 34), radii=(17, 17, 17, 17), fill=premul(0.1, 0.5, 0.9, 0.7), params=(0, RECT, 0, 1)))
        out.append(end_layer())
        if nested:
            out.append(end_layer())
    return 240, 180, [0.1, 0.12, 0.15, 1.0], out


def scene_random_layers(seed, n=40):
    rnd = random.Random(1000 + seed)
    w, h = 256, 192
    out = [inst((0, 0, w, h), fill=premul(0.5, 0.55, 0.6, 1))]
    depth = 0
    for _ in range(n):
        c = rnd.random()
        x, y = rnd.uniform(-10, w - 20), rnd.uniform(-10, h - 20)
        bw, bh = rnd.uniform(10, 120), rnd.uniform(10, 90)
        if c < 0.22 and depth < 3:
            mode = rnd.choice([0, 0, 0, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11])
            clip = NO_CLIP
            fade = (0, 0, 0, 0)
            r = rnd.random()
            if r < 0.3:
                clip = [round(x), round(y), round(x + bw), round(y + bh)]
            elif r < 0.7:
                clip = [x + 3, y + 2, x + bw - 2, y + bh - 4]
                if rnd.random() < 0.5:
                    fade = fade_word((rnd.choice([0, 5]), rnd.choice([0, 6]), 0, rnd.choice([0, 8])), (x, y, x + bw, y + bh), clip, rnd.choice([0, 6.0, 10.0]))
            out.append(layer((x, y, bw, bh), rnd.choice([1.0, 1.0, 0.6, 0.3, 0.85]), clip=clip, mode=mode, additive=rnd.random() < 0.12, fade=fade, isolated=rnd.random() < 0.15))
            depth += 1
        elif c < 0.34 and depth > 0:
            out.append(end_layer())
            depth -= 1
        else:
            col = premul(rnd.random(), rnd.random(), rnd.random(), rnd.choice([1, 1, 0.7, 0.4]))
            kind = rnd.choice([RECT, RECT, GRADIENT, SHADOW, INSET, SEGMENT, DASHED])
            rad = rnd.choice([0, 4, 12, 30])
            rr = (rad, rad, rad, rad)
            if kind == RECT:
                out.append(inst((x, y, bw, bh), radii=rr, fill=col, border=premul(rnd.random(), 0.2, 0.2, 1), params=(rnd.choice([0, 0, 3]), RECT, 0, 1)))
            elif kind == GRADIENT:
                out.append(inst((x, y, bw, bh), radii=rr, fill=col, uv=premul(rnd.random(), rnd.random(), 0.5, 1), params=(0, GRADIENT, 0, 1)))
            elif kind == SHADOW:
                out.append(inst((x, y, bw, bh), radii=rr, fill=premul(0, 0, 0, 0.5), params=(0, SHADOW, rnd.uniform(1, 8), 1)))
            elif kind == INSET:
                out.append(inst((x, y, bw, bh), radii=rr, fill=premul(0, 0, 0, 0.5), params=(0, INSET, rnd.choice([0, 4]), 1), uv=(2, 3, 0, 0)))
            elif kind == SEGMENT:
                out.append(inst((x, y, bw, bh), radii=(x, y, x + bw, y + bh), fill=col, params=(rnd.uniform(0.5, 4), SEGMENT, 0, 1)))
            else:
                out.append(inst((x, y, bw, bh), radii=rr, fill=col, border=premul(0.1, 0.1, 0.6, 1), params=(rnd.choice([2, 3.5]), DASHED, 0, 1), uv=(7, 4, 0, 0)))
    for _ in range(depth):
        out.append(end_layer())
    return w, h, [0.1, 0.1, 0.1, 1.0], out


def glyph(rect, uv=(0, 0), fill=(1, 1, 1, 1), exponent=1, page=0, clip=NO_CLIP, fade=(0, 0, 0, 0)):
    return inst(rect, fill=fill, params=(0, GLYPH, page, exponent), uv=(*uv, 0, 0), clip=clip, fade=fade)


def glyph_masks():
    # Sparse and dense coverage mixtures, including the quantization endpoints.
    masks = [
        (page, 0, y, [0 if (x + y) % 7 == 0 else (x * 13 + y * 23 + page * 91) % 256
                      for x in range(40)])
        for page in range(2) for y in range(20)
    ]
    masks.extend((0, 2043, y, [0, 64, 128, 220, 255]) for y in range(20))
    masks.extend((1, 0, y, [255, 128, 32, 255] * 4) for y in range(2044, 2048))
    return masks


# Header flag bit 1 turns dithering on; bit 2 draws LCD subpixel text (`Scene::lcd`).
FLAG_LCD = 2


def lcd_glyph(rect, uv=(0, 0), fill=(1, 1, 1, 1), exponent=1, page=0, clip=NO_CLIP, fade=(0, 0, 0, 0)):
    """An unfiltered subpixel glyph: radii.x is the LCD flag, the mask holds three texels a pixel."""
    return inst(rect, radii=(1, 0, 0, 0), fill=fill, params=(0, GLYPH, page, exponent), uv=(*uv, 0, 0), clip=clip, fade=fade)


def lcd_glyph_scenes():
    masks = glyph_masks()
    faint = premul(0.8, 0.38, 0.14, 0.53)
    ink = premul(0.17, 0.74, 0.91, 0.87)
    clip = [26.25, 23.75, 59.5, 39.25]
    origin = [20, 20, 64, 44]
    yield "lcd_rest", [lcd_glyph((13, 11, 13, 20))], masks, FLAG_LCD
    yield "lcd_fractional", [
        lcd_glyph((19.75, 11.25, 8.9, 16.5), (3, 2), fill=faint),
        lcd_glyph((39.125, 21.875, 6.75, 16.5), (5, 1), page=1, fill=ink),
    ], masks, FLAG_LCD
    yield "lcd_gamma", [
        lcd_glyph((2 + k * 10, 2 + j * 9, 8, 8), (k, j), fill=ink, exponent=e)
        for j in range(3) for k, e in enumerate([0.25, 0.69, 1.0, 1.45, 2.2, 4.0, 0.0, -0.25])
    ], masks, FLAG_LCD
    yield "lcd_gamma_cache", [
        lcd_glyph((3 + (k % 7) * 12, 2 + (k // 7) * 8, 9, 8), (7, 6), fill=faint, exponent=e, page=k % 2)
        for k, e in enumerate([0.4 + n / 10 for n in range(23)] + [0.4, 0.5, 1.0, 1.3, 2.2])
    ], masks, FLAG_LCD
    yield "lcd_clip", [
        lcd_glyph((20, 20, 13, 24), fill=faint, exponent=0.69, clip=clip,
                  fade=fade_word((5, 8, -7, 6), origin, clip, 7)),
        lcd_glyph((12.5, 22, 13, 24), fill=ink, exponent=1.55,
                  clip=[14.75, 24.25, 35.75, 44.25]),
    ], masks, FLAG_LCD
    yield "lcd_vertical_fade", [
        lcd_glyph((3, 2, 13, 20), fill=ink, exponent=0.72,
                  clip=[0, 3.75, 55, 21.25],
                  fade=fade_word((0, -7.125, 0, 5.75), (0, 1, 55, 24), [0, 3.75, 55, 21.25])),
    ], masks, FLAG_LCD
    yield "lcd_translucent", [
        inst((11, 10, 47, 35), radii=(5, 5, 5, 5), fill=faint),
        lcd_glyph((14, 15, 13, 20), fill=ink, exponent=0.81),
        lcd_glyph((19, 18, 13, 20), fill=faint, exponent=1.29, page=1),
        lcd_glyph((15, 15, 13, 20), fill=faint, exponent=2.7),
    ], masks, FLAG_LCD | 1
    yield "lcd_layer", [
        layer((8, 8, 63, 35), 0.65),
        lcd_glyph((10, 10, 13, 20), fill=ink, exponent=1.67),
        lcd_glyph((19, 15, 13, 20), fill=faint, exponent=0.72, page=1),
        end_layer(),
    ], masks, FLAG_LCD
    yield "lcd_additive", [
        layer((8, 8, 63, 35), 0.62, additive=True),
        lcd_glyph((12, 11, 13, 20), fill=ink, exponent=0.73),
        lcd_glyph((16, 12, 13, 20), fill=ink, exponent=1.21, page=1),
        lcd_glyph((20, 14, 13, 20), fill=faint, exponent=1.33),
        end_layer(),
    ], masks, FLAG_LCD
    yield "lcd_atlas_edges", [
        lcd_glyph((-3.5, 7, 8, 22), (-5, -5), fill=ink),
        lcd_glyph((28.25, 11, 9, 17), (2043, 2), fill=faint),
        lcd_glyph((55, 20, 7, 20), (-1, 2044), page=1),
        lcd_glyph((5, 35, 12, 15), (58, 60), page=1),
    ], masks, FLAG_LCD


def glyph_scenes():
    masks = glyph_masks()
    faint = premul(0.8, 0.38, 0.14, 0.53)
    ink = premul(0.17, 0.74, 0.91, 0.87)
    clip = [26.25, 23.75, 59.5, 39.25]
    origin = [20, 20, 64, 44]
    yield "glyph_rest", [glyph((13, 11, 40, 20))], masks, 0
    yield "glyph_fractional", [
        glyph((19.75, 11.25, 24.9, 16.5), (3, 2), fill=faint),
        glyph((39.125, 21.875, 18.75, 16.5), (5, 1), page=1, fill=ink),
    ], masks, 0
    yield "glyph_gamma", [
        glyph((2 + k * 11, 2 + j * 9, 12, 8), (k, j), fill=ink, exponent=e)
        for j in range(5) for k, e in enumerate([0.25, 0.69, 1.0, 1.45, 2.2, 4.0, 0.0, -0.25])
    ], masks, 0
    yield "glyph_gamma_cache", [
        glyph((3 + (k % 7) * 12, 2 + (k // 7) * 8, 12, 8), (7, 6), fill=faint, exponent=e, page=k % 2)
        for k, e in enumerate([0.4 + n / 10 for n in range(23)] + [0.4, 0.5, 1.0, 1.3, 2.2])
    ], masks, 0
    yield "glyph_atlas_edges", [
        glyph((-3.5, 7, 20, 22), (-5, -5), fill=ink),
        glyph((28.25, 11, 23, 17), (2043, 2), fill=faint),
        glyph((55, 20, 17, 20), (-1, 2044), page=1),
        glyph((5, 35, 32, 15), (58, 60), page=1),
    ], masks, 0
    yield "glyph_clip", [
        glyph((20, 20, 44, 24), fill=faint, exponent=0.69, clip=clip,
              fade=fade_word((5, 8, -7, 6), origin, clip, 7)),
        glyph((12.5, 22, 44, 24), fill=ink, exponent=1.55,
              clip=[14.75, 24.25, 35.75, 44.25]),
    ], masks, 0
    yield "glyph_vertical_fade", [
        glyph((3, 2, 40, 20), fill=ink, exponent=0.72,
              clip=[0, 3.75, 55, 21.25],
              fade=fade_word((0, -7.125, 0, 5.75), (0, 1, 55, 24), [0, 3.75, 55, 21.25])),
    ], masks, 0
    yield "glyph_translucent", [
        inst((11, 10, 47, 35), radii=(5, 5, 5, 5), fill=faint),
        glyph((14, 15, 40, 20), fill=ink, exponent=0.81),
        glyph((19, 18, 40, 20), fill=faint, exponent=1.29, page=1),
        glyph((15, 15, 40, 20), fill=faint, exponent=2.7),
    ], masks, 1
    yield "glyph_layer", [
        layer((8, 8, 63, 35), 0.65),
        glyph((10, 10, 40, 20), fill=ink, exponent=1.67),
        glyph((19, 15, 40, 20), fill=faint, exponent=0.72, page=1),
        end_layer(),
    ], masks, 0
    yield "glyph_additive", [
        layer((8, 8, 63, 35), 0.62, additive=True),
        glyph((12, 11, 40, 20), fill=ink, exponent=0.73),
        glyph((16, 12, 40, 20), fill=ink, exponent=1.21, page=1),
        glyph((20, 14, 40, 20), fill=faint, exponent=1.33),
        end_layer(),
    ], masks, 0


if __name__ == "__main__":
    d = sys.argv[1]
    scenes = {
        "rects": scene_rects(), "borders": scene_borders(), "gradients": scene_gradients(),
        "shadows": scene_shadows(), "strokes": scene_strokes(),
        **{"random%d" % k: scene_random(k, 150) for k in range(1, 25)},
        "dashed": scene_dashed(), "layers": scene_layers(),
        "blend": scene_blend(), "blend_half": scene_blend(opacity=0.6), "blend_nested": scene_blend(nested=True),
        **{"rlayers%d" % k: scene_random_layers(k) for k in range(1, 13)},
    }
    flags = {"dither": 1, "dither_layers": 1}
    for k in range(1, 5):
        scenes["rdither%d" % k] = scene_random(k, 150)
        flags["rdither%d" % k] = 1
    scenes["dither"] = scene_dither()
    scenes["dither_layers"] = scene_layers()
    for name, (w, h, clear, insts) in scenes.items():
        write("%s/%s.scene" % (d, name), w, h, clear, insts, flags.get(name, 0))
    for name, insts, masks, flag in [*glyph_scenes(), *lcd_glyph_scenes()]:
        write("%s/%s.scene" % (d, name), 90, 52, [0.12, 0.08, 0.175, 0.6], insts, flag, masks)
