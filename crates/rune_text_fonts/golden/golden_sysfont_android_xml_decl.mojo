# Rust-backed cases from system_fonts/android/xml.rs XmlScanner::next_token declaration branch.

def android_xml_declaration_cases() -> List[Tuple[String, Int, Bool, Int]]:
    return [
        ("<!DOCTYPE fonts>tail", 0, True, 16),
        ("a<!ENTITY x 'v'>b", 1, True, 16),
        ("<!!>", 0, True, 4),
        ("<!東京>z", 0, True, 9),
        ("<!unfinished", 0, False, 12),
        ("<!", 0, False, 2),
        ("<other>", 0, False, 7),
        ("<!ok>", 1, False, 5),
    ]
