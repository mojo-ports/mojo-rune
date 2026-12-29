// Golden driver for crates/rune-text/src/engine/unicode.rs: prints one line per scalar
// (0..=0x1FFFF and 0xE0000..=0xE01EF, surrogates skipped), 256 Whitespace::from_bits rows,
// and presentation styles for short emoji sequences. Mojo driver prints the same text.
use rune_text::engine::unicode::{
    EmojiDFA, Whitespace, UnicodeData, contributes_to_shaping, is_cjk_script,
    is_neutral_script, is_zero_width_format_control, script_to_iso15924, script_to_opentype,
    should_force_normalize,
};
use rune_text::fonts::script_fonts::is_cjk_common_char;

fn main() {
    let ud = UnicodeData::new();
    let mut out = String::new();
    let ranges: [(u32, u32); 2] = [(0, 0x1FFFF), (0xE0000, 0xE01EF)];
    for (lo, hi) in ranges {
        for cp in lo..=hi {
            let Some(ch) = char::from_u32(cp) else { continue };
            let script = ud.script(ch);
            let iso = script_to_iso15924(script);
            let ot = script_to_opentype(iso).0;
            let gc = ud.general_category(ch);
            let gcb = ud.grapheme_cluster_break(ch);
            let vs = ud.is_variation_selector(ch);
            let br = ud.bracket(ch);
            let ws = Whitespace::from_char(ch);
            let mg: i64 = br.mirroring_glyph.map(|c| c as i64).unwrap_or(-1);
            out += &format!(
                "{} {} {:08x} {} {} {} {} {} {} {} {} {} {} {} {} {} {} {} {} {} {} {} {} {} {} {}
",
                cp,
                String::from_utf8_lossy(&iso.to_bytes()),
                u32::from_be_bytes(ot),
                is_neutral_script(script) as u8,
                is_cjk_script(script) as u8,
                is_cjk_common_char(ch, script) as u8,
                gc as u8,
                ud.bidi_class(ch) as u8,
                gcb as u8,
                ud.is_emoji(ch) as u8,
                ud.is_emoji_presentation(ch) as u8,
                ud.is_emoji_modifier(ch) as u8,
                ud.is_emoji_modifier_base(ch) as u8,
                ud.is_emoji_or_pictograph(ch) as u8,
                vs as u8,
                ud.is_region_indicator(ch) as u8,
                ud.emoji_category(ch) as u8,
                contributes_to_shaping(gc, script, gcb) as u8,
                should_force_normalize(ch, gcb, vs) as u8,
                is_zero_width_format_control(ch) as u8,
                mg,
                br.mirrored as u8,
                br.paired_bracket_type as u8,
                ws as u8,
                ws.is_space_or_nbsp() as u8,
                ws.is_whitespace() as u8,
            );
        }
    }
    for b in 0u8..=255 {
        let w = Whitespace::from_bits(b);
        out += &format!(
            "WSBITS {} {} {} {}\n",
            b,
            w as u8,
            w.is_space_or_nbsp() as u8,
            w.is_whitespace() as u8
        );
    }
    let reps: [u32; 20] = [
        0x30, 0x23, 0x20E3, 0x200D, 0xFE0E, 0xFE0F, 0x1F3F4, 0xE0030, 0xE0061, 0xE007F,
        0x1F1E6, 0x1F1FA, 0x1F44D, 0x1F3FB, 0x2764, 0x41, 0x1F600, 0x1F468, 0x2640, 0x1F3C3,
    ];
    let mut seqs: Vec<Vec<u32>> = Vec::new();
    for &a in &reps {
        seqs.push(vec![a]);
        for &b in &reps {
            seqs.push(vec![a, b]);
            for &c in &reps {
                seqs.push(vec![a, b, c]);
            }
        }
    }
    for seq in seqs {
        let mut d = EmojiDFA::new();
        for &c in &seq {
            d.step(ud.emoji_category(char::from_u32(c).unwrap()));
        }
        let hex: Vec<String> = seq.iter().map(|c| format!("{:X}", c)).collect();
        out += &format!(
            "SEQ {} {} {}\n",
            hex.join("_"),
            d.presentation_style(false) as u8,
            d.presentation_style(true) as u8
        );
    }
    print!("{out}");
}
