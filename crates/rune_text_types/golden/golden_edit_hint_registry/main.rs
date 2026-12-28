#[derive(Clone, Copy)]
struct Hint { ptr: u64, len: u64, model: u64, rev: u64, text_hash: u64, display_hash: Option<u64>, certified: Option<u64> }
impl Hint { fn content_hash(self) -> u64 { self.display_hash.unwrap_or(self.text_hash) } }
struct Registry { slots: [Option<Hint>; 8], next: usize }
impl Registry {
    fn new() -> Self { Self { slots: [None; 8], next: 0 } }
    fn insert(&mut self, hint: Hint) {
        if let Some(i)=self.slots.iter().position(|s| s.is_some_and(|h| h.ptr==hint.ptr)) { self.slots[i]=Some(hint); return; }
        if let Some(i)=self.slots.iter().position(Option::is_none) { self.slots[i]=Some(hint); return; }
        self.slots[self.next]=Some(hint); self.next=(self.next+1)%8;
    }
    fn lookup(&self, ptr:u64,len:u64)->Option<Hint> { self.slots.iter().flatten().copied().find(|h| h.ptr==ptr && h.len==len) }
    fn evict(&mut self, model:u64) { for s in &mut self.slots { if s.is_some_and(|h|h.model==model) { *s=None; } } }
}
fn main() {
    let mut r=Registry::new();
    r.insert(Hint { ptr:100,len:5,model:7,rev:11,text_hash:0xaa,display_hash:Some(0xbb),certified:None });
    if let Some(mut h)=r.lookup(100,5) { if h.content_hash()==0xbb { h.certified=Some(0xcc); r.insert(h); } }
    let h=r.lookup(100,5).unwrap(); println!("pre {} {}",h.content_hash(),h.certified.unwrap());
    if let Some(mut h)=r.lookup(100,5) { if h.model==7 && h.rev==11 { h.certified=None; r.insert(h); } }
    println!("invalidated {}",r.lookup(100,5).unwrap().certified.is_some() as u8);
    r.insert(Hint { ptr:100,len:7,model:2,rev:2,text_hash:0xb0,display_hash:None,certified:None });
    r.insert(Hint { ptr:200,len:1,model:2,rev:3,text_hash:0xc0,display_hash:None,certified:None });
    r.evict(2); println!("evicted {} {}",r.lookup(100,7).is_some() as u8,r.lookup(200,1).is_some() as u8);
    for i in 0..8 { r.insert(Hint {ptr:i+1,len:1,model:i,rev:i,text_hash:i,display_hash:None,certified:None}); }
    r.insert(Hint {ptr:99,len:1,model:99,rev:99,text_hash:99,display_hash:None,certified:None});
    println!("ring {} {} {}",r.lookup(1,1).is_some() as u8,r.lookup(2,1).is_some() as u8,r.lookup(99,1).is_some() as u8);
}
