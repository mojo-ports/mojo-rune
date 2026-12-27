pub fn golden_has_thai_ot(
    gsub: Option<&[u8]>,
    gpos: Option<&[u8]>,
    script: Tag,
    language: Option<Tag>,
    features: &[FeatureSetting],
    coords: &[F2Dot14],
) -> bool {
    let gsub = gsub.and_then(|table| ot::gsub::Gsub::parse(table).ok());
    let gpos = gpos.and_then(|table| ot::gpos::Gpos::parse(table).ok());
    ot::complex::thai_lao::has_ot_shaping(
        gsub.as_ref(),
        gpos.as_ref(),
        script,
        language,
        features,
        coords,
    )
}
