# Rust-backed cases from system_fonts/android/xml.rs parse_familyset variant mapping.

def android_family_variant_cases() -> List[Tuple[String, UInt8]]:
    return [
        ("compact", UInt8(1)),
        ("COMPACT", UInt8(1)),
        (" compact \t", UInt8(1)),
        ("elegant", UInt8(2)),
        ("ELEGANT", UInt8(2)),
        (" elegant\n", UInt8(2)),
        ("", UInt8(0)),
        ("normal", UInt8(0)),
        ("Compactish", UInt8(0)),
    ]
