from rune_font.arabic_context import apply_arabic_masks_with_context


def _test(
    chars: Span[UInt32, _], pre: Span[UInt32, _], post: Span[UInt32, _],
    syriac: Bool, count: Int,
):
    var masks = List[UInt32](capacity=count)
    for index in range(count):
        masks.append(UInt32(0x800010A5) | (UInt32(index % 8) << 16))
    apply_arabic_masks_with_context(chars, pre, post, syriac, Span(masks))
    var line = String()
    for mask in masks:
        line += String(mask) + " "
    print(line + ".")


def main():
    var reps: List[UInt32] = [0x61, 0xA872, 0x0627, 0x0628, 0x0710, 0x0715, 0x064E, 0x200D, 0x200C, 0xE0100]
    for mode in range(2):
        var syriac = mode == 1
        for a in reps:
            for b in reps:
                for c in reps:
                    for d in reps:
                        var chars = [b, c]
                        var pre = [a]
                        var post = [d]
                        _test(Span(chars), Span(pre), Span(post), syriac, 2)
                        var chars_two = [a, d]
                        var pre_two = [c, a]
                        var post_two = [d, b]
                        _test(Span(chars_two), Span(pre_two), Span(post_two), syriac, 2)

        var empty = List[UInt32]()
        var pre_short: List[UInt32] = [0x628]
        var post_short: List[UInt32] = [0x627]
        _test(Span(empty), Span(pre_short), Span(post_short), syriac, 0)
        var fewer: List[UInt32] = [0x628, 0x627]
        _test(Span(fewer), Span(pre_short), Span(post_short), syriac, 1)
        var more: List[UInt32] = [0x200D, 0x64E]
        _test(Span(more), Span(pre_short), Span(post_short), syriac, 4)
        var long_pre = List[UInt32](length=320, fill=0x64E)
        long_pre[0] = 0x628
        var long_post = List[UInt32](length=320, fill=0xE0100)
        long_post[319] = 0x627
        var long_chars: List[UInt32] = [0x710, 0xE0100, 0x715]
        _test(Span(long_chars), Span(long_pre), Span(long_post), syriac, 3)
