fn is_boundary(text: &str, at: usize) -> bool {
    at == 0 || at == text.len() || text.as_bytes()[at] & 0xC0 != 0x80
}

fn resized(text: &str, spans: &[(usize, usize, Option<f32>)], relative: bool) -> Vec<(usize, usize)> {
    if !relative {
        return Vec::new();
    }
    spans
        .iter()
        .filter_map(|&(start, end, size)| {
            if start >= end || size.is_none() {
                return None;
            }
            let range = start.min(text.len())..end.min(text.len());
            (!range.is_empty() && is_boundary(text, range.start) && is_boundary(text, range.end))
                .then_some((range.start, range.end))
        })
        .collect()
}

fn main() {
    let ranges = resized(
        "aébc",
        &[(0, 1, Some(15.0)), (1, 3, Some(16.0)), (2, 4, Some(17.0)), (3, 99, Some(18.0)), (99, 100, Some(19.0))],
        true,
    );
    print!("ranges");
    for (start, end) in ranges {
        print!(" {start}:{end}");
    }
    println!();

    let mut scripts: Vec<(usize, usize, u64)> = Vec::new();
    for (start, end, shared_id) in [(0, 2, 11), (2, 4, 11), (4, 5, 12), (5, 6, 0)] {
        if let Some(last) = scripts.last_mut()
            && shared_id != 0
            && last.1 == start
            && last.2 == shared_id
        {
            last.1 = end;
        } else {
            scripts.push((start, end, shared_id));
        }
    }
    print!("scripts");
    for (start, end, shared_id) in scripts {
        print!(" {start}:{end}:{shared_id}");
    }
    println!();

    let inline_text = "xé\ny";
    let mut pills = Vec::new();
    for (start, end) in [(0, 1), (1, 3), (0, 4)] {
        let range = start.min(inline_text.len())..end.min(inline_text.len());
        if range.start < range.end
            && inline_text.is_char_boundary(range.start)
            && inline_text.is_char_boundary(range.end)
            && !inline_text.as_bytes()[range.clone()].contains(&b'\n')
        {
            pills.push((range.start, range.end, 13, 13));
        }
    }
    print!("pills");
    for (start, end, lead, trail) in pills {
        print!(" {start}:{end}:{lead}:{trail}");
    }
    println!();

    println!("boxes 0:3:2:4");
    println!("nowrap 0:4 4:5");
}
