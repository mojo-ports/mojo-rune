// Rust reference for atlas_state_golden.mojo; 2,048 generated placements and byte samples.
use rune_text_raster::atlas::Atlas;

fn sample(atlas: &Atlas, page: usize, x: usize, y: usize) -> u8 {
    let index = y * 2048 + x;
    atlas.page_data(page).expect("atlas page")[index]
}

fn main() {
    let mut atlas = Atlas::new();
    for i in 0u32..2048 {
        let w = (i * 37 % 61) + 1;
        let h = (i * 53 % 67) + 1;
        let pixels: Vec<u8> = (0..w * h)
            .map(|j| ((i * 17 + j * 29) % 251) as u8)
            .collect();
        let left = ((i * 31) % 70001) as i32 - 35000;
        let top = ((i * 17) % 70001) as i32 - 35000;
        if let Some(g) = atlas.put(w, h, &pixels, left, top) {
            let page = usize::from(g.page);
            let x = usize::from(g.x);
            let y = usize::from(g.y);
            let gw = usize::from(g.w);
            let gh = usize::from(g.h);
            println!(
                "P {} {} {} {} {} {} {} {} {} {} {} {} {} {} {} {} {} {}",
                i,
                page,
                x,
                y,
                gw,
                gh,
                g.left,
                g.top,
                sample(&atlas, page, x - 1, y - 1),
                sample(&atlas, page, x, y),
                sample(&atlas, page, x + gw / 2, y + gh / 2),
                sample(&atlas, page, x + gw - 1, y + gh - 1),
                sample(&atlas, page, x + gw, y + gh),
                atlas.page_count(),
                atlas.resets(),
                atlas.global_clock(),
                atlas.rasterized(),
                atlas.missed(),
            );
        } else {
            println!(
                "N {} {} {} {} {} {}",
                i,
                atlas.page_count(),
                atlas.resets(),
                atlas.global_clock(),
                atlas.rasterized(),
                atlas.missed(),
            );
        }
    }
}
