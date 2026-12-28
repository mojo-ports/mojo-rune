// Golden oracle for the TrueType hinting port (crates/rune_font/hint/).
// Prints hinted outlines for two bundled fonts, sizes 9..=48 px, four hint modes, and the
// Latin code points below. Floats are printed as IEEE-754 bit patterns so the diff is exact.
use rune_font::{FontRef, GlyphScratch, HintInstance, HintMode, OutlineSink, outline_glyph_hinted};
use std::io::{self, BufWriter, Write};

const FONTS: [(&str, &str); 2] = [
    ("Inter-Regular", "upstream/src/crates/rune-text-fonts/assets/Inter-Regular.ttf"),
    (
        "IBMPlexMono-Regular",
        "upstream/src/crates/rune-text-fonts/assets/IBMPlexMono-Regular.ttf",
    ),
];

const MODES: [(&str, HintMode); 4] = [
    ("V", HintMode::Vertical),
    ("M", HintMode::Mono),
    ("S", HintMode::SmoothLcd),
    ("A", HintMode::AutoLight),
];

#[derive(Default)]
struct TextSink {
    out: String,
}

impl OutlineSink for TextSink {
    fn move_to(&mut self, x: f32, y: f32) {
        self.out.push_str(&format!(" M {:08x} {:08x}", x.to_bits(), y.to_bits()));
    }
    fn line_to(&mut self, x: f32, y: f32) {
        self.out.push_str(&format!(" L {:08x} {:08x}", x.to_bits(), y.to_bits()));
    }
    fn quad_to(&mut self, cx: f32, cy: f32, x: f32, y: f32) {
        self.out.push_str(&format!(
            " Q {:08x} {:08x} {:08x} {:08x}",
            cx.to_bits(),
            cy.to_bits(),
            x.to_bits(),
            y.to_bits()
        ));
    }
    fn curve_to(&mut self, a: f32, b: f32, c: f32, d: f32, x: f32, y: f32) {
        self.out.push_str(&format!(
            " C {:08x} {:08x} {:08x} {:08x} {:08x} {:08x}",
            a.to_bits(),
            b.to_bits(),
            c.to_bits(),
            d.to_bits(),
            x.to_bits(),
            y.to_bits()
        ));
    }
    fn close(&mut self) {
        self.out.push_str(" Z");
    }
}

fn codepoints() -> Vec<char> {
    (0x20u32..=0x7E).chain(0xA0..=0xFF).filter_map(char::from_u32).collect()
}

fn main() -> io::Result<()> {
    let mut stdout = BufWriter::new(io::stdout().lock());
    let cps = codepoints();
    for (name, path) in FONTS {
        let data = std::fs::read(path)?;
        let font = FontRef::from_data(&data).expect("font");
        let cmap = font.cmap().expect("cmap");
        for (mode_name, mode) in MODES {
            for ppem in 9..=48 {
                let ppem_f = ppem as f32;
                let inst = match HintInstance::new(&font, ppem_f, &[], mode) {
                    Ok(inst) => inst,
                    Err(e) => {
                        writeln!(stdout, "I {name} {mode_name} {ppem} err {e}")?;
                        continue;
                    }
                };
                let mut scratch = GlyphScratch::new();
                for &ch in &cps {
                    let Some(gid) = cmap.map(ch) else { continue };
                    let mut sink = TextSink::default();
                    match outline_glyph_hinted(&font, &inst, gid, &mut scratch, &mut sink) {
                        Ok(gm) => {
                            let bbox = match gm.bbox {
                                Some(r) => format!(
                                    "{:08x} {:08x} {:08x} {:08x}",
                                    r.x_min.to_bits(),
                                    r.y_min.to_bits(),
                                    r.x_max.to_bits(),
                                    r.y_max.to_bits()
                                ),
                                None => "-".to_string(),
                            };
                            writeln!(
                                stdout,
                                "G {name} {mode_name} {ppem} {:04x} {} ok adv {:08x} lsb {:08x} bbox {bbox}{}",
                                ch as u32,
                                gid.0,
                                gm.advance_width.to_bits(),
                                gm.lsb.to_bits(),
                                sink.out
                            )?;
                        }
                        Err(e) => {
                            writeln!(stdout, "G {name} {mode_name} {ppem} {:04x} {} err {e}", ch as u32, gid.0)?;
                        }
                    }
                }
            }
        }
    }
    Ok(())
}
