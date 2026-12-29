// Golden reference: runs upstream pins/lock.rs (check_lock and find_unused_patch_leaks) over the
// cases in cases.txt and prints one block per case. The Mojo port prints the same lines (see
// run.sh and tt_pins_lock_golden.mojo).
//
// Shims, both outside the code under test:
// - rune_core.rs (crate `rune_core`, passed with --extern) stands in for the rune-alloc sort.
// - `pins` holds the three helpers that upstream pins.rs owns (toml_err, rev_matches, norm_url),
//   copied verbatim, and `lock` is the upstream file itself (symlinked by run.sh).
#![allow(dead_code, unused_imports)]

mod pins {
    use std::collections::BTreeSet;
    use std::fmt;

    #[path = "lock.rs"]
    mod lock;

    /// `invalid <what> TOML: <err>`, built off the manifest and lockfile parse success paths.
    #[cold]
    #[inline(never)]
    fn toml_err(what: &str, err: &dyn fmt::Display) -> String {
        format!("invalid {what} TOML: {err}")
    }

    /// Whether manifest `rev` (full or abbreviated to at least 7 digits) names `commit`, ignoring
    /// hex case.
    fn rev_matches(rev: &str, commit: &str) -> bool {
        rev.eq_ignore_ascii_case(commit)
            || (rev.len() >= 7
                && commit
                    .get(..rev.len())
                    .is_some_and(|prefix| prefix.eq_ignore_ascii_case(rev)))
    }

    fn norm_url(url: &str) -> &str {
        let trimmed = url.trim().trim_end_matches('/');
        trimmed.strip_suffix(".git").unwrap_or(trimmed)
    }

    pub fn check(
        lock_text: &str,
        urls: &BTreeSet<String>,
        revs: &BTreeSet<String>,
        required: &BTreeSet<&str>,
        wasm: Option<&str>,
    ) -> Result<Vec<String>, String> {
        lock::check_lock(lock_text, urls, revs, required, wasm)
    }

    pub fn leaks(
        lock_text: &str,
        urls: &BTreeSet<String>,
        required: &BTreeSet<&str>,
    ) -> Result<Vec<(String, String, Vec<String>)>, String> {
        let found = lock::find_unused_patch_leaks(lock_text, urls, required)?;
        Ok(found
            .into_iter()
            .map(|l| (l.name, l.patch_version, l.registry_versions))
            .collect())
    }
}

mod driver;

fn main() {
    let path = std::env::args().nth(1).expect("cases file");
    driver::run(&path);
}
