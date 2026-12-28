// Golden driver for rune-window core types: cursor, icon, window (buttons, resize cursor,
// Wayland WM state, activation token), event (element state, force, inner-size writer) and
// monitor ordering. Output is one line per case; the Mojo twin prints the same text.
//
// Build: copy this file to <scratch>/src/main.rs of a cargo crate whose Cargo.toml has
//   rune-window = { path = "upstream/src/crates/rune-window" }
// then `cargo run --offline` (bitflags comes from the local registry cache). Upstream is not edited.
// Windows-only pieces (platform/windows.rs IconExtWindows) are not covered: that file needs the
// windows crate, and Icon::from_data is pub(crate).

use rune_window::cursor::{CursorIcon, CustomCursor, CustomCursorSource};
use rune_window::dpi::{PhysicalPosition, PhysicalSize};
use rune_window::event::{ElementState, Force, InnerSizeWriter};
use rune_window::icon::Icon;
use rune_window::monitor::{MonitorInfo, MonitorNativeId, VideoModeInfo};
use rune_window::window::{
    ActivationToken, ResizeDirection, WaylandTiledEdges, WaylandWmCapabilities, WaylandWmState,
    WindowButtons,
};
use std::sync::{Arc, Mutex};

const DIMS: [u32; 13] = [0, 1, 2, 3, 5, 7, 63, 64, 65, 2047, 2048, 2049, 65535];
const DELTAS: [i64; 5] = [-4, -1, 0, 1, 4];

fn sat_dec(x: u32) -> u32 {
    x.saturating_sub(1)
}

// Byte count for a case: exact pixel count plus delta while the image is small enough to
// allocate; otherwise a small buffer (the size check fires first for big images anyway).
fn bytes_for(w: u64, h: u64, delta: i64) -> usize {
    let base: i64 = if w * h <= 65536 { (w * h * 4) as i64 } else { 4 };
    (base + delta).max(0) as usize
}

fn pattern(n: usize) -> Vec<u8> {
    (0..n).map(|i| ((i * 7) % 256) as u8).collect()
}

fn checksum(b: &[u8]) -> u64 {
    b.iter().map(|&x| x as u64).sum()
}

const ALL_ICONS: [CursorIcon; 34] = [
    CursorIcon::Default,
    CursorIcon::ContextMenu,
    CursorIcon::Help,
    CursorIcon::Pointer,
    CursorIcon::Progress,
    CursorIcon::Wait,
    CursorIcon::Cell,
    CursorIcon::Crosshair,
    CursorIcon::Text,
    CursorIcon::VerticalText,
    CursorIcon::Alias,
    CursorIcon::Copy,
    CursorIcon::Move,
    CursorIcon::NoDrop,
    CursorIcon::NotAllowed,
    CursorIcon::Grab,
    CursorIcon::Grabbing,
    CursorIcon::EResize,
    CursorIcon::NResize,
    CursorIcon::NeResize,
    CursorIcon::NwResize,
    CursorIcon::SResize,
    CursorIcon::SeResize,
    CursorIcon::SwResize,
    CursorIcon::WResize,
    CursorIcon::EwResize,
    CursorIcon::NsResize,
    CursorIcon::NeswResize,
    CursorIcon::NwseResize,
    CursorIcon::ColResize,
    CursorIcon::RowResize,
    CursorIcon::AllScroll,
    CursorIcon::ZoomIn,
    CursorIcon::ZoomOut,
];

fn make_mon(
    name: Option<&str>,
    size: (u32, u32),
    pos: (i32, i32),
    scale: f64,
    refresh: Option<u32>,
    id: MonitorNativeId,
    modes: Vec<VideoModeInfo>,
) -> MonitorInfo {
    MonitorInfo {
        name: name.map(|s| s.to_string()),
        size: PhysicalSize::new(size.0, size.1),
        position: PhysicalPosition::new(pos.0, pos.1),
        scale_factor: scale,
        refresh_rate_millihertz: refresh,
        native_id: id,
        video_modes: modes,
    }
}

fn mode(w: u32, h: u32, bits: u16, refresh: u32) -> VideoModeInfo {
    VideoModeInfo {
        size: PhysicalSize::new(w, h),
        bit_depth: bits,
        refresh_rate_millihertz: refresh,
    }
}

