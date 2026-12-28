#!/usr/bin/env python3
"""Deterministically generate 100 Bodymovin/Lottie JSON files into corpus/.

Usage: python3 gen_corpus.py   (run from any directory; output is relative to this file)
Fixed seed, so re-running produces byte-identical files.
"""
import json
import os
import random

SEED = 78
COUNT = 100
HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(HERE, "corpus")


def r3(rng, lo, hi):
    return round(rng.uniform(lo, hi), 3)


def static(v):
    return {"a": 0, "k": v}


def keyed(rng, values, t_end, easing=True):
    """Two-or-three keyframe animated property; values is a list of value arrays/scalars."""
    keys = []
    n = len(values)
    for i, v in enumerate(values):
        t = round(t_end * i / (n - 1)) if n > 1 else 0
        key = {"t": t, "s": v if isinstance(v, list) else [v]}
        if i < n - 1:
            key["e"] = values[i + 1] if isinstance(values[i + 1], list) else [values[i + 1]]
            if easing:
                key["i"] = {"x": [0.42], "y": [1]}
                key["o"] = {"x": [0.58], "y": [0]}
        keys.append(key)
    # the final key carries only the time, as in Bodymovin exports
    keys.append({"t": t_end})
    return {"a": 1, "k": keys}


def maybe_animated(rng, value, t_end, spread):
    if rng.random() < 0.5:
        return static(value)
    vals = [value, [v + rng.uniform(-spread, spread) for v in value] if isinstance(value, list)
            else value + rng.uniform(-spread, spread)]
    return keyed(rng, vals, t_end)


def color(rng):
    return [r3(rng, 0, 1), r3(rng, 0, 1), r3(rng, 0, 1), 1]


def transform_block(rng, t_end, anchor=(0, 0)):
    pos = [r3(rng, 20, 280), r3(rng, 20, 280)]
    return {
        "o": maybe_animated(rng, 100.0, t_end, 40),
        "r": maybe_animated(rng, 0.0, t_end, 180),
        "p": maybe_animated(rng, pos, t_end, 60),
        "a": static(list(anchor)),
        "s": maybe_animated(rng, [100.0, 100.0], t_end, 50),
    }


def path_shape(rng, t_end):
    n = rng.randint(3, 6)
    verts, ins, outs = [], [], []
    for _ in range(n):
        verts.append([r3(rng, -60, 60), r3(rng, -60, 60)])
        ins.append([r3(rng, -10, 0), r3(rng, -10, 0)])
        outs.append([r3(rng, 0, 10), r3(rng, 0, 10)])
    shape = {"c": True, "v": verts, "i": ins, "o": outs}
    if rng.random() < 0.5:
        return {"ty": "sh", "ks": static(shape)}
    # animated path: second keyframe has the same vertex count so interpolation is defined
    moved = {"c": True,
             "v": [[x + r3(rng, -20, 20), y + r3(rng, -20, 20)] for x, y in verts],
             "i": ins, "o": outs}
    return {"ty": "sh", "ks": {"a": 1, "k": [
        {"t": 0, "s": [shape], "e": [moved], "i": {"x": [0.5], "y": [1]}, "o": {"x": [0.5], "y": [0]}},
        {"t": t_end}]}}


def shape_item(rng, kind, t_end):
    if kind == "rect":
        return {"ty": "rc", "d": 1, "p": maybe_animated(rng, [0, 0], t_end, 30),
                "s": maybe_animated(rng, [r3(rng, 20, 120), r3(rng, 20, 120)], t_end, 30),
                "r": static(r3(rng, 0, 12))}
    if kind == "ellipse":
        return {"ty": "el", "d": 1, "p": maybe_animated(rng, [0, 0], t_end, 30),
                "s": maybe_animated(rng, [r3(rng, 20, 120), r3(rng, 20, 120)], t_end, 30)}
    return path_shape(rng, t_end)


