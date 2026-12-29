# Mojo counterpart of golden/lottie_zip/rust_driver. For each `.lottie` archive it opens the
# archive with the ported `DotLottieArchive` and prints the same text dump as the Rust driver.
#
# Run from the repo root:
#   pixi run mojo run --Werror --fp-mode contract=off -I crates -I port \
#     crates/rune_vector/golden/lottie_zip/mojo_driver/main.mojo
#
# Notes: the Rust driver lists the archive directory, so the file list here is the sorted list of
# the archives written by gen_archives.py. Byte payloads are checksummed with the same modular
# hash (h = (h*31 + b) mod 1e9+7) in both drivers.

from std.pathlib import Path

from rune_vector.lottie.dotlottie.archive import DotLottieArchive
from rune_vector.lottie.limits import LottieError

comptime ARCHIVES = "crates/rune_vector/golden/lottie_zip/archives/"
comptime MODULUS = 1000000007


def checksum(bytes: List[UInt8]) -> Int:
    var h = 0
    for b in bytes:
        h = (h * 31 + Int(b)) % MODULUS
    return h


def join_ids(ids: List[String]) -> String:
    var out = String("")
    for i in range(len(ids)):
        if i > 0:
            out += ","
        out += ids[i]
    return out


def main() raises:
    var names = List[String]()
    names.append("bad_manifest.lottie")
    names.append("good_deflate.lottie")
    names.append("good_stored.lottie")
    names.append("missing_animation.lottie")
    names.append("no_initial.lottie")
    names.append("not_zip.lottie")
    names.append("traversal.lottie")

    for name in names:
        var bytes = Path(ARCHIVES + name).read_bytes()
        print("file " + name)
        var err = LottieError(0, "")
        var opened = DotLottieArchive.open(bytes, err)
        if not opened:
            print("open ERR")
            continue
        var archive = opened.value().copy()
        print("open ok")
        var ids = archive.animation_ids()
        print("ids " + join_ids(ids))
        var def_id = archive.default_animation_id()
        if def_id:
            print("default " + def_id.value())
        else:
            print("default -")
        var entries = archive.entry_names()
        print("entries " + String(len(entries)))
        for entry in entries:
            print("entry " + entry)
        for id in ids:
            var e2 = LottieError(0, "")
            var json = archive.animation_json(id, e2)
            if json:
                var data = json.value().copy()
                print("anim " + id + " len " + String(len(data)) + " hash " + String(checksum(data)))
            else:
                print("anim " + id + " ERR")
        for path in archive.image_paths():
            var e3 = LottieError(0, "")
            var img = archive.image_bytes(path, e3)
            if img:
                var data = img.value().copy()
                print("image " + path + " len " + String(len(data)) + " hash " + String(checksum(data)))
            elif e3.kind != 0:
                print("image " + path + " ERR")
            else:
                print("image " + path + " none")
    print("total files=" + String(len(names)))
