use rune_transfer::drag_out::{DragItem, PromisedFile};
use std::io;
use std::path::Path;

fn no_op(_: &Path) -> io::Result<()> {
    Ok(())
}

fn produce_bytes() -> io::Result<Vec<u8>> {
    Ok(b"bytes".to_vec())
}

fn main() {
    let item = DragItem::new()
        .promise("../../report.txt", no_op)
        .promise_bytes("../payload.bin", produce_bytes);
    let promises = item.promises();
    println!(
        "promises={}, {}, {}, {}",
        promises.len(),
        promises[0].name(),
        promises[1].name(),
        item.is_empty()
    );

    let configured = PromisedFile::new("report.pdf", no_op)
        .mime("application/pdf")
        .size_hint(8);
    let hinted = DragItem::new().promised_file(configured);
    let promises = hinted.promises();
    println!(
        "hints={}, {}, {}, {}",
        promises[0].name(),
        promises[0].mime_type().unwrap_or("NONE"),
        promises[0].size().unwrap_or(0),
        hinted.is_empty()
    );
    println!("empty={}", DragItem::new().is_empty());
}
