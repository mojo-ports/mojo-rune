fn is_keyboard_symbol(ch: char) -> bool {
    matches!(ch,
        '⌘' | '⇧' | '⌥' | '⌃' | '⏎' | '↩' | '↵' | '⌫' | '⌦' | '⎋'
        | '⇥' | '⇤' | '⇪' | '⇞' | '⇟' | '⌤' | '⌧' | '⏏'
    )
}

fn main() {
    for cp in 0..=0x10FFFF {
        if let Some(ch) = char::from_u32(cp) {
            if is_keyboard_symbol(ch) { println!("{cp}"); }
        }
    }
}
