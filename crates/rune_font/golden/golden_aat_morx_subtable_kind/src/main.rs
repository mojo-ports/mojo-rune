use std::io::{self,BufRead};
fn main()->io::Result<()>{
    for line in io::stdin().lock().lines(){
        let ty:u8=line?.parse().unwrap();
        let kind=match ty{0=>Some(0),1=>Some(1),2=>Some(2),4=>Some(4),5=>Some(5),_=>None};
        if let Some(k)=kind{println!("{} 1",k)}else{println!("{} 0",ty)}
    }
    Ok(())
}
