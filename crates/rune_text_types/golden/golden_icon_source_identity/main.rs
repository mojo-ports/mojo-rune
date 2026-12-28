#[derive(Clone, Copy)]
enum IconSourceIdentity { Static(usize), Dynamic(u64) }

impl IconSourceIdentity {
    fn same_identity(self, other: Self) -> bool {
        match (self, other) {
            (Self::Static(a), Self::Static(b)) => a == b,
            (Self::Dynamic(a), Self::Dynamic(b)) => a == b,
            _ => false,
        }
    }
}

fn main() {
    let sources = [
        IconSourceIdentity::Static(4),
        IconSourceIdentity::Static(4),
        IconSourceIdentity::Static(5),
        IconSourceIdentity::Dynamic(8),
        IconSourceIdentity::Dynamic(8),
        IconSourceIdentity::Dynamic(9),
    ];
    for (i, left) in sources.iter().enumerate() {
        for (j, right) in sources.iter().enumerate() {
            println!("{i} {j} {}", left.same_identity(*right) as u8);
        }
    }
}
