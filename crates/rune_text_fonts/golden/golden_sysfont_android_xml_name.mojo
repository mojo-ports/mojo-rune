# Rust-backed cases from system_fonts/android/xml.rs::XmlScanner::read_name.

def android_xml_name_cases() -> List[Tuple[String, Int, String, Int]]:
    return [
        ("font weight=400", 0, "font", 4),
        ("weight=400", 0, "weight", 6),
        ("font/>", 0, "font", 4),
        ("tag<tail", 0, "tag", 3),
        ("x\"value", 0, "x", 1),
        ("x'value", 0, "x", 1),
        ("  attr=value", 0, "", 0),
        ("名前=値", 0, "名前", 6),
        ("whole-name_2", 0, "whole-name_2", 12),
        ("abc", 3, "", 3),
    ]
