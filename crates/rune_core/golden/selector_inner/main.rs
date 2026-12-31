// Reference for golden/selector_inner. Mirrors upstream crates/rune-core/src/selector/inner.rs
// (SelectorInner: EvalState transitions, run_recompute, commit_same, commit_new, validate_reads,
// eval_with and validated_rev) on keys-only reads. Tracked cells are modelled as
// (value, version) pairs with a single local epoch, which is how upstream counts writes on one
// thread. Dependency edges and cycle panics are not modelled (see the Mojo port's header).

type Compute = Box<dyn FnMut(&mut Tr) -> i64>;

struct Tr {
    cells: Vec<(i64, u64)>,
    local: u64,
    frames: Vec<Vec<usize>>,
}

impl Tr {
    fn epoch(&self) -> (u64, u64) {
        (self.local, 0)
    }
    fn bump(&mut self) {
        self.local += 1;
    }
    fn get(&mut self, i: usize) -> i64 {
        if let Some(f) = self.frames.last_mut() {
            f.push(i);
        }
        self.cells[i].0
    }
    fn set(&mut self, i: usize, v: i64) -> bool {
        if self.cells[i].0 == v {
            return false;
        }
        self.cells[i].0 = v;
        self.cells[i].1 += 1;
        self.bump();
        true
    }
    fn touch(&mut self, i: usize) {
        self.cells[i].1 += 1;
        self.bump();
    }
    fn begin(&mut self) {
        self.frames.push(Vec::new());
    }
    fn end(&mut self) -> Vec<(usize, u64)> {
        let mut ks = self.frames.pop().unwrap_or_default();
        ks.sort();
        ks.dedup();
        ks.iter().map(|&i| (i, self.cells[i].1)).collect()
    }
    fn keys_changed(&self, reads: &[(usize, u64)]) -> bool {
        reads.iter().any(|&(i, v)| self.cells[i].1 != v)
    }
}

struct Entry {
    key: u64,
    reads: Vec<(usize, u64)>,
    value: i64,
}

struct Sel {
    has_eq: bool,
    compute: Option<Compute>,
    dirty: bool,
    active: bool,
    entry: Option<Entry>,
    verified: (u64, u64),
    rev: u64,
    evals: u64,
    checks: u64,
    cutoffs: u64,
}

impl Sel {
    fn new(has_eq: bool, compute: Option<Compute>) -> Sel {
        Sel {
            has_eq,
            compute,
            dirty: false,
            active: false,
            entry: None,
            verified: (0, 0),
            rev: 0,
            evals: 0,
            checks: 0,
            cutoffs: 0,
        }
    }

    fn state(&self) -> &'static str {
        if self.active {
            "active"
        } else if self.entry.is_some() {
            "valid"
        } else {
            "empty"
        }
    }

    fn is_verified_at(&self, now: (u64, u64)) -> bool {
        !self.dirty && now.0 != 0 && self.verified == now
    }

    fn stamp(&mut self, start: (u64, u64), reads_ok: bool, tr: &Tr) {
        if !self.dirty && start.0 != 0 && tr.epoch() == start && reads_ok {
            self.verified = start;
        } else {
            self.verified = (0, 0);
        }
    }

    fn invalidate(&mut self, tr: &mut Tr) {
        self.dirty = true;
        self.verified = (0, 0);
        tr.bump();
    }

    fn clear(&mut self, tr: &mut Tr) {
        let had = self.entry.take().is_some();
        self.invalidate(tr);
        if had {
            self.rev += 1;
        }
    }

    fn validate_reads(&mut self, tr: &Tr, now: (u64, u64)) -> bool {
        self.checks += 1;
        let reads = self.entry.as_ref().map(|e| e.reads.clone()).unwrap_or_default();
        if !tr.keys_changed(&reads) {
            self.stamp(now, true, tr);
            true
        } else {
            false
        }
    }

    fn recompute(&mut self, tr: &mut Tr, key: u64, compute: &mut Compute, eq: bool) -> (i64, bool) {
        let had_prev = self.entry.is_some();
        let prev_key_changed = self.entry.as_ref().is_some_and(|p| p.key != key);
        let has_eq = eq && had_prev;
        self.dirty = false;
        if prev_key_changed {
            tr.bump();
        }
        let start = tr.epoch();
        tr.begin();
        let pending = compute(tr);
        self.evals += 1;
        let mut same = false;
        let mut before = None;
        if has_eq {
            before = Some(tr.epoch());
            same = self.entry.as_ref().is_some_and(|p| p.value == pending);
        }
        let reads = tr.end();
        if before.is_some_and(|b| tr.epoch() != b) {
            self.dirty = true;
        }
        self.active = false;
        if same && had_prev {
            let mut prev = self.entry.take().unwrap();
            let key_changed = prev.key != key;
            if key_changed {
                self.rev += 1;
            } else {
                self.cutoffs += 1;
            }
            self.stamp(start, true, tr);
            prev.key = key;
            prev.reads = reads;
            let v = prev.value;
            self.entry = Some(prev);
            return (v, key_changed);
        }
        self.rev += 1;
        self.stamp(start, true, tr);
        self.entry = Some(Entry { key, reads, value: pending });
        (pending, true)
    }

    fn eval_with(&mut self, tr: &mut Tr, key: u64, compute: &mut Compute, eq: bool) -> (i64, bool) {
        let now = tr.epoch();
        if !self.dirty {
            if let Some((k, reads, value)) = self.entry.as_ref().map(|e| (e.key, e.reads.clone(), e.value)) {
                if k == key {
                    if self.is_verified_at(now) {
                        return (value, false);
                    }
                    if !tr.keys_changed(&reads) {
                        self.checks += 1;
                        self.stamp(now, true, tr);
                        return (value, false);
                    }
                }
            }
        }
        self.active = true;
        if !self.dirty && self.entry.as_ref().is_some_and(|e| e.key == key) {
            if self.validate_reads(tr, now) {
                self.active = false;
                return (self.entry.as_ref().unwrap().value, false);
            }
        }
        self.recompute(tr, key, compute, eq)
    }

    fn read_computed(&mut self, tr: &mut Tr) -> (i64, bool) {
        let mut f = self.compute.take().expect("computed");
        let eq = self.has_eq;
        let out = self.eval_with(tr, 0, &mut f, eq);
        self.compute = Some(f);
        out
    }

    fn validated_rev(&mut self, tr: &mut Tr) -> Option<u64> {
        let now = tr.epoch();
        if self.is_verified_at(now) {
            return if self.entry.is_some() { Some(self.rev) } else { None };
        }
        self.entry.as_ref()?;
        if !self.dirty && self.validate_reads(tr, now) {
            return Some(self.rev);
        }
        if let Some(mut f) = self.compute.take() {
            let eq = self.has_eq;
            self.active = true;
            self.recompute(tr, 0, &mut f, eq);
            self.compute = Some(f);
            return Some(self.rev);
        }
        None
    }
}

