use rune_edit::{EditOutcome, Ime, Key, KeyEvent, Mods, TextEdit};

fn emit(scenario: usize, event: usize, edit: &TextEdit, outcome: EditOutcome) {
    print!(
        "{scenario} {event} {} {} {} {} {} {}",
        edit.anchor,
        edit.focus,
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

fn emit_history(scenario: usize, direction: &str, step: usize, edit: &TextEdit) {
    print!(
        "history {scenario} {direction} {step} {} {} {} {}",
        edit.anchor,
        edit.focus,
        edit.history_len().0,
        edit.history_len().1,
    );
    for byte in edit.text.as_bytes() {
        print!(" {byte}");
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
            let op = ((state >> 16) % 20) as usize;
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
                // Rune routes Return and Escape to the active input method while composing.
                11 if edit.preedit().is_some() => {}
                11 => outcome = edit.key(&KeyEvent { key: Key::Enter, mods: Mods { shift, ..Mods::default() } }, None),
                12 if edit.preedit().is_some() => {}
                12 => outcome = edit.key(&KeyEvent { key: Key::Escape, mods: Mods { shift, ..Mods::default() } }, None),
                13 => outcome = edit.key(&KeyEvent { key: Key::Tab, mods: Mods { shift, ..Mods::default() } }, None),
                14 => edit.undo(),
                15 => edit.redo(),
                16 => {
                    let n = samples[sample].len() + 4;
                    let a = (state as usize >> 3) % n;
                    let b = (state as usize >> 11) % n;
                    let _ = edit.ime(&Ime::Preedit(samples[sample].into(), Some((a, b)), Vec::new()));
                }
                17 => { let _ = edit.ime(&Ime::Commit(samples[sample].into())); }
                18 => { let _ = edit.ime(&Ime::Preedit(String::new(), None, Vec::new())); }
                _ => {
                    let limit = edit.text.len() + 5;
                    let a = (state as usize >> 3) % limit;
                    let b = (state as usize >> 11) % limit;
                    let _ = edit.ime(&Ime::Select(a..b));
                }
            }
            emit(scenario, event, &edit, outcome);
        }
        let undo_count = edit.history_len().0;
        for step in 0..undo_count {
            edit.undo();
            emit_history(scenario, "undo", step, &edit);
        }
        let redo_count = edit.history_len().1;
        for step in 0..redo_count {
            edit.redo();
            emit_history(scenario, "redo", step, &edit);
        }
    }
}
