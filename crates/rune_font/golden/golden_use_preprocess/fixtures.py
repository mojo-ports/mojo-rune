"""Create real format-12 cmap tables with sparse mappings."""

from pathlib import Path
import struct
import sys


def cmap(cps):
    groups = b"".join(struct.pack(">III", cp, cp, index + 100)
                      for index, cp in enumerate(sorted(cps)))
    directory = struct.pack(">HHHHI", 0, 1, 3, 10, 12)
    header = struct.pack(">HHIII", 12, 0, 16 + len(groups), 0, len(cps))
    return directory + header + groups


pieces = {0x0308, 0x0301, 0x0F71, 0x0F72, 0x09C7, 0x09BE, 0x0DCF, 0x0DD9, 0x0DCA, 0x0DDC}
for index, cps in enumerate(({0x61}, pieces, {0x25CC}, pieces | {0x25CC}, (pieces - {0x0F72}) | {0x25CC})):
    (Path(sys.argv[1]) / f"{index}.bin").write_bytes(cmap(cps))
