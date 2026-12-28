// Golden-only stand-in for upstream tracked/deps.rs (port part 57.21). The driver never records a
// pull-validated Selector, so the dependency list stays empty and these bodies are never reached.
#![allow(dead_code, unused)]
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(crate) enum InlineRev { Clean }
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(crate) enum InlineHold { Hold }
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum DepsCheck { Clean }
pub(crate) trait PullDep {}
#[derive(Clone)]
pub struct RecordedDep;
impl std::fmt::Debug for RecordedDep {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result { write!(f, "dep") }
}
impl RecordedDep {
    pub fn holds(&self) -> bool { true }
    pub(crate) fn is_verified_at(&self, _epoch: (u64, u64)) -> bool { true }
}
pub fn dedup_deps(_deps: &mut Vec<RecordedDep>) {}
pub fn all_deps_hold(_deps: &[RecordedDep]) -> bool { true }
pub fn check_deps_inline(_deps: &[RecordedDep], _now: (u64, u64)) -> DepsCheck { DepsCheck::Clean }
