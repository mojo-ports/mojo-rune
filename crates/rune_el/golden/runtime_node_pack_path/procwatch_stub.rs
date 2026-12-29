// Stand-in for the procwatch crate (gauges are not part of the Mojo port). Built as an rlib.
#![allow(dead_code)]
// Stand-in for the procwatch crate (gauges are not part of the Mojo port).
pub struct Gauge;
impl Gauge {
    pub const fn heap(_name: &'static str) -> Gauge {
        Gauge
    }
}
pub struct Lease;
impl Lease {
    pub const fn empty(_g: &'static Gauge) -> Lease {
        Lease
    }
    pub fn set(&mut self, _bytes: usize) {}
}
pub fn gauges_enabled() -> bool {
    false
}
