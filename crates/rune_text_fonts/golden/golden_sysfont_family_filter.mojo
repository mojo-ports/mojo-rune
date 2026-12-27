# Rust-backed truth rows from coverage.rs::non_emoji.

def non_emoji_family_cases() -> List[Tuple[String, String, Bool]]:
    return [
        ("Apple Symbols", "Apple Color Emoji", True),
        ("Apple Color Emoji", "Apple Color Emoji", False),
        ("Other Emoji Symbols", "Apple Color Emoji", False),
        ("emoji", "Apple Color Emoji", True),
        ("Emoji", "", False),
        ("Symbola", "", True),
        ("Apple Color Emoji", "", False),
    ]


@fieldwise_init
struct NonEmojiFilterCase(Movable):
    var names: List[String]
    var emoji_name: String
    var expected: List[String]


def non_emoji_filter_cases() -> List[NonEmojiFilterCase]:
    return [
        NonEmojiFilterCase(
            ["Symbols", "Apple Color Emoji", "Emoji Compat", "Inter", "emoji"],
            "Apple Color Emoji",
            ["Symbols", "Inter", "emoji"],
        ),
        NonEmojiFilterCase(["Emoji", "Noto Sans Symbols", "Noto Color Emoji"], "", ["Noto Sans Symbols"]),
        NonEmojiFilterCase(["First", "Second"], "Second", ["First"]),
    ]