def group(rng, t_end, rich):
    kind = rng.choice(["rect", "ellipse", "path"])
    items = [shape_item(rng, kind, t_end)]
    if rng.random() < 0.5:
        items.append({"ty": "fl", "c": static(color(rng)), "o": maybe_animated(rng, 100.0, t_end, 30),
                      "r": 1})
    else:
        items.append({"ty": "gf", "o": static(100), "r": 1, "t": 0,
                      "s": static([0, 0]), "e": static([100, 0]),
                      "g": {"p": 2, "k": {"a": 0, "k": [0, 1, 0, 0, 1, 0, 0, 1]}}})
    if rng.random() < 0.6:
        items.append({"ty": "st", "c": static(color(rng)), "o": static(100),
                      "w": maybe_animated(rng, 4.0, t_end, 2), "lc": 2, "lj": 2})
    if rich:
        if rng.random() < 0.6:
            items.append({"ty": "tm", "s": static(0), "e": keyed(rng, [0.0, 100.0], t_end),
                          "o": static(0), "m": 1})
        if rng.random() < 0.5:
            items.append({"ty": "rp", "c": static(rng.randint(2, 5)), "o": static(0), "m": 1,
                          "tr": {"ty": "tr", "p": static([30, 0]), "a": static([0, 0]),
                                 "s": static([90, 90]), "r": static(0), "so": static(100),
                                 "eo": static(60)}})
    items.append({"ty": "tr", "a": static([0, 0]), "p": static([0, 0]), "s": static([100, 100]),
                  "r": static(0), "o": static(100), "sk": static(0), "sa": static(0)})
    return {"ty": "gr", "it": items, "nm": "group " + kind, "np": 3, "cix": 2, "bm": 0, "ix": 1,
            "mn": "ADBE Vector Group", "hd": False}


def shape_layer(rng, index, t_end, fr, rich, matte_mode=None):
    layer = {
        "ddd": 0, "ind": index, "ty": 4, "nm": "shape %d" % index,
        "sr": 1, "ks": transform_block(rng, t_end), "ao": 0,
        "shapes": [group(rng, t_end, rich) for _ in range(rng.randint(1, 2))],
        "ip": 0, "op": t_end, "st": 0, "bm": 0,
    }
    if matte_mode is not None:
        layer["tt"] = matte_mode
    return layer


def matte_source_layer(rng, index, t_end):
    layer = shape_layer(rng, index, t_end, 30, False)
    layer["td"] = 1
    return layer


def precomp_layer(rng, index, t_end, ref, w, h):
    return {"ddd": 0, "ind": index, "ty": 0, "nm": "precomp %d" % index, "refId": ref,
            "sr": 1, "ks": transform_block(rng, t_end), "ao": 0, "w": w, "h": h,
            "ip": 0, "op": t_end, "st": 0, "bm": 0}


def build(i):
    rng = random.Random(SEED * 1000 + i)
    fr = rng.choice([24, 25, 30, 60])
    t_end = rng.choice([30, 45, 60, 90])
    w = rng.choice([128, 256, 320, 512])
    h = rng.choice([128, 256, 240, 512])
    doc = {"v": "5.7.4", "fr": fr, "ip": 0, "op": t_end, "w": w, "h": h, "nm": "corpus %03d" % i,
           "ddd": 0, "assets": [], "layers": []}
    kind = i % 10
    if kind == 8:
        # precomposition: a child composition referenced by a precomp layer
        child_id = "comp_%03d" % i
        child = {"id": child_id, "layers": [shape_layer(rng, 1, t_end, fr, False),
                                             shape_layer(rng, 2, t_end, fr, False)]}
        doc["assets"].append(child)
        doc["layers"].append(precomp_layer(rng, 1, t_end, child_id, w, h))
    elif kind == 9:
        # alpha matte: the matte source (td=1) sits directly above the matted layer (tt=1);
        # array order is top-first
        matted = shape_layer(rng, 1, t_end, fr, True, matte_mode=1)
        doc["layers"] = [matte_source_layer(rng, 0, t_end), matted,
                         shape_layer(rng, 2, t_end, fr, True)]
    else:
        for n in range(rng.randint(2, 4)):
            rich = (i + n) % 3 != 0
            doc["layers"].append(shape_layer(rng, n + 1, t_end, fr, rich))
    return doc


def main():
    os.makedirs(OUT, exist_ok=True)
    for i in range(COUNT):
        doc = build(i)
        path = os.path.join(OUT, "lottie_%03d.json" % i)
        with open(path, "w", encoding="utf-8") as f:
            json.dump(doc, f, indent=1, sort_keys=True)
            f.write("\n")
    print("wrote %d files to %s" % (COUNT, OUT))


if __name__ == "__main__":
    main()
