# Rust-backed cases from system_fonts/android/xml.rs parse_familyset ignore policy.

def android_family_ignore_cases() -> List[Tuple[String, Bool]]:
    return [
        ("true", True),
        ("TRUE", True),
        ("TrUe", True),
        ("false", False),
        ("true ", False),
        (" true", False),
        ("", False),
        ("trué", False),
        ("1", False),
    ]
