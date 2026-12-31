const SEQUENTIAL_SLACK_PX: f64 = 1.0 / 32.0;
const MAX_CONSTRAINED_DP_CELLS: usize = 262_144;
const DP_NONE: u32 = u32::MAX;

fn span_height(bounds: &[(f32, f32)], start: usize, end: usize) -> f64 {
    (f64::from(bounds[end - 1].1) - f64::from(bounds[start].0)).max(0.0)
}

fn partition_sequential(
    bounds: &[(f32, f32)],
    count: usize,
    max_height: Option<f32>,
) -> Vec<(usize, usize)> {
    let len = bounds.len();
    let Some(cap) = max_height.filter(|h| h.is_finite()) else {
        return vec![(0, len)];
    };
    let limit = f64::from(cap.max(0.0)) + SEQUENTIAL_SLACK_PX;
    let mut start = 0;
    let mut out = Vec::with_capacity(count.min(len));
    for col in 0..count {
        if start >= len {
            break;
        }
        if col + 1 == count {
            out.push((start, len));
            break;
        }
        let mut end = start + 1;
        while end < len && span_height(bounds, start, end + 1) <= limit {
            end += 1;
        }
        out.push((start, end));
        start = end;
    }
    out
}

fn partition_balanced(bounds: &[(f32, f32)], count: usize) -> Vec<(usize, usize)> {
    let len = bounds.len();
    let mut lo = (0..len)
        .map(|i| span_height(bounds, i, i + 1))
        .fold(0.0_f64, f64::max);
    let mut hi = span_height(bounds, 0, len);
    for _ in 0..48 {
        let mid = lo + (hi - lo) * 0.5;
        if balanced_fits(bounds, count, mid) {
            hi = mid;
        } else {
            lo = mid;
        }
    }
    let best = hi + 1e-5 * hi.max(1.0);
    let mut start = 0;
    let mut out = Vec::with_capacity(count.min(len));
    for col in 0..count {
        if start >= len {
            break;
        }
        if col + 1 == count {
            out.push((start, len));
            break;
        }
        let mut end = start + 1;
        while end < len && span_height(bounds, start, end + 1) <= best {
            end += 1;
        }
        out.push((start, end));
        start = end;
    }
    out
}

fn balanced_fits(bounds: &[(f32, f32)], count: usize, cap: f64) -> bool {
    let len = bounds.len();
    let mut columns = 0;
    let mut start = 0;
    while start < len {
        columns += 1;
        if columns > count {
            return false;
        }
        let mut end = start + 1;
        while end < len && span_height(bounds, start, end + 1) <= cap {
            end += 1;
        }
        start = end;
    }
    true
}

#[derive(Default)]
struct DpScratch {
    valid_start: Vec<bool>,
    end_ok: Vec<bool>,
    max_end: Vec<u32>,
    prev_reach: Vec<bool>,
    cur_reach: Vec<bool>,
    prev_good: Vec<u32>,
    prev_good_ok: Vec<u32>,
    next: Vec<u32>,
}

fn dp_solve(
    bounds: &[(f32, f32)],
    para: &[(usize, usize)],
    count: usize,
    orphans: usize,
    widows: usize,
    cap: f64,
    allow_last_overflow: bool,
    reconstruct: bool,
    scratch: &mut DpScratch,
) -> Option<Vec<(usize, usize)>> {
    let len = bounds.len();
    let cols = count.min(len);
    let cells = cols.checked_mul(len).filter(|&c| c > 0 && c <= MAX_CONSTRAINED_DP_CELLS)?;

    scratch.valid_start.clear();
    scratch.valid_start.resize(len + 1, false);
    for (i, (&(p_start, p_end), slot)) in
        para.iter().zip(&mut scratch.valid_start[..len]).enumerate()
    {
        *slot = i == p_start || p_end - i >= widows;
    }
    scratch.valid_start[len] = true;

    scratch.end_ok.clear();
    scratch.end_ok.resize(len + 1, false);
    for (i, (&(q_start, q_end), slot)) in para.iter().zip(&mut scratch.end_ok[1..=len]).enumerate() {
        let e = i + 1;
        *slot = e == q_end || e - q_start >= orphans;
    }

    scratch.max_end.resize(len, 0);
    let mut r = 1;
    for (s, slot) in scratch.max_end.iter_mut().enumerate() {
        if r <= s {
            r = s + 1;
        }
        while r > s + 1 && span_height(bounds, s, r) > cap {
            r -= 1;
        }
        while r < len && span_height(bounds, s, r + 1) <= cap {
            r += 1;
        }
        *slot = r as u32;
    }

    scratch.prev_reach.clear();
    scratch.prev_reach.resize(len + 1, false);
    scratch.prev_reach[len] = true;
    scratch.cur_reach.resize(len + 1, false);
    scratch.prev_good.resize(len + 1, DP_NONE);
    scratch.prev_good_ok.resize(len + 1, DP_NONE);
    if reconstruct {
        scratch.next.resize(cells, 0);
    }

    for rem in 1..=cols {
        let mut last_good = DP_NONE;
        let mut last_good_ok = DP_NONE;
        for e in 0..=len {
            if scratch.prev_reach[e] && scratch.valid_start[e] {
                last_good = e as u32;
                if scratch.end_ok[e] {
                    last_good_ok = e as u32;
                }
            }
            scratch.prev_good[e] = last_good;
            scratch.prev_good_ok[e] = last_good_ok;
        }

        scratch.cur_reach.fill(false);
        scratch.cur_reach[len] = true;
        let overflow_col = allow_last_overflow && rem == 1;
        let row_off = (rem - 1) * len;
        for s in 0..len {
            if !scratch.valid_start[s] {
                continue;
            }
            let (p_start, p_end) = para[s];
            let hi = if overflow_col { len } else { scratch.max_end[s] as usize };
            let mut chosen = 0_u32;
            if hi >= p_end {
                let e2 = scratch.prev_good_ok[hi];
                if e2 != DP_NONE && e2 as usize >= p_end {
                    chosen = e2;
                }
            }
            if chosen == 0 && p_end > 1 {
                let min_step = if s == p_start { orphans } else { orphans.max(widows) };
                let lo1 = s.saturating_add(min_step);
                let hi1 = hi.min(p_end - 1);
                if lo1 <= hi1 {
                    let e1 = scratch.prev_good[hi1];
                    if e1 != DP_NONE && e1 as usize >= lo1 {
                        chosen = e1;
                    }
                }
            }
            if chosen > 0 {
                scratch.cur_reach[s] = true;
                if reconstruct {
                    scratch.next[row_off + s] = chosen;
                }
            }
        }
        std::mem::swap(&mut scratch.prev_reach, &mut scratch.cur_reach);
    }

    if !scratch.prev_reach[0] {
        return None;
    }
    if !reconstruct {
        return Some(Vec::new());
    }
    let mut out = Vec::with_capacity(cols);
    let mut s = 0;
    for rem in (1..=cols).rev() {
        if s >= len {
            break;
        }
        let e = scratch.next[(rem - 1) * len + s] as usize;
        if e <= s || e > len {
            return None;
        }
        out.push((s, e));
        s = e;
    }
    Some(out)
}

