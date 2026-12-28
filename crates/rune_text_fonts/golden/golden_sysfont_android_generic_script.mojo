# Rust-backed cases from system_fonts/android/select.rs::is_generic_lang_for_script.

def android_generic_script_cases() -> List[Tuple[String, String, Bool]]:
    return [
        ("ar", "arab", True), ("he", "hebr", True), ("iw", "hebr", True),
        ("hi", "deva", True), ("bn", "beng", True), ("th", "thai", True),
        ("lo", "laoo", True), ("my", "mymr", True), ("km", "khmr", True),
        ("bo", "tibt", True), ("am", "ethi", True), ("ta", "taml", True),
        ("te", "telu", True), ("kn", "knda", True), ("ml", "mlym", True),
        ("gu", "gujr", True), ("pa", "guru", True), ("or", "orya", True),
        ("si", "sinh", True), ("ka", "geor", True), ("hy", "armn", True),
        ("el", "grek", True),
        ("fa", "arab", False), ("yi", "hebr", False), ("mr", "deva", False),
        ("as", "beng", False), ("ti", "ethi", False), ("ar", "Arab", False),
        ("AR", "arab", False), ("en", "latn", False), ("ja", "jpan", False),
    ]