fn main() {
    // CursorIcon names and cursor default.
    for (i, icon) in ALL_ICONS.iter().enumerate() {
        println!("icon_name {} {}", i, icon.name());
    }
    println!("cursor_default_is_icon_default {}", u8::from(matches!(
        rune_window::cursor::Cursor::default(),
        rune_window::cursor::Cursor::Icon(CursorIcon::Default)
    )));

    // Custom cursor validation sweep.
    for &w in &DIMS {
        for &h in &DIMS {
            for &delta in &DELTAS {
                let n = bytes_for(w as u64, h as u64, delta);
                let hx_list = [0u16, 1, sat_dec(w).min(65535) as u16, w.min(65535) as u16, 65535];
                let hy_list = [0u16, 1, sat_dec(h).min(65535) as u16, h.min(65535) as u16, 65535];
                for &hx in &hx_list {
                    for &hy in &hy_list {
                        let rgba = pattern(n);
                        match CustomCursorSource::from_rgba(rgba, w as u16, h as u16, hx, hy) {
                            Ok(s) => println!(
                                "cursor_ok {} {} {} {} {} {}",
                                s.width(),
                                s.height(),
                                s.hotspot_x(),
                                s.hotspot_y(),
                                s.rgba().len(),
                                checksum(s.rgba())
                            ),
                            Err(e) => println!("cursor_err {}", e),
                        }
                    }
                }
            }
        }
    }

    // CustomCursor identity: clones share a source, from_source makes a new identity.
    let src = CustomCursorSource::from_rgba(vec![1, 2, 3, 4], 1, 1, 0, 0).unwrap();
    let a = CustomCursor::from_source(src.clone());
    let b = a.clone();
    let c = CustomCursor::from_source(src.clone());
    println!("cc_identity {} {} {}", u8::from(a == b), u8::from(a == c), a.source().width());

    // Icon RGBA validation sweep.
    for &w in &DIMS {
        for &h in &DIMS {
            for &delta in &DELTAS {
                let n = bytes_for(w as u64, h as u64, delta);
                match Icon::from_rgba(pattern(n), w, h) {
                    Ok(icon) => println!(
                        "icon_ok {} {} {} {}",
                        icon.width(),
                        icon.height(),
                        icon.rgba().len(),
                        checksum(icon.rgba())
                    ),
                    Err(e) => println!("icon_err {}", e),
                }
            }
        }
    }

    // WindowButtons: contains over every 3-bit mask pair, and the default.
    println!("buttons_default {}", WindowButtons::default().bits());
    for b in 0u32..=8 {
        for f in 0u32..=8 {
            let have = WindowButtons::from_bits_retain(b);
            let want = WindowButtons::from_bits_retain(f);
            println!("buttons_contains {} {} {}", b, f, u8::from(have.contains(want)));
        }
    }

    // Resize direction to cursor icon.
    let dirs = [
        ResizeDirection::East,
        ResizeDirection::North,
        ResizeDirection::NorthEast,
        ResizeDirection::NorthWest,
        ResizeDirection::South,
        ResizeDirection::SouthEast,
        ResizeDirection::SouthWest,
        ResizeDirection::West,
    ];
    for d in dirs {
        println!("resize_cursor {}", CursorIcon::from(d).name());
    }

    // Wayland tiled edges round trip.
    for m in 0u32..16 {
        let arr = [m & 1 != 0, m & 2 != 0, m & 4 != 0, m & 8 != 0];
        let back = WaylandTiledEdges::from_array(arr).to_array();
        let s: Vec<String> = back.iter().map(|&x| u8::from(x).to_string()).collect();
        println!("tiled {}", s.join(" "));
    }

    // Wayland WM state to_tuple over server decorations, edges and capabilities.
    for sd in [false, true] {
        let mut tiled_opts: Vec<Option<u32>> = vec![None];
        tiled_opts.extend((0u32..16).map(Some));
        let mut caps_opts: Vec<Option<u16>> = vec![None];
        caps_opts.extend((0u16..16).map(Some));
        for t in &tiled_opts {
            for c in &caps_opts {
                let state = WaylandWmState {
                    server_decorations: sd,
                    tiled_edges: t.map(|m| {
                        WaylandTiledEdges::from_array([
                            m & 1 != 0,
                            m & 2 != 0,
                            m & 4 != 0,
                            m & 8 != 0,
                        ])
                    }),
                    capabilities: c.map(WaylandWmCapabilities::from_bits_retain),
                };
                let (osd, edges, caps) = state.to_tuple();
                let e = match edges {
                    Some(a) => a.iter().map(|&x| if x { '1' } else { '0' }).collect::<String>(),
                    None => "-".to_string(),
                };
                let k = match caps {
                    Some(v) => v.to_string(),
                    None => "-".to_string(),
                };
                println!("wm {} {} {}", u8::from(osd), e, k);
            }
        }
    }

    // Activation token round trip.
    for s in ["", "abc", "tok-123", "\u{e9}\u{2713}"] {
        let t = ActivationToken::from_raw(s.to_string());
        println!("token {} {}", t.as_str(), t.clone().into_raw());
    }

    // ElementState.
    println!("elem {} {}", u8::from(ElementState::Pressed.is_pressed()), u8::from(ElementState::Released.is_pressed()));

    // Force normalization: bit patterns of the f64 result.
    let forces = [0.0f64, 0.5, 1.0, 2.0, 0.333333, -0.25];
    let maxes = [0.0f64, 1.0, 2.0, -1.0, 3.0, 0.7];
    let alts: [Option<f64>; 8] = [
        None,
        Some(0.0),
        Some(0.1),
        Some(0.5),
        Some(1.5707963267948966),
        Some(3.141592653589793),
        Some(-0.5),
        Some(1e-300),
    ];
    for &f in &forces {
        for &m in &maxes {
            for &a in &alts {
                let v = Force::Calibrated { force: f, max_possible_force: m, altitude_angle: a }
                    .normalized();
                println!("force {}", v.to_bits());
            }
        }
    }
    for v in [0.0f64, 0.25, 1.0, -0.5] {
        println!("force_norm {}", Force::Normalized(v).normalized().to_bits());
    }

    // InnerSizeWriter: live cell, equality, and a dropped cell.
    let cell = Arc::new(Mutex::new(PhysicalSize::new(10u32, 20u32)));
    let mut w = InnerSizeWriter::new(Arc::downgrade(&cell));
    let w2 = w.clone();
    let other = Arc::new(Mutex::new(PhysicalSize::new(1u32, 1u32)));
    let w_other = InnerSizeWriter::new(Arc::downgrade(&other));
    println!("isw_eq {} {}", u8::from(w == w2), u8::from(w == w_other));
    match w.request_inner_size(PhysicalSize::new(30, 40)) {
        Ok(()) => {
            let g = cell.lock().unwrap();
            println!("isw_ok {} {}", g.width, g.height);
        }
        Err(e) => println!("isw_err {}", e),
    }
    drop(cell);
    match w2.clone().request_inner_size(PhysicalSize::new(5, 6)) {
        Ok(()) => println!("isw_dropped_ok"),
        Err(e) => println!("isw_dropped_err {}", e),
    }

    // Monitor ordering (derived for native id and video mode; field order for MonitorInfo).
    let mons = vec![
        make_mon(Some("A"), (1920, 1080), (0, 0), 2.0, Some(60000), MonitorNativeId::Unknown(1), vec![]),
        make_mon(None, (1920, 1080), (0, 0), 2.0, None, MonitorNativeId::Unknown(1), vec![]),
        make_mon(
            Some("Built-in"),
            (3024, 1964),
            (0, 0),
            2.0,
            Some(120000),
            MonitorNativeId::MacOS { display_id: 5 },
            vec![mode(3024, 1964, 32, 120000)],
        ),
        make_mon(
            Some("Built-in"),
            (3024, 1964),
            (0, 0),
            2.0,
            Some(120000),
            MonitorNativeId::MacOS { display_id: 5 },
            vec![mode(1512, 982, 32, 60000), mode(3024, 1964, 32, 120000)],
        ),
        make_mon(
            Some("DELL"),
            (2560, 1440),
            (-2560, 0),
            1.25,
            Some(59940),
            MonitorNativeId::Windows { hmonitor: -7, device_name: "\\\\.\\DISPLAY1".to_string() },
            vec![],
        ),
        make_mon(
            Some("DELL"),
            (2560, 1440),
            (-2560, 0),
            1.25,
            Some(59940),
            MonitorNativeId::Windows { hmonitor: 3, device_name: "\\\\.\\DISPLAY2".to_string() },
            vec![],
        ),
        make_mon(None, (1280, 720), (100, 100), 1.0, None, MonitorNativeId::Wayland(2), vec![]),
        make_mon(
            Some("x"),
            (1280, 720),
            (0, 0),
            1.0000001,
            Some(0),
            MonitorNativeId::X11(9),
            vec![mode(1280, 720, 24, 0)],
        ),
        make_mon(Some(""), (800, 600), (0, 0), 0.0, None, MonitorNativeId::Web(0), vec![]),
    ];
    for i in 0..mons.len() {
        for j in 0..mons.len() {
            println!("mon_cmp {} {} {}", i, j, mons[i].cmp(&mons[j]) as i32);
        }
    }

    let modes = vec![
        mode(1920, 1080, 32, 60000),
        mode(1920, 1080, 24, 60000),
        mode(1920, 1080, 32, 120000),
        mode(1280, 720, 32, 60000),
        mode(3840, 2160, 16, 30000),
    ];
    for i in 0..modes.len() {
        for j in 0..modes.len() {
            println!("mode_cmp {} {} {}", i, j, modes[i].cmp(&modes[j]) as i32);
        }
    }
}
