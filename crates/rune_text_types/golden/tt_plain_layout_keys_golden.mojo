from rune_core.tok import TextStyle
from rune_text_types.tt_plain_layout_keys import plain_layout_keys


def main():
    var style = TextStyle(12.0, 400.0)
    var keys = plain_layout_keys("abc", style, 1.0, Optional(Float32(20.0)), 0x1234)
    print("keys", keys[0], keys[1], keys[2])
