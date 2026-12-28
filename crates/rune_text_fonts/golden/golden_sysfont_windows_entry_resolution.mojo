# Rust-backed cases from windows_fast_path.rs::resolve_entries_in using MSYH file candidates.

def windows_entry_resolution_cases() -> List[Tuple[UInt16, List[String], List[String]]]:
    return [
        (UInt16(0), List[String](["msyh.ttc"]), List[String]()),
        (UInt16(1), List[String](["msyh.ttc", "msyh.ttf"]), List[String](["msyh.ttc"])),
        (UInt16(1), List[String](["msyh.ttf"]), List[String](["msyh.ttf"])),
        (UInt16(2), List[String](["msyhbd.ttf", "msyh.ttc"]), List[String](["msyhbd.ttf"])),
        (UInt16(2), List[String](["msyh.ttc"]), List[String](["msyh.ttc"])),
        (UInt16(6), List[String](["msyhl.ttf", "msyh.ttc"]), List[String](["msyhl.ttf", "msyh.ttc"])),
        (UInt16(3), List[String](["msyh.ttc"]), List[String](["msyh.ttc"])),
        (UInt16(4), List[String](), List[String]()),
    ]


def msyh_entry_table() -> List[Tuple[UInt16, List[String]]]:
    return [
        (UInt16(1), List[String](["msyh.ttc", "msyh.ttf"])),
        (UInt16(2), List[String](["msyhbd.ttc", "msyhbd.ttf"])),
        (UInt16(4), List[String](["msyhl.ttc", "msyhl.ttf"])),
    ]
