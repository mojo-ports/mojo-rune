# Rust-backed cases from system_fonts/android/xml.rs XmlScanner::next_token end-tag branch.

def android_xml_end_tag_cases() -> List[Tuple[String, Int, Optional[String], Int]]:
    return [
        ("</family>tail", 0, Optional[String]("family"), 9),
        ("x</ font-name \t>z", 1, Optional[String]("font-name"), 16),
        ("</>", 0, Optional[String](""), 3),
        ("</東京>", 0, Optional[String]("東京"), 9),
        ("</unterminated", 0, Optional[String](), 14),
        ("<other>", 0, Optional[String](), 7),
        ("</ok>", 1, Optional[String](), 5),
    ]
