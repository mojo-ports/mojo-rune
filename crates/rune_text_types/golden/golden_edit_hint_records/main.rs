#[derive(Clone, Copy, PartialEq, Eq)]
struct EditSplice {
    prev_rev: u64, new_rev: u64, prev_hash: u64, new_hash: u64,
    at: u32, removed: u32, inserted: u32,
}
#[derive(Clone, Copy, PartialEq, Eq)]
struct DisplaySplice { display_hash: u64, at: u32, removed: u32, inserted: u32 }
struct EditHintRecord {
    ptr: usize, len: usize, model_id: u64, rev: u64, text_hash: u64,
    preedit: Option<DisplaySplice>, certified_shape_key: Option<u64>,
    prev_edit: Option<EditSplice>, last_edit: Option<EditSplice>,
}
impl EditHintRecord {
    fn content_hash(&self) -> u64 { self.preedit.map_or(self.text_hash, |p| p.display_hash) }
}
fn main() {
    let edit = EditSplice { prev_rev: 10, new_rev: 11, prev_hash: 101, new_hash: 202, at: 3, removed: 2, inserted: 4 };
    println!("edit {} {} {} {} {} {} {}", edit.prev_rev, edit.new_rev, edit.prev_hash, edit.new_hash, edit.at, edit.removed, edit.inserted);
    let display = DisplaySplice { display_hash: 303, at: 1, removed: 0, inserted: 5 };
    println!("display {} {} {} {}", display.display_hash, display.at, display.removed, display.inserted);
    let committed = EditHintRecord { ptr: 7, len: 20, model_id: 3, rev: 4, text_hash: 111, preedit: None, certified_shape_key: None, prev_edit: None, last_edit: None };
    let preedit = EditHintRecord { ptr: 7, len: 20, model_id: 3, rev: 4, text_hash: 111, preedit: Some(display), certified_shape_key: None, prev_edit: None, last_edit: None };
    println!("record {} {} {} {} {} {} {} {}", committed.ptr, committed.len, committed.model_id, committed.rev, committed.text_hash, committed.certified_shape_key.is_some() as u8, committed.prev_edit.is_some() as u8, committed.last_edit.is_some() as u8);
    println!("committed {}", committed.content_hash());
    println!("record {} {} {} {} {} {} {} {}", preedit.ptr, preedit.len, preedit.model_id, preedit.rev, preedit.text_hash, preedit.certified_shape_key.is_some() as u8, preedit.prev_edit.is_some() as u8, preedit.last_edit.is_some() as u8);
    println!("preedit {}", preedit.content_hash());
}
