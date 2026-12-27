# Rust-backed cases from core_text.rs::has_supported_outlines.

@fieldwise_init
struct OutlineTablesCase(Movable):
    var tags: List[UInt32]
    var expected: Bool


def outline_tables_cases() -> List[OutlineTablesCase]:
    return [
        OutlineTablesCase([UInt32(0x676C7966)], True),  # glyf
        OutlineTablesCase([UInt32(0x43464620)], True),  # CFF
        OutlineTablesCase([UInt32(0x43464632)], True),  # CFF2
        OutlineTablesCase([UInt32(0x6876676C)], True),  # hvgl
        OutlineTablesCase([UInt32(0x434F4C52), UInt32(0x73626978)], False),  # COLR, sbix
        OutlineTablesCase([UInt32(0x6C6F6361), UInt32(0x68656164)], False),  # loca, head
        OutlineTablesCase([UInt32(0x43464620), UInt32(0x676C7966)], True),
        OutlineTablesCase([], False),
    ]
