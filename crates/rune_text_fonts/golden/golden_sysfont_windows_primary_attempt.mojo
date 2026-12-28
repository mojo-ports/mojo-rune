# Rust-backed cases from windows_fast_path/direct.rs::try_load_primary_from_dir.

def windows_primary_attempt_cases() -> List[Tuple[UInt16, UInt16, List[String], List[String], Tuple[UInt16, Optional[String]]]]:
    return [
        (UInt16(0), UInt16(1), List[String](["msyh.ttc", "msyh.ttf"]), List[String](["msyh.ttc", "msyh.ttf"]), (UInt16(1), Optional[String]("msyh.ttc"))),
        (UInt16(0), UInt16(1), List[String](["msyh.ttc", "msyh.ttf"]), List[String](["msyh.ttf"]), (UInt16(1), Optional[String]("msyh.ttf"))),
        (UInt16(2), UInt16(1), List[String](["msyh.ttc", "msyh.ttf"]), List[String](), (UInt16(3), Optional[String]())),
        (UInt16(1), UInt16(1), List[String](["msyh.ttc"]), List[String](["msyh.ttc"]), (UInt16(1), Optional[String]())),
        (UInt16(4), UInt16(2), List[String](["segoeui.ttf"]), List[String](["segoeui.ttf"]), (UInt16(6), Optional[String]("segoeui.ttf"))),
    ]
