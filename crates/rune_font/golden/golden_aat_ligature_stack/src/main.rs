use std::io::{self,BufRead};
const MAX_AAT_LIG_STACK:usize=16;
fn main()->io::Result<()>{
    for line in io::stdin().lock().lines(){
        let line=line?;let mut p=line.split('|');
        let mut stack:Vec<usize>=p.next().unwrap().split(',').filter(|s|!s.is_empty()).map(|s|s.parse().unwrap()).collect();
        let stored:Vec<usize>=p.next().unwrap().split(',').filter(|s|!s.is_empty()).map(|s|s.parse().unwrap()).collect();
        for &sp in stored.iter().rev(){
            if stack.len()<MAX_AAT_LIG_STACK{stack.push(sp);}
        }
        println!("{}",stack.iter().map(|v|v.to_string()).collect::<Vec<_>>().join(","));
    }
    Ok(())
}
