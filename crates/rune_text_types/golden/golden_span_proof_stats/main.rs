#[derive(Clone, Copy)]
struct Stats { converted:u64, classified:u64, scanned:u64, allocated:u64 }
impl Stats {
    fn add(a:u64,b:u64)->u64 { a.saturating_add(b) }
    fn record_converted(&mut self,n:u64) { self.converted=Self::add(self.converted,n); }
    fn record_classified(&mut self,n:u64) { self.classified=Self::add(self.classified,n); }
    fn record_scanned(&mut self,n:u64) { self.scanned=Self::add(self.scanned,n); }
    fn record_allocated(&mut self,n:u64) { self.allocated=Self::add(self.allocated,n); }
}
fn main() {
    let mut stats=Stats{converted:0,classified:0,scanned:0,allocated:0};
    stats.record_converted(2); stats.record_classified(3); stats.record_scanned(5); stats.record_allocated(7);
    let before=stats; stats=Stats{converted:0,classified:0,scanned:0,allocated:0};
    println!("before {} {} {} {}",before.converted,before.classified,before.scanned,before.allocated);
    println!("after {} {} {} {}",stats.converted,stats.classified,stats.scanned,stats.allocated);
    stats.record_scanned(u64::MAX-2); stats.record_scanned(5); println!("saturated {}",stats.scanned);
}
