# Rust-backed cases from installed.rs::DefaultFaceCache.

def default_face_cache_cost_cases() -> List[Tuple[String, String, Int, Int]]:
    return [
        ("a", "a.ttf", 32, 38),
        ("missing", "", 32, 39),
        ("family-name", "path/to/font.ttc", 48, 75),
    ]


def default_face_cache_eviction_expected() -> List[String]:
    return ["b.ttf", "c.ttf"]
