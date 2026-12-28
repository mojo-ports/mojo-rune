fn shaped_offset(ranges:&[(u32,u32)],local:usize)->usize {
    let mut shift=0; for &(a,b) in ranges { shift+=3*(((a as usize)<local) as usize + ((b as usize)<=local) as usize); }
    local+shift
}
fn content_offset(ranges:&[(u32,u32)],at:usize)->usize {
    let mut shift=0; for &(a,b) in ranges { let begin=a as usize; let end=b as usize; let fsi=begin+shift;
        if at<=fsi {return at-shift;} if at<=fsi+3 {return begin;} let pdi=end+shift+3;
        if at<pdi {return at-shift-3;} if at<=pdi+3 {return end;} shift+=6;
    } at-shift
}
fn main() {
    let ranges=[(2,5)];
    for at in [99usize,100,102,105,110,111] { let local=at.clamp(100,110)-100; println!("shaped {at} {}",shaped_offset(&ranges,local)); }
    for at in [0usize,2,5,7,12] { println!("content {at} {}",100+content_offset(&ranges,at)); }
    println!("whole {} {}",7,9);
}
