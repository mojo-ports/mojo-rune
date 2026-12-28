use rune_edit::TextEdit;

const SAMPLES: [&str; 6] = ["", "a", "h\u{e9}llo", "\u{1f469}\u{200d}\u{1f52c}x", "a\nb", "\u{5e9}"];

fn emit(scenario: usize, step: usize, op: usize, e: &TextEdit) {
    print!(
        "{scenario} {step} {op} {} {} {} {} {}",
        usize::from(e.is_rich()),
        usize::from(e.is_pristine()),
        e.anchor,
        e.focus,
        e.text.len(),
    );
    for byte in e.text.as_bytes() {
        print!(" {}", byte);
    }
    println!();
}

fn main() {
    let mut state = 12345u64;
    for scenario in 0..300 {
        state = (state.wrapping_mul(1664525).wrapping_add(1013904223)) & 0xffff_ffff;
        let mut e = TextEdit::new(SAMPLES[((state >> 20) % 6) as usize]);
        emit(scenario, 0, 9, &e);
        for step in 1..=40 {
            state = (state.wrapping_mul(1664525).wrapping_add(1013904223)) & 0xffff_ffff;
            let op = ((state >> 16) % 8) as usize;
            let sample = ((state >> 20) % 6) as usize;
            let on = ((state >> 31) & 1) == 1;
            match op {
                0 => e = e.rich(),
                1 => e = e.allow_color(on),
                2 => e.replace_text(SAMPLES[sample]),
                3 => e.clear(),
                4 => e.mark_edited(),
                5 => {}
                6 => {}
                _ => e = TextEdit::new(SAMPLES[sample]),
            }
            emit(scenario, step, op, &e);
        }
    }
}
