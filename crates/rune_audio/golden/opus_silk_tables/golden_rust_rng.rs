// Shared deterministic generator; mirrored in golden_silk_tables.mojo (Lcg).
pub struct Lcg(pub i64);

impl Lcg {
    pub fn next(&mut self) -> i64 {
        self.0 = (self.0 * 1103515245 + 12345) % 2147483648;
        self.0
    }
    pub fn range(&mut self, lo: i64, hi: i64) -> i64 {
        lo + self.next() % (hi - lo + 1)
    }
    pub fn i32full(&mut self) -> i32 {
        let v = (self.next() << 1) ^ self.next();
        (v & 0xFFFF_FFFF) as u32 as i32
    }
}
