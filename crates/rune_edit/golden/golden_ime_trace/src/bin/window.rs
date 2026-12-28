use rune_edit::{ImeText, TextEdit};

fn emit(case_id: usize, query: usize, window: Option<ImeText>) {
    match window {
        Some(w) => {
            print!("{case_id} {query} {} {} {}", w.start, w.selection.start, w.selection.end);
            for byte in w.text.as_bytes() {
                print!(" {}", byte);
            }
            println!();
        }
        None => println!("{case_id} {query} none"),
    }
}

fn main() {
    let docs = [
        "line123456\n".repeat(1200),
        "😀aé日\r\n".repeat(6000),
        "x".repeat(9000),
        format!("head\n{}😀{}\r\n{}tail", "A".repeat(2400), "B".repeat(2600), "C".repeat(2500)),
    ];
    let positions = [0usize, 1, 2, 3, 7, 11, 23, 511, 1024, 2047, 4095, 4096, 5000, 8999, 11999, 71999];
    let budgets = [0usize, 1, 2, 3, 8, 64, 512, 4096];
    for (case_id, doc) in docs.iter().enumerate() {
        for (budget_id, max_bytes) in budgets.iter().copied().enumerate() {
            let mut edit = TextEdit::new(doc);
            let mut previous = None;
            for query in 0..positions.len() {
                let anchor = positions[(query + budget_id) % positions.len()].min(doc.len());
                let focus = anchor.saturating_add((query * 313) % 5000).min(doc.len());
                edit.set_selection(anchor, focus);
                let window = edit.ime_text_window(previous, max_bytes);
                if let Some(ref w) = window {
                    previous = Some(w.start);
                }
                emit(case_id, query, window);
            }
        }
    }
}
