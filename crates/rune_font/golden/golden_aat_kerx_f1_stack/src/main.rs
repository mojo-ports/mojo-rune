use std::io::{self, BufRead};
fn update_stack(stack: &mut [usize; 8], mut depth: usize, index: usize, flags: u16, is_eot: bool) -> usize {
    if flags & 0x2000 != 0 { depth = 0; }
    if flags & 0x8000 != 0 && !is_eot {
        if depth == 8 { stack.copy_within(1..8, 0); depth -= 1; }
        stack[depth] = index; depth += 1;
    }
    depth
}
fn main() -> io::Result<()> {
    for line in io::stdin().lock().lines() {
        let line = line?; let mut p = line.split('|');
        let mut stack = [0usize; 8]; for (i,v) in p.next().unwrap().split(',').enumerate() { stack[i] = v.parse().unwrap(); }
        let depth: usize = p.next().unwrap().parse().unwrap(); let index: usize = p.next().unwrap().parse().unwrap(); let flags: u16 = p.next().unwrap().parse().unwrap(); let eot = p.next().unwrap() == "1";
        let depth = update_stack(&mut stack, depth, index, flags, eot);
        println!("{}|{}", depth, stack.iter().map(|v| v.to_string()).collect::<Vec<_>>().join(","));
    }
    Ok(())
}
