use rune_edit::{EditOutcome, Key, KeyEvent, Mods, TextEdit};

fn emit(scenario: usize, event: usize, edit: &TextEdit, outcome: EditOutcome) {
    print!(
        "{scenario} {event} {} {} {} {} {} {}",
        edit.anchor as usize,
        edit.focus as usize,
        usize::from(outcome.submit),
        usize::from(outcome.blur),
        edit.history_len().0,
        edit.history_len().1,
    );
    for byte in edit.text.as_bytes() {
        print!(" {}", byte);
    }
    println!();
}

fn main() {
    let samples = [
        "a", "é", "é", "👩‍🔬", "🇨🇭", "a\r\nb\u{2028}c\u{2029}", "\n", "\t",
        "\x1b", "ש", "ก้", "1️⃣", "", "文", "\0X",
    ];
    let mut state = 12345u64;
    for scenario in 0..50 {
        let mut edit = TextEdit::new("");
        edit.set_single_line(true);
        for event in 0..100 {
            state = (state.wrapping_mul(1664525).wrapping_add(1013904223)) & 0xffff_ffff;
            let op = ((state >> 16) % 16) as usize;
            let shift = (state >> 31) != 0;
            let sample = ((state >> 20) as usize) % samples.len();
            let mut outcome = EditOutcome::default();
            match op {
                0 => {
                    let limit = edit.text.len() + 5;
                    edit.set_selection((state as usize & 255) % limit, ((state >> 8) as usize & 255) % limit);
                }
                1 => outcome = edit.paste(samples[sample]),
                2 | 3 => {
                    outcome = edit.key(
                        &KeyEvent { key: Key::Text(samples[sample].into()), mods: Mods { shift, ..Mods::default() } },
                        None,
                    );
                }
                4 => edit.insert(samples[sample]),
                5 => outcome = edit.key(&KeyEvent { key: Key::Left, mods: Mods { shift, ..Mods::default() } }, None),
                6 => outcome = edit.key(&KeyEvent { key: Key::Right, mods: Mods { shift, ..Mods::default() } }, None),
                7 => outcome = edit.key(&KeyEvent { key: Key::Home, mods: Mods { shift, ..Mods::default() } }, None),
                8 => outcome = edit.key(&KeyEvent { key: Key::End, mods: Mods { shift, ..Mods::default() } }, None),
                9 => outcome = edit.key(&KeyEvent { key: Key::Backspace, mods: Mods { shift, ..Mods::default() } }, None),
                10 => outcome = edit.key(&KeyEvent { key: Key::Delete, mods: Mods { shift, ..Mods::default() } }, None),
                11 => outcome = edit.key(&KeyEvent { key: Key::Enter, mods: Mods { shift, ..Mods::default() } }, None),
                12 => outcome = edit.key(&KeyEvent { key: Key::Escape, mods: Mods { shift, ..Mods::default() } }, None),
                13 => outcome = edit.key(&KeyEvent { key: Key::Tab, mods: Mods { shift, ..Mods::default() } }, None),
                14 => edit.undo(),
                _ => edit.redo(),
            }
            emit(scenario, event, &edit, outcome);
        }
    }
}
