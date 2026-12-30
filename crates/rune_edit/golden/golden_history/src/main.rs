use rune_edit::{Key, KeyEvent, Mods, TextEdit};

fn emit(label: &str, edit: &TextEdit) {
    let bytes = edit.text.as_bytes().iter().map(|b| format!("{b:02x}")).collect::<String>();
    let (undo, redo) = edit.history_len();
    println!("{label} {bytes} {} {} {undo} {redo}", edit.anchor, edit.focus);
}

fn emit_len(label: &str, edit: &TextEdit) {
    let (undo, redo) = edit.history_len();
    println!("{label} {} {undo} {redo}", edit.text.len());
}

fn main() {
    let mut edit = TextEdit::new("ab");
    edit.set_caret(1);
    edit.paste("X");
    emit("edit", &edit);
    edit.undo();
    emit("undo", &edit);
    edit.redo();
    emit("redo", &edit);
    edit.undo();
    edit.insert("y");
    emit("branch", &edit);
    edit.redo();
    emit("redo-empty", &edit);
    edit.clear_history();
    edit.undo();
    emit("clear", &edit);

    let mut capped = TextEdit::new("");
    for _ in 0..130 {
        capped.insert("x");
    }
    emit("capacity", &capped);
    for _ in 0..128 {
        capped.undo();
    }
    emit("capacity-undo", &capped);

    let mut typed = TextEdit::new("ab");
    typed.set_caret(1);
    for text in ["x", "y"] {
        typed.key(&KeyEvent { key: Key::Text(text.into()), mods: Mods::default() }, None);
    }
    emit("typed", &typed);
    typed.undo();
    emit("typed-undo", &typed);

    let mut deleted = TextEdit::new("abcd");
    deleted.set_caret(4);
    for _ in 0..2 {
        deleted.key(&KeyEvent { key: Key::Backspace, mods: Mods::default() }, None);
    }
    emit("deleted", &deleted);
    deleted.undo();
    emit("deleted-undo", &deleted);
    deleted.set_caret(4);
    deleted.key(&KeyEvent { key: Key::Backspace, mods: Mods::default() }, None);
    deleted.key(&KeyEvent { key: Key::Text("x".into()), mods: Mods::default() }, None);
    emit("delete-type", &deleted);
    deleted.undo();
    emit("delete-type-undo", &deleted);

    let large_text = "x".repeat(600_000);
    let other_text = "y".repeat(600_000);
    let mut large = TextEdit::new("");
    large.insert(&large_text);
    large.set_selection(0, 600_000);
    large.insert(&other_text);
    emit_len("large", &large);
    large.undo();
    emit_len("large-undo", &large);

    let mut replaced = TextEdit::new("old");
    replaced.insert("!");
    replaced.replace_text("new");
    emit("replace-text", &replaced);
    replaced.undo();
    emit("replace-text-undo", &replaced);

    let mut joined = TextEdit::new("abcdefghij");
    joined.set_caret(1);
    joined.key(
        &KeyEvent { key: Key::Text("X".into()), mods: Mods::default() },
        None,
    );
    joined.amend_text("aXbcdefgYhij");
    let joined_history = joined.history_json(8, 1 << 20).expect("joined history");
    println!("joined-history {joined_history}");
}
