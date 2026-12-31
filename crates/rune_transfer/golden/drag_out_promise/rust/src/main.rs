use std::fs;
use std::io;
use std::path::Path;
use std::sync::Arc;
use std::sync::atomic::{AtomicUsize, Ordering};

use rune_transfer::drag_out::promise::{
    PromisedFile, stage_for_uri_list, stage_promises_in, unique_promise_names,
};

const ROOT: &str = "/tmp/rune-promise-golden";

fn write_hello(dest: &Path) -> io::Result<()> {
    fs::write(dest, b"hello")
}

fn write_folder(dest: &Path) -> io::Result<()> {
    fs::create_dir_all(dest.join("nested"))?;
    fs::write(dest.join("root.txt"), b"top")?;
    fs::write(dest.join("nested/leaf.txt"), b"deep")
}

fn main() {
    let _ = fs::remove_dir_all(ROOT);
    fs::create_dir_all(ROOT).unwrap();

    let calls = Arc::new(AtomicUsize::new(0));
    let calls_writer = Arc::clone(&calls);
    let promised = PromisedFile::new("../../report.pdf", move |dest| {
        calls_writer.fetch_add(1, Ordering::SeqCst);
        write_hello(dest)
    })
    .mime("application/pdf")
    .size_hint(5);
    println!("name={}", promised.name());
    println!("mime={}", promised.mime_type().unwrap_or("NONE"));
    println!("size={}", promised.size().unwrap_or(0));
    let first = promised
        .fulfill_to(Path::new(ROOT).join("first.pdf").as_path())
        .is_ok();
    let clone = promised.clone();
    let second = clone
        .fulfill_to(Path::new(ROOT).join("second.pdf").as_path())
        .is_ok();
    let contents = fs::read(Path::new(ROOT).join("second.pdf")).unwrap();
    println!(
        "fulfilled={first},{second},{},{}",
        calls.load(Ordering::SeqCst),
        String::from_utf8(contents).unwrap()
    );

    let errors = Arc::new(AtomicUsize::new(0));
    let errors_cb = Arc::clone(&errors);
    let failed =
        PromisedFile::new("failed.bin", |_| Err(io::Error::other("boom"))).on_error(move |_| {
            errors_cb.fetch_add(1, Ordering::SeqCst);
        });
    let e1 = failed.fulfill_to(Path::new(ROOT).join("failed.bin").as_path());
    let e2 = failed.fulfill_to(Path::new(ROOT).join("failed.bin").as_path());
    println!(
        "failure={},{},{},{}",
        e1.is_err(),
        e2.is_err(),
        errors.load(Ordering::SeqCst),
        e1.unwrap_err()
    );

    let duplicates = [
        PromisedFile::new("report.pdf", |_| Ok(())),
        PromisedFile::new("report.pdf", |_| Ok(())),
    ];
    println!("unique={}", unique_promise_names(&duplicates).join(","));

    let folder = PromisedFile::new("photos", write_folder).mime(PromisedFile::FOLDER_MIME);
    let folder_first = folder
        .fulfill_to(Path::new(ROOT).join("photos").as_path())
        .is_ok();
    let folder_second = folder
        .fulfill_to(Path::new(ROOT).join("photos-copy").as_path())
        .is_ok();
    let deep = fs::read(Path::new(ROOT).join("photos-copy/nested/leaf.txt")).unwrap();
    println!(
        "folder={},{},{},{}",
        folder.mime_type().unwrap_or("NONE"),
        folder_first,
        folder_second,
        String::from_utf8(deep).unwrap()
    );

    let stage_dir = Path::new(ROOT).join("stage");
    fs::create_dir_all(&stage_dir).unwrap();
    let staged_promise = [PromisedFile::new("staged.txt", write_hello)];
    let staged = stage_promises_in(&stage_dir, &staged_promise);
    println!("staging={},{}", staged.len(), fs::read(&staged[0]).is_ok());

    let uri_promises = [PromisedFile::new("uri.txt", write_hello)];
    let uri = stage_for_uri_list(
        &[Path::new("/tmp/rune-promise-existing").to_path_buf()],
        &uri_promises,
    )
    .unwrap();
    let uri_text = String::from_utf8_lossy(&uri);
    println!(
        "uri={},{}",
        uri_text.contains("file:///tmp/rune-promise-existing"),
        uri_text.contains("rune-drag-promises")
    );

    let _ = fs::remove_dir_all(ROOT);
}
