enum DynamicIconError {
    InvalidSvg(String),
    ExceedsByteBudget { bytes: usize, max_bytes: usize },
    ZeroCapacity,
}

impl std::fmt::Display for DynamicIconError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            Self::InvalidSvg(diag) => write!(f, "invalid icon SVG: {diag}"),
            Self::ExceedsByteBudget { bytes, max_bytes } =>
                write!(f, "dynamic icon size {bytes} bytes exceeds cache budget {max_bytes} bytes"),
            Self::ZeroCapacity => f.write_str("dynamic icon cache capacity is zero"),
        }
    }
}

fn main() {
    println!("{}", DynamicIconError::InvalidSvg("bad viewBox".into()));
    println!("{}", DynamicIconError::ExceedsByteBudget { bytes: 4097, max_bytes: 4096 });
    println!("{}", DynamicIconError::ZeroCapacity);
}
