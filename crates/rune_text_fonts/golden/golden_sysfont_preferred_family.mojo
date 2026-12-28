# Rust-backed selection cases from system_fonts/windows_fast_path.rs::select_preferred_family.

def preferred_family_order_cases() -> List[Tuple[List[String], String]]:
    return [
        (List[String](["IBM Plex Mono", "Inter"]), "IBM Plex Mono"),
        (List[String](["Missing", "inter"]), "Inter"),
        (List[String](["Missing"]), "Inter"),
        (List[String](), "Inter"),
    ]
