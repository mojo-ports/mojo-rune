use rune_text_raster::atlas::{sparse::SparsePage, Atlas, AtlasBacking};

fn line(label: &str, bytes: &[u8]) {
    print!("{label} {}", bytes.len());
    for byte in bytes {
        print!(" {byte}");
    }
    println!();
}

fn main() {
    let mut atlas = Atlas::new();
    let mask = [0, 10, 20, 0, 30, 40];
    atlas.write_cpu_fill(0, [1, 1, 3, 2], &mask);
    line("C", &atlas.copy_mask_bytes(0, 1, 1, 3, 2).unwrap());
    atlas.set_backing(AtlasBacking::Gpu);
    line("G", &atlas.copy_mask_bytes(0, 1, 1, 3, 2).unwrap());
    let mut scratch = Vec::new();
    let mut uploads = Vec::new();
    let non_append = atlas.drain_sparse_uploads(0, false, &mut scratch, |x, y, w, h, bytes| {
        let sum: u32 = bytes.iter().map(|&b| u32::from(b)).sum();
        uploads.push((x, y, w, h, sum));
    });
    print!("D {} {}", u8::from(non_append), uploads.len());
    for (x, y, w, h, sum) in uploads {
        print!(" {x} {y} {w} {h} {sum}");
    }
    println!();
    atlas.set_backing(AtlasBacking::Cpu);
    line("R", &atlas.copy_mask_bytes(0, 1, 1, 3, 2).unwrap());

    let mut gpu = Atlas::new();
    gpu.set_backing(AtlasBacking::Gpu);
    let pixels = [10, 20, 30, 40];
    let glyph = gpu.put(2, 2, &pixels, 0, 2).unwrap();
    line(
        "P",
        &gpu
            .copy_mask_bytes(
                usize::from(glyph.page),
                u32::from(glyph.x),
                u32::from(glyph.y),
                u32::from(glyph.w),
                u32::from(glyph.h),
            )
            .unwrap(),
    );
    let mut scratch = Vec::new();
    let mut uploads = Vec::new();
    let non_append = gpu.drain_sparse_uploads(0, false, &mut scratch, |x, y, w, h, bytes| {
        let sum: u32 = bytes.iter().map(|&b| u32::from(b)).sum();
        uploads.push((x, y, w, h, sum));
    });
    print!("Q {} {}", u8::from(non_append), uploads.len());
    for (x, y, w, h, sum) in uploads {
        print!(" {x} {y} {w} {h} {sum}");
    }
    println!();

    let mut coalesced = Atlas::new();
    coalesced.set_backing(AtlasBacking::Gpu);
    coalesced.put(2, 2, &[1, 2, 3, 4], 0, 2).unwrap();
    coalesced.put(2, 2, &[5, 6, 7, 8], 0, 2).unwrap();
    let mut scratch = Vec::new();
    let mut uploads = Vec::new();
    let non_append = coalesced.drain_sparse_uploads(0, false, &mut scratch, |x, y, w, h, bytes| {
        let sum: u32 = bytes.iter().map(|&b| u32::from(b)).sum();
        uploads.push((x, y, w, h, sum));
    });
    print!("C2 {} {}", u8::from(non_append), uploads.len());
    for (x, y, w, h, sum) in uploads {
        print!(" {x} {y} {w} {h} {sum}");
    }
    println!();

    let mut sparse = SparsePage::default();
    sparse.push(4, 1, 1, 1, false, &[9]);
    sparse.push(1, 1, 1, 1, false, &[7]);
    let mut scratch = Vec::new();
    let mut uploads = Vec::new();
    let (did_full, non_append) = sparse.drain_uploads(true, &mut scratch, |x, y, w, h, bytes| {
        let sum: u32 = bytes.iter().map(|&b| u32::from(b)).sum();
        uploads.push((x, y, w, h, sum));
    });
    print!("F {} {} {}", u8::from(did_full), u8::from(non_append), uploads.len());
    for (x, y, w, h, sum) in uploads {
        print!(" {x} {y} {w} {h} {sum}");
    }
    println!();
}
