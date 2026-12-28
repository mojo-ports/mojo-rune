# Rust-backed cases from system_fonts/android/xml.rs XmlScanner::next_token attribute assignment branch.

def android_xml_attribute_equals_cases() -> List[Tuple[String, Int, Bool, Int]]:
    return [
        ("=\"400\"", 0, True, 1),
        (" \t= \nvalue", 0, True, 5),
        ("  value", 0, False, 2),
        ("\t=", 0, True, 2),
        ("\r\n", 0, False, 2),
        ("", 0, False, 0),
        ("x=value", 1, True, 2),
        ("=\t東京", 0, True, 2),
    ]