fn tf(b: bool) -> &'static str {
    if b { "true" } else { "false" }
}

fn show(label: &str, s: &Sel, value: i64, changed: bool) {
    println!(
        "{label} value={value} changed={} evals={} checks={} cutoffs={} rev={} state={}",
        tf(changed),
        s.evals,
        s.checks,
        s.cutoffs,
        s.rev,
        s.state()
    );
}

fn show_pull(label: &str, pulled: Option<u64>) {
    match pulled {
        Some(r) => println!("{label} pull=Some({r})"),
        None => println!("{label} pull=None"),
    }
}

fn main() {
    let mut tr = Tr { cells: vec![(1, 0)], local: 1, frames: Vec::new() };
    let scale: Compute = Box::new(|t: &mut Tr| t.get(0) * 10);
    let konst: Compute = Box::new(|t: &mut Tr| {
        t.get(0);
        5
    });
    let half: Compute = Box::new(|t: &mut Tr| t.get(0) / 10 + 7);
    let konst2: Compute = Box::new(|t: &mut Tr| {
        t.get(0);
        5
    });
    let mut s1 = Sel::new(true, Some(scale));
    let mut s2 = Sel::new(true, Some(konst));
    let mut s3 = Sel::new(false, Some(konst2));
    let mut sa = Sel::new(true, None);
    let mut fa: Compute = half;

    show_pull("s1 start", s1.validated_rev(&mut tr));
    let (v, c) = s1.read_computed(&mut tr);
    show("s1 read1", &s1, v, c);
    let (v, c) = s1.read_computed(&mut tr);
    show("s1 read2", &s1, v, c);
    show_pull("s1 pull", s1.validated_rev(&mut tr));
    let b = tr.set(0, 2);
    println!("set a=2 bumped={}", tf(b));
    let (v, c) = s1.read_computed(&mut tr);
    show("s1 read3", &s1, v, c);
    let b = tr.set(0, 2);
    println!("set a=2 bumped={}", tf(b));
    let (v, c) = s1.read_computed(&mut tr);
    show("s1 read4", &s1, v, c);
    tr.touch(0);
    println!("touch a");
    let (v, c) = s2.read_computed(&mut tr);
    show("s2 read1", &s2, v, c);
    tr.touch(0);
    println!("touch a");
    let (v, c) = s2.read_computed(&mut tr);
    show("s2 read2", &s2, v, c);
    let (v, c) = s2.read_computed(&mut tr);
    show("s2 read3", &s2, v, c);
    s1.invalidate(&mut tr);
    println!("invalidate s1");
    show_pull("s1 pull2", s1.validated_rev(&mut tr));
    let (v, c) = s1.read_computed(&mut tr);
    show("s1 read5", &s1, v, c);
    let (v, c) = sa.eval_with(&mut tr, 1, &mut fa, true);
    show("sa key1", &sa, v, c);
    let (v, c) = sa.eval_with(&mut tr, 2, &mut fa, true);
    show("sa key2", &sa, v, c);
    let (v, c) = sa.eval_with(&mut tr, 2, &mut fa, true);
    show("sa key2 again", &sa, v, c);
    show_pull("sa pull", sa.validated_rev(&mut tr));
    tr.touch(0);
    println!("touch a");
    show_pull("sa pull2", sa.validated_rev(&mut tr));
    let (v, c) = sa.eval_with(&mut tr, 2, &mut fa, true);
    show("sa key2 third", &sa, v, c);
    s1.clear(&mut tr);
    println!("clear s1");
    show_pull("s1 pull3", s1.validated_rev(&mut tr));
    let (v, c) = s1.read_computed(&mut tr);
    show("s1 read6", &s1, v, c);
    let (v, c) = s3.read_computed(&mut tr);
    show("s3 read1", &s3, v, c);
    tr.touch(0);
    println!("touch a");
    let (v, c) = s3.read_computed(&mut tr);
    show("s3 read2", &s3, v, c);
}
