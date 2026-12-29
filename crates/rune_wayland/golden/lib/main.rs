// Golden reference: prints the cfg-gate results of upstream rune-wayland lib.rs for the Mojo port.
// Each case is 7 target/feature facts: unix, apple, android, redox, wasm, feature "wayland-core",
// feature "wayland". The gate expressions mirror the upstream cfg attributes literally.
// Cases: all 128 combinations, then 1024 from a seeded LCG (same generator in lib_golden.mojo).

fn desktop(unix: bool, apple: bool, android: bool, redox: bool, wasm: bool) -> bool {
    unix && !(apple || android || redox || wasm)
}

fn core(desk: bool, wayland: bool, core_feat: bool) -> bool {
    desk && (wayland || core_feat)
}

fn ext(desk: bool, wayland: bool) -> bool {
    desk && wayland
}

fn main() {
    let host_desk = cfg!(all(
        unix,
        not(any(
            target_vendor = "apple",
            target_os = "android",
            target_os = "redox",
            target_family = "wasm"
        ))
    ));
    println!("host_desktop {}", host_desk);
    let mut cases: Vec<[bool; 7]> = Vec::new();
    for m in 0u32..128 {
        let mut c = [false; 7];
        for k in 0..7 {
            c[k] = (m >> k) & 1 == 1;
        }
        cases.push(c);
    }
    let mut state: u64 = 2024;
    for _ in 0..1024 {
        state = (state * 1103515245 + 12345) & 0x7FFF_FFFF;
        let mut c = [false; 7];
        for k in 0..7 {
            c[k] = (state >> (16 + k)) & 1 == 1;
        }
        cases.push(c);
    }
    for (i, c) in cases.iter().enumerate() {
        let desk = desktop(c[0], c[1], c[2], c[3], c[4]);
        let core_on = core(desk, c[6], c[5]);
        let ext_on = ext(desk, c[6]);
        let nostd = !core_on && !ext_on;
        let bits: String = c.iter().map(|&b| if b { '1' } else { '0' }).collect();
        println!("{} {} {} {} {}", i, bits, core_on as u8, ext_on as u8, nostd as u8);
    }
    // Mojo WAYLAND_ENABLED is the desktop-Unix host gate (the feature split is not modelled).
    println!("host_enabled {}", host_desk);
}
