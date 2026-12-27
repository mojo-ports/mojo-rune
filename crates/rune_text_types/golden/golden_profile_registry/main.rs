use std::sync::OnceLock;

type PhaseEnter = fn() -> u64;
type PhaseExit = fn(u64) -> u64;
type StageEnter = fn(u8) -> u64;
type StageExit = fn(u8, u64) -> u64;

static PHASE: OnceLock<(PhaseEnter, PhaseExit)> = OnceLock::new();
static STAGE: OnceLock<(StageEnter, StageExit)> = OnceLock::new();

fn set_phase(enter: PhaseEnter, exit: PhaseExit) { let _ = PHASE.set((enter, exit)); }
fn set_stage(enter: StageEnter, exit: StageExit) { let _ = STAGE.set((enter, exit)); }
fn first_phase() -> u64 { 3 }
fn later_phase() -> u64 { 90 }
fn phase_exit(token: u64) -> u64 { token + 100 }
fn first_stage(_: u8) -> u64 { 5 }
fn later_stage(_: u8) -> u64 { 70 }
fn stage_exit(_: u8, token: u64) -> u64 { token + 1000 }

fn main() {
    set_phase(first_phase, phase_exit);
    set_phase(later_phase, phase_exit);
    set_stage(first_stage, stage_exit);
    set_stage(later_stage, stage_exit);
    let (enter, exit) = STAGE.get().copied().unwrap();
    println!("shape {}", exit(0, enter(0)));
    println!("stage {}", exit(2, enter(2)));
    let legacy_only: OnceLock<(PhaseEnter, PhaseExit)> = OnceLock::new();
    let _ = legacy_only.set((first_phase, phase_exit));
    let _ = legacy_only.set((later_phase, phase_exit));
    let (enter, exit) = legacy_only.get().copied().unwrap();
    println!("legacy {}", exit(enter()));
}
