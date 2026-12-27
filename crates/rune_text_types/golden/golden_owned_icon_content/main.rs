fn canonical_view_bits(view: f32) -> u32 {
    if view == 0.0 { 0.0f32.to_bits() }
    else if view.is_nan() { f32::NAN.to_bits() }
    else { view.to_bits() }
}

struct OwnedIconContent { name: String, view: f32, body: String }
impl OwnedIconContent {
    fn same_content(&self, other: &Self) -> bool {
        canonical_view_bits(self.view) == canonical_view_bits(other.view)
            && self.name == other.name
            && self.body == other.body
    }
}

fn main() {
    let views = [24.0, 25.0, 0.0, -0.0, f32::from_bits(0x7FC00001), f32::from_bits(0xFFC00002)];
    let base = OwnedIconContent { name: "star".into(), view: views[0], body: "<path/>".into() };
    for (i, view) in views.into_iter().enumerate() {
        let same = OwnedIconContent { name: "star".into(), view, body: "<path/>".into() };
        println!("view {i} {}", base.same_content(&same) as u8);
    }
    println!("name {}", base.same_content(&OwnedIconContent { name: "other".into(), view: 24.0, body: "<path/>".into() }) as u8);
    println!("body {}", base.same_content(&OwnedIconContent { name: "star".into(), view: 24.0, body: "<circle/>".into() }) as u8);
}
