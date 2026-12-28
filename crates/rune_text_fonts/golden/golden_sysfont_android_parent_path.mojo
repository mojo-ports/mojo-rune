# Rust-backed cases from system_fonts/android.rs::resolve_font_in_dirs path guard.

def android_parent_path_cases() -> List[Tuple[String, Bool]]:
    return [
        ("font.ttf", False),
        ("fonts/font.ttf", False),
        ("./font.ttf", False),
        ("../font.ttf", True),
        ("fonts/../font.ttf", True),
        ("..", True),
        (".../font.ttf", False),
        ("..font.ttf", False),
        ("fonts\\..\\font.ttf", False),
        ("/system/fonts/font.ttf", False),
    ]
