#[derive(Clone, Copy, Default)]
pub struct GoldenUseSlot {
    pub cp: u32,
    pub gid: u16,
    pub cluster: u32,
    pub mask: u32,
    pub allow_rtlm: bool,
    pub feat_mask: u64,
    pub category: u8,
}

pub fn golden_use_preprocess(
    script: Tag,
    cmap: &Cmap<'_>,
    pre: &[u32],
    post: &[u32],
    glyphs: &mut alloc::vec::Vec<GoldenUseSlot>,
    scratch: &mut alloc::vec::Vec<GoldenUseSlot>,
    max_len: usize,
) -> bool {
    fn into_internal(g: GoldenUseSlot) -> ot::layout::GlyphInfo {
        ot::layout::GlyphInfo {
            codepoint: char::from_u32(g.cp).unwrap(),
            gid: GlyphId(g.gid),
            cluster: g.cluster,
            mask: g.mask,
            allow_rtlm: g.allow_rtlm,
            feat_mask: g.feat_mask,
            indic_cat: g.category,
            ..Default::default()
        }
    }
    fn into_external(g: ot::layout::GlyphInfo) -> GoldenUseSlot {
        GoldenUseSlot {
            cp: g.codepoint as u32,
            gid: g.gid.0,
            cluster: g.cluster,
            mask: g.mask,
            allow_rtlm: g.allow_rtlm,
            feat_mask: g.feat_mask,
            category: g.indic_cat,
        }
    }
    let pre_rev = pre.iter().rev().copied().collect::<alloc::vec::Vec<_>>();
    let ctx = ot::buffer::LazyContext::new(&pre_rev, post, cmap, false);
    let outer = ot::context::OuterContext::new(&ctx);
    let mut internal = glyphs.iter().copied().map(into_internal).collect();
    let mut internal_scratch = scratch.iter().copied().map(into_internal).collect();
    let ok = ot::complex::use_shaper::preprocess(
        script,
        cmap,
        outer,
        &mut internal,
        &mut internal_scratch,
        max_len,
    )
    .is_ok();
    *glyphs = internal.into_iter().map(into_external).collect();
    *scratch = internal_scratch.into_iter().map(into_external).collect();
    ok
}
