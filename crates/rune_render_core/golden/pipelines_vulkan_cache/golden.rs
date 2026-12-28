// Ported from Rune (https://github.com/anomalyco/rune), crates/rune-render-core/src/pipelines/vulkan_cache.rs
// Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
//
// Golden-output printer for pipelines/vulkan_cache. Built and run by run_rust.sh next to this file,
// which copies the upstream sources (blake3, vulkan_cache.rs without its module-level pub mod/use
// lines, coordinator/handle.rs, coordinator/state.rs) into a scratch directory first.
// Prints the same lines as golden.mojo, in the same order.
#![allow(dead_code, unused)]
#[path = "blake3.rs"]
pub mod blake3;
#[path = "vulkan_cache.rs"]
pub mod vulkan_cache;
#[path = "handle.rs"]
pub mod handle;
#[path = "state.rs"]
mod state;

use std::path::Path;
use vulkan_cache::*;
use handle::{CacheHandleEffect, CacheHandleEvent, CacheHandleState, step_cache_handle};
use state::{SavePhase, SaveState, SpawningWorker};

struct Rng(u64);
impl Rng {
    fn next(&mut self) -> u64 {
        self.0 = (self.0 * 1103515245 + 12345) % 2147483648;
        self.0
    }
    fn below(&mut self, n: u64) -> u64 {
        self.next() % n
    }
    fn word(&mut self, alphabet: &[u8], max_len: u64) -> String {
        let n = self.below(max_len + 1);
        let mut s = String::new();
        for _ in 0..n {
            let k = self.below(alphabet.len() as u64) as usize;
            s.push(alphabet[k] as char);
        }
        s
    }
}

fn hex(bytes: &[u8]) -> String {
    let mut s = String::new();
    for b in bytes {
        s.push_str(&format!("{:02x}", b));
    }
    s
}

fn opt_path(p: Option<std::path::PathBuf>) -> String {
    match p {
        Some(p) => format!("Some:{}", p.display()),
        None => "None".to_string(),
    }
}

fn opt_str(p: Option<&str>) -> String {
    match p {
        Some(p) => format!("Some:{}", p),
        None => "None".to_string(),
    }
}

fn env_tag(e: EnvOverride) -> &'static str {
    match e {
        EnvOverride::Default => "Default",
        EnvOverride::ForceOn => "ForceOn",
        EnvOverride::ForceOff => "ForceOff",
    }
}