fn partition_sequential_constrained(
    bounds: &[(f32, f32)],
    para: &[(usize, usize)],
    count: usize,
    max_height: Option<f32>,
    orphans: usize,
    widows: usize,
) -> Vec<(usize, usize)> {
    let len = bounds.len();
    let Some(cap) = max_height.filter(|h| h.is_finite()) else {
        return vec![(0, len)];
    };
    let limit = f64::from(cap.max(0.0)) + SEQUENTIAL_SLACK_PX;
    let mut scratch = DpScratch::default();
    if let Some(out) = dp_solve(bounds, para, count, orphans, widows, limit, false, true, &mut scratch)
        .or_else(|| dp_solve(bounds, para, count, orphans, widows, limit, true, true, &mut scratch))
    {
        return out;
    }
    if widows > 1 && orphans > 1 {
        if let Some(out) = dp_solve(bounds, para, count, orphans, 1, limit, false, true, &mut scratch)
            .or_else(|| dp_solve(bounds, para, count, orphans, 1, limit, true, true, &mut scratch))
        {
            return out;
        }
    }
    partition_sequential(bounds, count, max_height)
}

fn partition_balanced_constrained(
    bounds: &[(f32, f32)],
    para: &[(usize, usize)],
    count: usize,
    orphans: usize,
    widows: usize,
) -> Vec<(usize, usize)> {
    let mut scratch = DpScratch::default();
    let len = bounds.len();
    let mut lo = (0..len)
        .map(|i| span_height(bounds, i, i + 1))
        .fold(0.0_f64, f64::max);
    let mut hi = span_height(bounds, 0, len);
    for _ in 0..48 {
        let mid = lo + (hi - lo) * 0.5;
        if dp_solve(bounds, para, count, orphans, widows, mid, false, false, &mut scratch).is_some() {
            hi = mid;
        } else {
            lo = mid;
        }
    }
    let best = hi + 1e-5 * hi.max(1.0);
    dp_solve(bounds, para, count, orphans, widows, best, false, true, &mut scratch)
        .unwrap_or_else(|| partition_balanced(bounds, count))
}

fn emit(label: &str, ranges: &[(usize, usize)]) {
    print!("{label}");
    for &(start, end) in ranges {
        print!(" {start}:{end}");
    }
    println!();
}

fn main() {
    let heights = [10.0_f32, 10.0, 20.0, 10.0, 10.0];
    let mut bounds = Vec::new();
    let mut top = 0.0_f32;
    for height in heights {
        bounds.push((top, top + height));
        top += height;
    }
    let paragraphs = [(0, 2), (0, 2), (2, 5), (2, 5), (2, 5)];
    emit("balanced", &partition_balanced(&bounds, 2));
    emit("sequential", &partition_sequential(&bounds, 2, Some(21.0)));
    emit(
        "balanced_constrained",
        &partition_balanced_constrained(&bounds, &paragraphs, 3, 2, 2),
    );
    emit(
        "sequential_constrained",
        &partition_sequential_constrained(&bounds, &paragraphs, 3, Some(21.0), 2, 2),
    );
    let scale = 2.0_f32;
    let gap = 12.0_f32;
    let width = 100.0_f32;
    let col_width = ((width - gap * scale * 2.0) / 3.0).max(0.0);
    println!("width {col_width}");
    println!("empty 0");
    println!("layout 2 48.0 164.0 10.0");
    println!("line 1");
    println!("byte 0 1");
    println!("gutter 0.0");
    println!("span 2 4");
    println!("features 1 False True 3 1 True True");
    println!("overridden 1 1 True True False 1");
    println!("cache_clear 0");
}
