#!/usr/bin/env python3
"""Deterministically generate the .lottie test archives into archives/.

Usage: python3 gen_archives.py   (output is relative to this file; re-running is byte-identical)
Animations are copied from the Lottie corpus (golden/lottie_corpus/corpus) so they are valid.
"""
import os
import zipfile

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(HERE, "archives")
CORPUS = os.path.join(HERE, "..", "lottie_corpus", "corpus")


def load(name):
    with open(os.path.join(CORPUS, name), "rb") as f:
        return f.read()


def manifest(ids, initial=None):
    anims = ",".join('{"id":"%s"}' % i for i in ids)
    init = ',"initialAnimation":"%s"' % initial if initial else ""
    return ('{"version":"1","generator":"golden","animations":[%s]%s}' % (anims, init)).encode()


PIXEL = bytes(range(0, 256, 3))  # deterministic 86-byte image payload


def write(name, entries, method, raw=None):
    path = os.path.join(OUT, name)
    if raw is not None:
        with open(path, "wb") as f:
            f.write(raw)
        return
    with zipfile.ZipFile(path, "w", compression=method) as z:
        for arc_name, data in entries:
            info = zipfile.ZipInfo(arc_name, date_time=(2020, 1, 1, 0, 0, 0))
            info.compress_type = method
            z.writestr(info, data)


def main():
    os.makedirs(OUT, exist_ok=True)
    a, b = load("lottie_000.json"), load("lottie_001.json")
    base = [
        ("manifest.json", manifest(["a", "b"], "b")),
        ("animations/a.json", a),
        ("animations/b.json", b),
        ("images/pixel.png", PIXEL),
    ]
    write("good_stored.lottie", base, zipfile.ZIP_STORED)
    write("good_deflate.lottie", base, zipfile.ZIP_DEFLATED)
    write("no_initial.lottie", [
        ("manifest.json", manifest(["a", "b"])),
        ("animations/a.json", a),
        ("animations/b.json", b),
    ], zipfile.ZIP_DEFLATED)
    write("missing_animation.lottie", [
        ("manifest.json", manifest(["zz"])),
        ("animations/a.json", a),
    ], zipfile.ZIP_DEFLATED)
    write("traversal.lottie", [
        ("manifest.json", manifest(["a"])),
        ("../evil.json", a),
    ], zipfile.ZIP_STORED)
    write("bad_manifest.lottie", [
        ("manifest.json", b"{not json"),
        ("animations/a.json", a),
    ], zipfile.ZIP_STORED)
    write("not_zip.lottie", None, None, raw=b"plain text, not an archive\n" * 4)


if __name__ == "__main__":
    main()