fn main() {
    let mut r = Rng(12345);
    let name_alpha = b"abcNVKmesa -_";
    let hexdig = b"0123456789abcdef";
    let drv_alpha = b"NVKmesa";
    let path_alpha = b"abc/.";

    // Section 1: cache key, filenames, NVIDIA classification.
    for i in 0..1000 {
        let a = r.next();
        let b = r.below(2);
        let mut vendor = (a * 2 + b) as u32;
        if r.below(3) == 0 {
            vendor = 0x10DE;
        }
        let device = r.next() as u32;
        let name = r.word(name_alpha, 8);
        let driver = if r.below(2) == 0 { r.word(drv_alpha, 6) } else { ["NVIDIA", "mesa", "NVK", "Turnip", ""][r.below(5) as usize].to_string() };
        let driver_info = if r.below(2) == 0 { r.word(drv_alpha, 6) } else { ["nvk-535", "Mesa 24", "proprietary", ""][r.below(4) as usize].to_string() };
        let api_version = r.next() as u32;
        let driver_version = r.next() as u32;
        let mut uuid = [0u8; 16];
        for j in 0..16 {
            uuid[j] = r.below(256) as u8;
        }
        let ptr_width = if r.below(2) == 0 { 4u8 } else { 8u8 };
        let fp = r.word(hexdig, 12);
        let app_kind = r.below(3);
        let app = if app_kind == 0 { None } else { Some(r.word(path_alpha, 6)) };
        let app_s: Option<&str> = app.as_deref();
        let input = CacheKeyInput {
            vendor,
            device,
            name: &name,
            driver: &driver,
            driver_info: &driver_info,
            api_version,
            driver_version,
            pipeline_cache_uuid: uuid,
            ptr_width,
            shader_fingerprint: &fp,
            app_id: app_s,
        };
        let key = compute_cache_key(&input);
        println!("key.{i}.hex={}", hex(&key));
        println!("key.{i}.filename={}", cache_filename(&key));
        println!("key.{i}.prefix={}", key_hex_prefix(&key));
        println!("key.{i}.uber_filename={}", cache_filename_with_prefix("vku-", &key));
        println!("key.{i}.path={}", cache_file_path_in_dir(Path::new("/cache"), &key).display());
        println!("key.{i}.nvidia={}", is_proprietary_nvidia(vendor, &driver, &driver_info));
    }

    // Section 2: cache directory resolution and validation.
    let dir_alpha = b"/a.~ x";
    for i in 0..1000 {
        let xdg = if r.below(4) == 0 { None } else { let abs = r.below(4) != 0; let w = r.word(dir_alpha, 6); Some(if abs { format!("/{w}") } else { w }) };
        let home = if r.below(4) == 0 { None } else { let abs = r.below(4) != 0; let w = r.word(dir_alpha, 6); Some(if abs { format!("/{w}") } else { w }) };
        let xs: Option<&str> = xdg.as_deref();
        let hs: Option<&str> = home.as_deref();
        println!("dir.{i}.linux={}", opt_path(resolve_linux_cache_dir(xs, hs)));
        println!("dir.{i}.macos={}", opt_path(resolve_macos_cache_dir(hs)));
        println!("dir.{i}.valid={}", opt_path(validate_cache_dir(xs.unwrap_or(""))));
    }
    println!("dir.nul={}", opt_path(validate_cache_dir("/a\0b")));
    println!("dir.trailing={}", opt_path(resolve_linux_cache_dir(Some("/x/"), Some("/"))));
    println!("dir.macos_root={}", opt_path(resolve_macos_cache_dir(Some("/"))));
    println!("dir.windows={}", opt_path(resolve_windows_cache_dir(Some("/w/x"))));

    // Section 3: env override parsing and opt-outs.
    let env_vals = ["1", "TRUE", " on ", "yes", "0", "False", "off", "NO", "maybe", "", "  ON\t", "2", "y"];
    let nv_vals = ["0", "false", " FALSE ", "1", "", "00", "no"];
    for i in 0..1000 {
        let ev = if r.below(5) == 0 { None } else { Some(env_vals[r.below(env_vals.len() as u64) as usize]) };
        println!("env.{i}.parse={}", env_tag(parse_env_override(ev)));
        println!("env.{i}.allows={}", env_allows_cache(ev));
        let nv = if r.below(4) == 0 { None } else { Some(nv_vals[r.below(nv_vals.len() as u64) as usize]) };
        println!("env.{i}.nvidia_disabled={}", nvidia_disk_cache_disabled(nv));
    }

    // Section 4: should_open_disk_cache over combinations.
    let envs = [EnvOverride::Default, EnvOverride::ForceOn, EnvOverride::ForceOff];
    let vendors = [0x10DEu32, 0x8086, 0x1002];
    let drivers = ["NVIDIA", "nvk", "mesa", "Turnip"];
    for i in 0..1000 {
        let e = envs[r.below(3) as usize];
        let api = r.below(2) == 0;
        let linux = r.below(2) == 0;
        let v = vendors[r.below(3) as usize];
        let d = drivers[r.below(4) as usize];
        let di = if r.below(3) == 0 { "Mesa" } else { "proprietary" };
        let nv = if r.below(3) == 0 { Some("0") } else if r.below(2) == 0 { None } else { Some("1") };
        println!("open.{i}={}", should_open_disk_cache(e, api, linux, v, d, di, nv));
    }

    // Section 5: app identity from exe path.
    for i in 0..500 {
        let p = r.word(b"/Apps.rune x", 14);
        println!("app.{i}={}", opt_str(app_identity_from_exe_path(Path::new(&p)).as_deref()));
    }

    // Section 6: CacheHandleState transitions over random event sequences.
    for seq in 0..300 {
        let mut state: CacheHandleState<u32> = if r.below(2) == 0 {
            CacheHandleState::Open(r.below(1000) as u32)
        } else {
            CacheHandleState::Released
        };
        println!("h.{seq}.init={}", match &state { CacheHandleState::Open(v) => format!("Open({v})"), CacheHandleState::Released => "Released".to_string() });
        for step in 0..6 {
            let kind = r.below(4);
            let ev = match kind {
                0 => CacheHandleEvent::Acquire,
                1 => CacheHandleEvent::InstallReopened { handle: r.below(1000) as u32, stale: r.below(3) == 0 },
                2 => CacheHandleEvent::Release { can_release_now: r.below(2) == 0 },
                _ => CacheHandleEvent::SaveDrained,
            };
            let eff = step_cache_handle(&mut state, ev);
            let es = match eff {
                CacheHandleEffect::Use { handle, discard } => format!("Use({handle},{})", match discard { Some(d) => format!("Some({d})"), None => "None".to_string() }),
                CacheHandleEffect::Reopen => "Reopen".to_string(),
                CacheHandleEffect::RetryReopen { discard } => format!("RetryReopen({discard})"),
                CacheHandleEffect::DropOutsideLock(h) => format!("Drop({h})"),
                CacheHandleEffect::DeferReleaseUntilSaved => "Defer".to_string(),
                CacheHandleEffect::Noop => "Noop".to_string(),
            };
            let ss = match &state { CacheHandleState::Open(v) => format!("Open({v})"), CacheHandleState::Released => "Released".to_string() };
            println!("h.{seq}.{step}={es} state={ss}");
        }
    }

    // Section 7: SaveState and SavePhase field layout (no worker threads).
    for i in 0..300 {
        let phase_kind = r.below(4);
        let rel = if r.below(2) == 0 { Some(r.below(100)) } else { None };
        let phase = match phase_kind {
            0 => SavePhase::Idle { last_worker: None },
            1 => SavePhase::Spawning {
                release_when_idle: rel,
                worker: [SpawningWorker::Running, SpawningWorker::FinishedOk, SpawningWorker::AbortedOrFailed][r.below(3) as usize],
            },
            2 => SavePhase::Running { worker: None, release_when_idle: rel },
            _ => SavePhase::Shutdown { spawning: r.below(2) == 0, worker: None },
        };
        let last_hash = if r.below(2) == 0 { None } else {
            let mut h = [0u8; 32];
            for j in 0..32 { h[j] = r.below(256) as u8; }
            Some(h)
        };
        let st = SaveState {
            dirty_gen: r.below(1000),
            flushed_gen: r.below(1000),
            activity_gen: r.below(1000),
            reopen_gen: r.below(1000),
            active_borrows: r.below(5) as usize,
            pinned_external: r.below(2) == 0,
            last_hash,
            phase,
        };
        let ph = match &st.phase {
            SavePhase::Idle { last_worker } => format!("Idle(worker={})", last_worker.is_some()),
            SavePhase::Spawning { release_when_idle, worker } => format!("Spawning({},{:?})", opt_u64(*release_when_idle), worker),
            SavePhase::Running { worker, release_when_idle } => format!("Running(worker={},{})", worker.is_some(), opt_u64(*release_when_idle)),
            SavePhase::Shutdown { spawning, worker } => format!("Shutdown({spawning},worker={})", worker.is_some()),
        };
        let lh = match st.last_hash { Some(h) => hex(&h), None => "None".to_string() };
        println!("save.{i}={} dirty={} flushed={} activity={} reopen={} borrows={} pinned={} hash={}", ph, st.dirty_gen, st.flushed_gen, st.activity_gen, st.reopen_gen, st.active_borrows, st.pinned_external, lh);
    }
}

fn opt_u64(v: Option<u64>) -> String {
    match v { Some(x) => format!("Some({x})"), None => "None".to_string() }
}
