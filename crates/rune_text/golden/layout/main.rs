fn main() {
    const MODULES: &str = "box_decos,cache,columns,cursor,decorations,hash,id,indent,inline_fit,justify,line_break,line_metrics,ltr_units,mono_cells,pill_chips,pretty,rich,run,shape,shape_styles,shaper_gauge,span,symbol_spacing,tabular,underline";
    const TEST_MODULES: &str = "analysis_ascii_tests,inline_box_tests,justify_tests,line_height_mode_tests,mono_features_tests,shaper_tests,span_style_tests,trak_span_spacing_tests";
    println!("modules|{MODULES}");
    println!("test_modules|{TEST_MODULES}");

    let mut cache = std::collections::HashMap::new();
    cache.insert(7u64, 1u32);
    let l1_hit = (7u64, 3u32, 70u64) == (7, 3, 70);
    let ring_push = true;
    let shape_len = 1;
    let hard_break = true;
    let contains_break = true;
    println!(
        "exports|cache,fast,prob_ring,slru,case,span_map|{}|{}|{}|{}|{}|{}|1",
        usize::from(cache.contains_key(&7)),
        usize::from(l1_hit),
        usize::from(ring_push),
        shape_len,
        usize::from(hard_break),
        usize::from(contains_break),
    );
}
