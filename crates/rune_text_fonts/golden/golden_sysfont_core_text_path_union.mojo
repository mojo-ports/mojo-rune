# Rust-backed cases from core_text.rs::family_files.

@fieldwise_init
struct CoreTextPathUnionCase(Movable):
    var families: List[List[String]]
    var expected: List[String]


def core_text_path_union_cases() -> List[CoreTextPathUnionCase]:
    return [
        CoreTextPathUnionCase(
            [["/Fonts/A-Regular.ttc", "/Fonts/A-Bold.ttc"], ["/Fonts/B.ttc", "/Fonts/A-Regular.ttc"]],
            ["/Fonts/A-Regular.ttc", "/Fonts/A-Bold.ttc", "/Fonts/B.ttc"],
        ),
        CoreTextPathUnionCase(
            [["/Fonts//./A.ttc"], ["/Fonts/A.ttc", "/Fonts/B.ttc"]],
            ["/Fonts//./A.ttc", "/Fonts/B.ttc"],
        ),
        CoreTextPathUnionCase([[], ["/Fonts/C.ttc"], []], ["/Fonts/C.ttc"]),
        CoreTextPathUnionCase([], []),
    ]
