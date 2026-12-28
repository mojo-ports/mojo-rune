use std::io::{self,BufRead};
const MAX_AAT_STEPS_BASE:usize=4096;
const MAX_AAT_STEPS_FACTOR:usize=64;
include!(concat!(env!("AAT_BUDGET_ORACLE_DIR"),"/step_budget.rs"));
fn main()->io::Result<()>{
    for line in io::stdin().lock().lines(){
        let count:usize=line?.parse().unwrap();
        println!("{}",step_budget(count));
    }
    Ok(())
}
