#!/usr/bin/env python3
"""Set AAT feat type 6's exclusive bit in a temporary Apple Chancery copy."""

from pathlib import Path
import struct
import sys


def main() -> None:
    source, destination = map(Path, sys.argv[1:3])
    data = bytearray(source.read_bytes())
    if data[:4] == b"ttcf":
        raise SystemExit("fixture patch expects the standalone Apple Chancery TTF")
    count = struct.unpack_from(">H", data, 4)[0]
    feat_offset = feat_length = None
    for index in range(count):
        record = 12 + index * 16
        if data[record : record + 4] == b"feat":
            feat_offset, feat_length = struct.unpack_from(">II", data, record + 8)
            break
    if feat_offset is None or feat_length is None or feat_length < 12:
        raise SystemExit("font has no valid feat table")
    feature_count = struct.unpack_from(">H", data, feat_offset + 4)[0]
    if 12 + feature_count * 12 > feat_length:
        raise SystemExit("malformed feat records")
    found = False
    for index in range(feature_count):
        record = feat_offset + 12 + index * 12
        feature_type = struct.unpack_from(">H", data, record)[0]
        if feature_type == 6:  # Number spacing: tnum/pnum.
            flags_offset = record + 10
            flags = struct.unpack_from(">H", data, flags_offset)[0]
            struct.pack_into(">H", data, flags_offset, flags | 0x8000)
            found = True
            break
    if not found:
        raise SystemExit("font has no AAT number-spacing feature record")
    destination.write_bytes(data)


if __name__ == "__main__":
    main()
