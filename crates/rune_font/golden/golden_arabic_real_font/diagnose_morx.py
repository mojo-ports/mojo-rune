from pathlib import Path
import subprocess
import sys


def u16(data: bytes | bytearray, off: int) -> int:
    return int.from_bytes(data[off : off + 2], "big")


def u32(data: bytes | bytearray, off: int) -> int:
    return int.from_bytes(data[off : off + 4], "big")


def table_records(data: bytes) -> dict[str, tuple[int, int]]:
    face = u32(data, 12)
    count = u16(data, face + 4)
    records = {}
    for index in range(count):
        off = face + 12 + index * 16
        tag = data[off : off + 4].decode("ascii")
        records[tag] = (u32(data, off + 8), u32(data, off + 12))
    return records


def outputs(binary: str, font: Path, text: str) -> list[str]:
    return subprocess.check_output([binary, str(font), text], text=True).splitlines()


def main() -> None:
    font = Path(sys.argv[1])
    rust_probe, mojo_probe, out_dir = sys.argv[2:5]
    text = sys.argv[5]
    out = Path(out_dir)
    out.mkdir(parents=True, exist_ok=True)
    data = font.read_bytes()
    tables = table_records(data)
    print(f"tables: {','.join(sorted(tables))}")
    print(f"GSUB present: {'GSUB' in tables}; GPOS present: {'GPOS' in tables}")

    morx, _ = tables["morx"]
    chain = morx + 8
    default_flags = u32(data, chain)
    feature_count = u32(data, chain + 8)
    subtable_count = u32(data, chain + 12)
    cursor = chain + 16 + feature_count * 12
    subtables = []
    for index in range(subtable_count):
        length = u32(data, cursor)
        coverage = u32(data, cursor + 4)
        feature_flags = u32(data, cursor + 8)
        subtables.append((index, coverage & 0xFF, coverage, feature_flags, data[cursor : cursor + length]))
        cursor += length
    print(f"morx default flags: 0x{default_flags:08x}; {subtable_count} subtables")
    for index, kind, coverage, flags, _ in subtables:
        print(f"morx[{index}]: type={kind}; coverage=0x{coverage:08x}; feature_flags=0x{flags:08x}")

    rust = outputs(rust_probe, font, text)
    mojo = outputs(mojo_probe, font, text)
    if rust[0] != mojo[0]:
        print("Cmap probe differs:")
        print("Rust", rust[0])
        print("Mojo", mojo[0])
    else:
        print("Cmap probe matches:", rust[0])
    print("Full ShapePlan base:")
    print("Rust", rust[1])
    print("Mojo", mojo[1])
    for tag in ("isol", "fina", "medi", "init", "rlig", "rclt", "calt", "liga", "clig", "mark", "mkmk"):
        r_line = next(line for line in rust if line.startswith(tag + "|"))
        m_line = next(line for line in mojo if line.startswith(tag + "|"))
        r_base = rust[1].split("|", 1)[1]
        m_base = mojo[1].split("|", 1)[1]
        print(f"OT feature off {tag}: Rust_changed={r_line.split('|', 1)[1] != r_base}; Mojo_changed={m_line.split('|', 1)[1] != m_base}")

    for index, kind, coverage, flags, subtable in subtables:
        variant = bytearray(data)
        chain_length = 16 + feature_count * 12 + len(subtable)
        variant[chain + 4 : chain + 8] = chain_length.to_bytes(4, "big")
        variant[chain + 12 : chain + 16] = (1).to_bytes(4, "big")
        start = chain + 16 + feature_count * 12
        variant[start : start + len(subtable)] = subtable
        path = out / f"morx-{index}.ttc"
        path.write_bytes(variant)
        r_row = outputs(rust_probe, path, text)[1]
        m_row = outputs(mojo_probe, path, text)[1]
        print(f"isolated morx[{index}] type={kind} flags=0x{flags:08x}: {'MATCH' if r_row == m_row else 'MISMATCH'}")
        if r_row != m_row:
            print("  Rust", r_row)
            print("  Mojo", m_row)


if __name__ == "__main__":
    main()
