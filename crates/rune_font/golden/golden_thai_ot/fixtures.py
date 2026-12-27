"""Generate small real OpenType layout tables for the Thai fallback decision."""

from pathlib import Path
import struct
import sys


def u16(*values):
    return struct.pack(">" + "H" * len(values), *values)


def u32(*values):
    return struct.pack(">" + "I" * len(values), *values)


def records(values):
    cursor = 2 + 6 * len(values)
    headers, content = bytearray(), bytearray()
    for tag, data in values:
        headers.extend(tag.encode("ascii") + u16(cursor))
        content.extend(data)
        cursor += len(data)
    return u16(len(values)) + headers + content


def lang(required=None, indices=()):
    return u16(0, required if required is not None else 0xFFFF, len(indices), *indices)


def script(default=None, alternate=None):
    contents = b""
    if alternate is not None:
        contents = b"THA " + u16(10) + alternate
    return u16(4 + len(contents) if default is not None else 0, int(alternate is not None)) + contents + (default or b"")


def feature(count):
    return u16(0, count, *([0] * count))


def variation(replacement):
    condition = u16(1) + u32(6) + u16(1, 0, 4096, 12288)
    substitutions = u16(1, 0, 1, 0) + u32(12) + feature(replacement)
    return u16(1, 0) + u32(1, 16, 16 + len(condition)) + condition + substitutions


def layout(scripts, features, replacement=None):
    sl = records(scripts)
    fl = records([(tag, feature(count)) for tag, count in features])
    ll = u16(1, 4, 1, 0, 0)
    start = 10 if replacement is None else 14
    header = u16(1, int(replacement is not None), start, start + len(sl), start + len(sl) + len(fl))
    if replacement is None:
        return header + sl + fl + ll
    return header + u32(start + len(sl) + len(fl) + len(ll)) + sl + fl + ll + variation(replacement)


fixtures = [
    layout([("thai", script(lang()))], []),
    layout([("latn", script(lang(indices=(0,))))], [("ccmp", 1)]),
    layout([("DFLT", script(lang(required=0)))], [("mark", 1)]),
    layout([("latn", script(lang(), lang(indices=(0,))))], [("mkmk", 1)]),
    layout([("latn", script(lang(required=7, indices=(9, 0))))], [("mark", 1)]),
    layout([("latn", script(lang(required=0)))], [("mark", 0)], 1),
    layout([("latn", script(lang(indices=(0,))))], [("ccmp", 1)], 0),
    layout([("latn", script(lang(indices=(0, 1))))], [("mark", 0), ("mkmk", 1)]),
    layout([("latn", script(None, lang(required=0)))], [("ccmp", 1)]),
    layout([("latn", script(lang(indices=(0,))))], [("kern", 1)]),
]
for index, data in enumerate(fixtures, 1):
    (Path(sys.argv[1]) / f"{index}.bin").write_bytes(data)
