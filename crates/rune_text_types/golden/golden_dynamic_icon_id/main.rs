use std::num::NonZeroU64;

#[derive(Clone, Copy, PartialEq, Eq)]
struct DynamicIconId { slot: u32, generation: NonZeroU64 }

impl DynamicIconId {
    fn from_raw(slot: u32, generation: u64) -> Option<Self> {
        NonZeroU64::new(generation).map(|generation| Self { slot, generation })
    }
    fn slot(self) -> u32 { self.slot }
    fn generation(self) -> u64 { self.generation.get() }
}

fn main() {
    for slot in [0u32, 7, u32::MAX] {
        for generation in [1u64, 2, u64::MAX] {
            let id = DynamicIconId::from_raw(slot, generation).unwrap();
            println!("{} {}", id.slot(), id.generation());
            let same = DynamicIconId::from_raw(slot, generation).unwrap();
            println!("{}", (id == same) as u8);
            let next_generation = if generation < u64::MAX { generation + 1 } else { generation - 1 };
            let other = DynamicIconId::from_raw(slot, next_generation).unwrap();
            println!("{}", (id == other) as u8);
        }
    }
    println!("{}", DynamicIconId::from_raw(9, 0).is_some() as u8);
}
