fn bits(x: f32) -> u32 { x.to_bits() }

fn main() {
    println!("cursor|1|0");
    println!("point|0|0|1|0");
    println!("geometry|{}|{}|{}|{}", bits(5.0), bits(0.0), bits(6.0), bits(12.0));
    println!("stops|0@{};1@{};2@{};3@{}", bits(0.0), bits(5.0), bits(9.0), bits(15.0));
    println!("range|1|0|{}|{}|{}|{}", bits(0.0), bits(15.0), bits(0.0), bits(12.0));
}
