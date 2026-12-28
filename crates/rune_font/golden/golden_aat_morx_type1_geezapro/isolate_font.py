from pathlib import Path
import sys


def u16(data: bytes | bytearray, offset: int) -> int:
    return int.from_bytes(data[offset : offset + 2], "big")


def u32(data: bytes | bytearray, offset: int) -> int:
    return int.from_bytes(data[offset : offset + 4], "big")


def patch_font(source: Path, destination: Path) -> None:
    data = bytearray(source.read_bytes())
    face = u32(data, 12)
    table_count = u16(data, face + 4)
    morx_offset = None
    for i in range(table_count):
        record = face + 12 + i * 16
        if data[record : record + 4] == b"morx":
            morx_offset = u32(data, record + 8)
            break
    if morx_offset is None:
        raise SystemExit("Geeza Pro has no morx table")

    chain = morx_offset + 8
    feature_count = u32(data, chain + 8)
    subtable_count = u32(data, chain + 12)
    cursor = chain + 16 + feature_count * 12
    selected = None
    for index in range(subtable_count):
        length = u32(data, cursor)
        if index == 2:
            coverage = u32(data, cursor + 4)
            flags = u32(data, cursor + 8)
            if coverage & 0xFF != 1 or flags != 4:
                raise SystemExit("unexpected Geeza Pro subtable 2 shape")
            selected = bytes(data[cursor : cursor + length])
            break
        cursor += length
    if selected is None:
        raise SystemExit("Geeza Pro morx subtable 2 missing")

    data[chain : chain + 16] = (
        (4).to_bytes(4, "big")
        + (16 + len(selected)).to_bytes(4, "big")
        + (0).to_bytes(4, "big")
        + (1).to_bytes(4, "big")
    )
    data[chain + 16 : chain + 16 + len(selected)] = selected
    destination.write_bytes(data)


if __name__ == "__main__":
    patch_font(Path(sys.argv[1]), Path(sys.argv[2]))
