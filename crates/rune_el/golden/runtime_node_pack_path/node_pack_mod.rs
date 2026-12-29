// Stand-in for upstream runtime/node_pack/mod.rs (not ported here). Only the re-export that
// pool.rs and path.rs rely on is provided; the other items of mod.rs are not needed.
#[path = "path.rs"]
pub mod path;
#[path = "pool.rs"]
pub mod pool;
pub use self::path::NodePath;
