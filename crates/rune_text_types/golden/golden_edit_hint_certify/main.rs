#[derive(Clone, Copy)]
struct DisplaySplice { display_hash: u64, at: u32, removed: u32, inserted: u32 }
#[derive(Clone, Copy)]
struct EditHintRecord {
    ptr: usize, len: usize, model_id: u64, rev: u64, text_hash: u64,
    preedit: Option<DisplaySplice>, certified_shape_key: Option<u64>,
}
impl EditHintRecord {
    fn content_hash(self) -> u64 { self.preedit.map_or(self.text_hash, |p| p.display_hash) }
    fn certify(self, ptr: usize, len: usize, content_hash: u64, key: u64) -> Self {
        if self.ptr == ptr && self.len == len && self.content_hash() == content_hash {
            Self { certified_shape_key: Some(key), ..self }
        } else { self }
    }
}
fn emit(hint: EditHintRecord, ptr: usize, len: usize, hash: u64, key: u64) {
    let result = hint.certify(ptr, len, hash, key);
    println!("{} {}", result.certified_shape_key.is_some() as u8, result.certified_shape_key.unwrap_or(0));
}
fn main() {
    let base = EditHintRecord { ptr: 10, len: 20, model_id: 3, rev: 4, text_hash: 111, preedit: None, certified_shape_key: None };
    emit(base, 10, 20, 111, 999);
    emit(base, 11, 20, 111, 9);
    emit(base, 10, 21, 111, 9);
    emit(base, 10, 20, 112, 9);
    let preedit = EditHintRecord { ptr: 5, len: 9, model_id: 3, rev: 4, text_hash: 111, preedit: Some(DisplaySplice { display_hash: 222, at: 2, removed: 1, inserted: 3 }), certified_shape_key: None };
    let display = preedit.preedit.unwrap();
    println!("snapshot {} {} {} {} {}", preedit.model_id, preedit.rev, display.at, display.removed, display.inserted);
    emit(preedit, 5, 9, 222, 77);
    emit(preedit, 5, 9, 111, 77);
}
