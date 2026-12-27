#[derive(Clone, Copy)]
enum Stage { Shape, GlyphAtlas, Warm, SystemFallback }

type LegacyEnter = fn() -> u64;
type LegacyExit = fn(u64) -> u64;
type StageEnter = fn(Stage) -> u64;
type StageExit = fn(Stage, u64) -> u64;

#[derive(Clone, Copy)]
struct Scope {
    active: bool,
    stage: bool,
    kind: Stage,
    token: u64,
    legacy_exit: LegacyExit,
    stage_exit: StageExit,
}

impl Scope {
    fn close(self) -> u64 {
        if !self.active { return 0; }
        if self.stage { (self.stage_exit)(self.kind, self.token) }
        else { (self.legacy_exit)(self.token) }
    }
}

struct Hooks {
    legacy: Option<(LegacyEnter, LegacyExit)>,
    stage: Option<(StageEnter, StageExit)>,
}

impl Hooks {
    fn shape(&self) -> Scope {
        if let Some((enter, exit)) = self.stage {
            let token = enter(Stage::Shape);
            return Scope { active: token != 0, stage: true, kind: Stage::Shape, token, legacy_exit: zero_legacy_exit, stage_exit: exit };
        }
        if let Some((enter, exit)) = self.legacy {
            let token = enter();
            return Scope { active: token != 0, stage: false, kind: Stage::Shape, token, legacy_exit: exit, stage_exit: zero_stage_exit };
        }
        Scope { active: false, stage: false, kind: Stage::Shape, token: 0, legacy_exit: zero_legacy_exit, stage_exit: zero_stage_exit }
    }
    fn stage_scope(&self, kind: Stage) -> Scope {
        let Some((enter, exit)) = self.stage else {
            return Scope { active: false, stage: true, kind, token: 0, legacy_exit: zero_legacy_exit, stage_exit: zero_stage_exit };
        };
        let token = enter(kind);
        Scope { active: token != 0, stage: true, kind, token, legacy_exit: zero_legacy_exit, stage_exit: exit }
    }
}

fn zero_legacy_exit(_: u64) -> u64 { 0 }
fn zero_stage_exit(_: Stage, _: u64) -> u64 { 0 }
fn legacy_enter() -> u64 { 8 }
fn legacy_exit(token: u64) -> u64 { token + 900 }
fn stage_enter(stage: Stage) -> u64 {
    match stage { Stage::Warm => 0, Stage::Shape => 11, _ => 12 }
}
fn stage_exit(stage: Stage, token: u64) -> u64 {
    let index = match stage { Stage::Shape => 1, Stage::GlyphAtlas => 2, Stage::Warm => 3, Stage::SystemFallback => 4 };
    index * 1000 + token
}

fn main() {
    let hooks = Hooks { legacy: Some((legacy_enter, legacy_exit)), stage: Some((stage_enter, stage_exit)) };
    println!("stage-shape {}", hooks.shape().close());
    println!("zero-token {}", hooks.stage_scope(Stage::Warm).close());
    println!("stage-atlas {}", hooks.stage_scope(Stage::GlyphAtlas).close());
    println!("stage-system {}", hooks.stage_scope(Stage::SystemFallback).close());
    let legacy = Hooks { legacy: Some((legacy_enter, legacy_exit)), stage: None };
    println!("legacy-shape {}", legacy.shape().close());
    println!("no-stage-hook {}", legacy.stage_scope(Stage::Shape).close());
    let none = Hooks { legacy: None, stage: None };
    println!("no-hook {}", none.shape().close());
}
