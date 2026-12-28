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
        "\x1b", "ש", "ก้", "1️⃣", "", "文", "\0X", "\r", "\r\n", "\u{2028}", "\u{2029}",
    ];
    let mut state = 12345u64;
    for scenario in 0..50 {
        let mut edit = TextEdit::new("");
        edit.set_return_inserts_newline(scenario % 2 == 1);
        edit.set_line_home_end(true);
        for event in 0..100 {
            state = (state.wrapping_mul(1664525).wrapping_add(1013904223)) & 0xffff_ffff;
            let op = ((state >> 16) % 22) as usize;
            let shift = (state >> 31) != 0;
            let sample = ((state >> 20) as usize) % samples.len();
            let mut outcome = EditOutcome::default();
            let mut simple_mods = Mods { shift, ..Mods::default() };
            match op {
                0 => {
                    let limit = edit.text.len() + 5;
                    edit.set_selection((state as usize & 255) % limit, ((state >> 8) as usize & 255) % limit);
                }
                1 => outcome = edit.paste(samples[sample]),
                2 | 3 => {
                    outcome = edit.key(
                        &KeyEvent { key: Key::Text(samples[sample].into()), mods: simple_mods },
                        None,
                    );
                }
                4 => edit.insert(samples[sample]),
                5 => outcome = edit.key(&KeyEvent { key: Key::Left, mods: simple_mods }, None),
                6 => outcome = edit.key(&KeyEvent { key: Key::Right, mods: simple_mods }, None),
                7 => outcome = edit.key(&KeyEvent { key: Key::Home, mods: simple_mods }, None),
                8 => outcome = edit.key(&KeyEvent { key: Key::End, mods: simple_mods }, None),
                9 => outcome = edit.key(&KeyEvent { key: Key::Backspace, mods: simple_mods }, None),
                10 => outcome = edit.key(&KeyEvent { key: Key::Delete, mods: simple_mods }, None),
                11 => outcome = edit.key(&KeyEvent { key: Key::Enter, mods: simple_mods }, None),
                12 => outcome = edit.key(&KeyEvent { key: Key::Escape, mods: simple_mods }, None),
                13 => outcome = edit.key(&KeyEvent { key: Key::Tab, mods: simple_mods }, None),
                14 => outcome = edit.key(&KeyEvent { key: Key::Up, mods: simple_mods }, None),
                15 => outcome = edit.key(&KeyEvent { key: Key::Down, mods: simple_mods }, None),
                16 | 19 => {
                    simple_mods.alt = true;
                    if op == 19 { simple_mods.cmd = true; }
                    outcome = edit.key(&KeyEvent { key: Key::Enter, mods: simple_mods }, None);
                }
                17 | 18 => {
                    simple_mods.cmd = true;
                    outcome = edit.key(&KeyEvent { key: Key::Enter, mods: simple_mods }, None);
                }
                20 => edit.undo(),
                _ => edit.redo(),
            }
            emit(scenario, event, &edit, outcome);
        }
    }
}
