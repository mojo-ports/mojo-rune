# Rust-backed cases from system_fonts/android/xml.rs parse_familyset font style policy.

def android_italic_style_cases() -> List[Tuple[String, Bool]]:
    return [
        ("italic", True),
        ("ITALIC", True),
        (" italic \t", True),
        ("oblique", True),
        ("OBLIQUE", True),
        (" oblique\n", True),
        ("normal", False),
        ("", False),
        ("italicized", False),
        ("obliqué", False),
    ]
