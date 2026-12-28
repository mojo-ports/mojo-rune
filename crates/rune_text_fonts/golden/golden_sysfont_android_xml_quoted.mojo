# Rust-backed cases from system_fonts/android/xml.rs quoted attribute scan.

def android_xml_quoted_cases() -> List[Tuple[String, Int, UInt8, Optional[String], Int]]:
    return [
        ("\"400\" next", 1, UInt8(34), Optional[String]("400"), 5),
        ("'' tail", 1, UInt8(39), Optional[String](""), 2),
        ("\"a'b\"x", 1, UInt8(34), Optional[String]("a'b"), 5),
        ("'a\"b'", 1, UInt8(39), Optional[String]("a\"b"), 5),
        ("\"東京\"", 1, UInt8(34), Optional[String]("東京"), 8),
        ("\"unterminated", 1, UInt8(34), Optional[String](), 13),
        ("", 0, UInt8(34), Optional[String](), 0),
        ("abc''", 4, UInt8(39), Optional[String](""), 5),
    ]
