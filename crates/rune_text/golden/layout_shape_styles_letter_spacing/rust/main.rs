fn predicted_trak(at: usize) -> f32 {
    if at < 8 { 0.25 } else { 0.5 }
}

fn display(value: f32) -> String {
    if value.fract() == 0.0 {
        format!("{value:.1}")
    } else {
        value.to_string()
    }
}

fn lookup(overrides: &[(usize, usize, f32, f32)], at: usize) -> Option<(f32, f32)> {
    overrides
        .iter()
        .rev()
        .find(|(start, end, _, _)| *start <= at && at < *end)
        .map(|(_, _, override_spacing, pushed)| (*override_spacing, *pushed))
}

fn main() {
    let overrides = [(0, 4, 0.5, 0.75), (2, 7, 0.75, 1.0), (8, 10, 1.0, 1.5)];
    print!("pushed {}", overrides.len());
    for (start, end, _, pushed) in overrides {
        print!(" {start}:{end}:{}", display(pushed));
    }
    println!();

    let at_one = lookup(&overrides, 1).unwrap();
    let at_five = lookup(&overrides, 5).unwrap();
    let at_seven = lookup(&overrides, 7).map_or(0.125, |(_, pushed)| pushed);
    println!(
        "at {} {} {}",
        display(at_one.0),
        display(at_one.1),
        display(at_seven)
    );
    println!("override {} {}", display(at_one.0), display(at_five.0));

    let zero_spacing = [(3, 4), (8, 9)];
    let cuts = [0, 2, 3, 4, 7, 8, 9, 10];
    print!("sub");
    for pair in cuts.windows(2) {
        let (start, end) = (pair[0], pair[1]);
        if zero_spacing.iter().any(|(a, b)| *a <= start && end <= *b) {
            continue;
        }
        match lookup(&overrides, start) {
            Some((ov, pushed)) => {
                print!(" {start}:{end}:{}:{}", display(ov), display(pushed))
            }
            None => print!(" {start}:{end}:none"),
        }
    }
    println!();

    let _predicted = predicted_trak(8);
    println!("exact 0");
    println!("preselected 0");
}
