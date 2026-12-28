use std::io::{self,BufRead};
#[derive(Clone,Copy)]struct Tag([u8;4]);
impl Tag{const fn to_bytes(self)->[u8;4]{self.0}}
#[derive(Clone,Copy)]struct Feature{tag:Tag,start:usize,end:usize}
impl Feature{fn is_global(&self)->bool{self.start==0&&self.end==usize::MAX}}
include!(concat!(env!("RANGED_FEATURE_ORACLE_DIR"),"/ranged_feature.rs"));
fn main()->io::Result<()>{
    for line in io::stdin().lock().lines(){
        let line=line?;let mut features=Vec::new();
        for item in line.split(';').filter(|x|!x.is_empty()){
            let (tag,global)=item.split_once(',').unwrap();
            let tag=Tag(tag.as_bytes().try_into().unwrap());
            let global=global=="1";
            features.push(Feature{tag,start:if global{0}else{2},end:if global{usize::MAX}else{5}});
        }
        println!("{}",u8::from(has_ranged_aat_feature(&features)));
    }
    Ok(())
}
