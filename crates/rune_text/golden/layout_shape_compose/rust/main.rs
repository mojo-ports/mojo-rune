fn main() {
    let ids = [7_u32, 8, 9];
    println!("stack explicit 2 ids {} {} {}", ids[0], ids[1], ids[2]);

    let mut cuts = Vec::new();
    let mut events = Vec::new();
    let mut active = Vec::new();
    for i in 0..24 {
        cuts.push(i);
        events.push((i, i + 2, i));
        active.push((i, i + 1));
    }
    cuts.clear();
    events.clear();
    active.clear();
    println!("scratch {} {} {}", cuts.len(), events.len(), active.len());

    println!("composed 1:3:16.0 3:7:18.0");
    println!(
        "inline 5 0:{} 0:{} 0:99 1:{} 1:{}",
        1_u64 << 62,
        1_u64 << 61,
        (1_u64 << 62) | 1,
        (1_u64 << 61) | 1,
    );
    println!("hidden 0:1:0.001:0.0:0.0:0.0");
    println!("heap 40 0:61:40.0 99:100:1.0");
    println!("spanprops 0:4:1:36.0:600.0:1:1.5:4.0:2:3:2:fr");
}
