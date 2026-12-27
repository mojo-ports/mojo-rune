pub fn golden_arabic_context(
    chars: &[char],
    pre: &[char],
    post: &[char],
    syriac: bool,
    masks: &mut [u32],
) {
    let mut glyphs: alloc::vec::Vec<_> = chars
        .iter()
        .zip(masks.iter())
        .map(|(&codepoint, &mask)| ot::layout::GlyphInfo {
            codepoint,
            mask,
            ..Default::default()
        })
        .collect();
    ot::complex::arabic::apply_masks_with_context(&mut glyphs, pre, post, syriac);
    for (target, glyph) in masks.iter_mut().zip(glyphs) {
        *target = glyph.mask;
    }
}
