use std::io::{self, BufRead};

include!(concat!(env!("STATE_ORACLE_DIR"), "/advance_state.rs"));

fn main() -> io::Result<()> {
    for line in io::stdin().lock().lines() {
        let line = line?;
        let v: Vec<u32> = line.split(',').map(|s| s.parse().unwrap()).collect();
        let (mut state, mut idx, mut steps) = (v[0] as u16, v[1] as usize, v[2] as u8);
        let advanced = advance_state(&mut state, &mut idx, &mut steps, v[3] as u16, v[4] != 0, v[5] != 0);
        println!("{} {} {} {}", u8::from(advanced), state, idx, steps);
    }
    Ok(())
}
