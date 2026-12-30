#[derive(Clone, Copy)]
struct Candidate {
    #[allow(dead_code)]
    at: usize,
    no_break: f32,
    if_break: f32,
    penalty: f32,
}

const MAX_LINES: usize = 4;
const OVERFULL: f32 = 1e12;
const LAST_LINE_PENALTY: f32 = 4.0;

fn optimal(
    cands: &[Candidate],
    fit: f32,
    first_indent: f32,
    cont_indent: f32,
    line_penalty: f32,
    expected_lines: usize,
    scores: &mut Vec<(f32, usize, usize)>,
) -> Option<[usize; MAX_LINES]> {
    scores.clear();
    scores.push((0.0, 0, 0));
    if cands.len() < 2 || expected_lines < 1 || expected_lines > MAX_LINES {
        return None;
    }
    let mut active = 1;
    let cont_fit = fit - cont_indent;
    for end in 1..cands.len() {
        let last = end == cands.len() - 1;
        let (mut best, mut best_prev, mut best_hope) = (f32::MAX, 0, 0.0f32);
        let delta = (fit - first_indent) - cands[end].if_break;
        let (width_score, extra) = if delta < 0.0 {
            (OVERFULL, 0.0)
        } else if last {
            (0.0, LAST_LINE_PENALTY * cands[0].penalty)
        } else {
            (delta * delta, 0.0)
        };
        let score = scores[0].0 + width_score + extra;
        if score <= best {
            best = score;
            best_prev = 0;
        }
        let start_edge = cands[end].if_break - cont_fit;
        let mut start = active;
        while start < end {
            let cur = start;
            start += 1;
            let start_score = scores[cur].0;
            if start_score + best_hope >= best {
                continue;
            }
            let delta = cands[cur].no_break - start_edge;
            let (width_score, extra) = if delta < 0.0 {
                active = cur + 1;
                (OVERFULL, 0.0)
            } else if last {
                (0.0, LAST_LINE_PENALTY * cands[cur].penalty)
            } else {
                best_hope = delta * delta;
                (delta * delta, 0.0)
            };
            let score = start_score + width_score + extra;
            if score <= best {
                best = score;
                best_prev = cur;
            }
        }
        scores.push((
            best + cands[end].penalty + line_penalty,
            best_prev,
            scores[best_prev].2 + 1,
        ));
    }
    let count = scores[cands.len() - 1].2;
    if count != expected_lines || count > MAX_LINES {
        return None;
    }
    let mut out = [0; MAX_LINES];
    let mut k = count;
    let mut i = cands.len() - 1;
    while i > 0 {
        k -= 1;
        out[k] = i;
        i = scores[i].1;
    }
    Some(out)
}

fn main() {
    for case in 0..1200usize {
        let n = 5 + case % 5;
        let cands: Vec<Candidate> = (0..n)
            .map(|i| {
                let base = i * 25 + (case * 7 + i * 3) % 9;
                Candidate {
                    at: i * 4,
                    no_break: base as f32,
                    if_break: (base as i32 - ((case + i * 5) % 12) as i32) as f32,
                    penalty: ((case + i * 3) % 5) as f32,
                }
            })
            .collect();
        let fit = (70 + case % 41) as f32;
        let first_indent = (case % 13) as f32;
        let cont_indent = ((case * 7) % 14) as f32;
        let line_penalty = (case % 3) as f32;
        let expected = 1 + case % MAX_LINES;
        let mut scores = Vec::new();
        let chosen = optimal(
            &cands,
            fit,
            first_indent,
            cont_indent,
            line_penalty,
            expected,
            &mut scores,
        );
        let path = chosen.map_or_else(
            || "none".to_string(),
            |indices| {
                indices[..expected]
                    .iter()
                    .map(usize::to_string)
                    .collect::<Vec<_>>()
                    .join(",")
            },
        );
        let score_text = scores
            .iter()
            .map(|(score, prev, count)| format!("{}:{}:{}", score.to_bits(), prev, count))
            .collect::<Vec<_>>()
            .join(";");
        println!("{}|{}|{}", case, path, score_text);
    }

    let tags = ["", "fr", "ZH_hant", "en-US", "bad--tag", "  de  "];
    for i in 0..24usize {
        let align = i % 6;
        let direction = i % 3;
        let flow = match i % 3 {
            0 => None,
            1 => Some(0usize),
            _ => Some(1usize),
        };
        let byte_order = i % 5 == 0;
        let resolved = if byte_order {
            3
        } else if let Some(flow) = flow {
            1 + flow
        } else {
            let _ = direction;
            0
        };
        let line_height = i % 4;
        let tabs = (i * 7) % 255 + 1;
        let language = match i % tags.len() {
            0 | 4 => "-",
            1 => "fr",
            2 => "zh-Hant",
            3 => "en-US",
            _ => "de",
        };
        println!(
            "options|{}|{}|{}|{}|{}|{}|{}|{}",
            i,
            align,
            i % 2,
            resolved,
            line_height,
            tabs,
            language,
            if i % 2 == 0 { "cached" } else { "secret" },
        );
    }

    let text = "alpha bravo charlie delta echo foxtrot golf x";
    let mut clusters = Vec::new();
    let mut x = 0.0f32;
    for (at, byte) in text.bytes().enumerate() {
        let advance = if byte == b' ' { 2.0 } else { 5.0 };
        clusters.push((at, x, advance, byte == b' '));
        x += advance;
    }
    let end_before = |end: usize| {
        clusters[..end]
            .iter()
            .rev()
            .find(|cluster| !cluster.3)
            .map_or(0.0, |cluster| cluster.1 + cluster.2)
    };
    let mut cands = vec![Candidate { at: 0, no_break: 0.0, if_break: 0.0, penalty: 0.0 }];
    for at in [6usize, 12, 20, 26, 31, 39, 44] {
        let i = clusters.partition_point(|cluster| cluster.0 < at);
        if i < clusters.len() && clusters[i].0 == at {
            cands.push(Candidate {
                at,
                no_break: clusters[i].1,
                if_break: end_before(i),
                penalty: 0.0,
            });
        }
    }
    let end_x = end_before(clusters.len());
    cands.push(Candidate { at: text.len(), no_break: end_x, if_break: end_x, penalty: 0.0 });
    let orphan = cands.len() - 2;
    cands[orphan].penalty += 10_000.0;
    let mut scores = Vec::new();
    let chosen = optimal(&cands, 80.0 + 1.0 / 64.0, 0.0, 0.0, 80.0 * 14.0 * 4.0, 4, &mut scores)
        .expect("four-line parity fixture");
    let mut rooms = Vec::new();
    let mut from = 0;
    for k in 0..3 {
        let b = chosen[k];
        rooms.push((k, (cands[b].if_break - cands[from].no_break) + 0.5));
        from = b;
    }
    let room_text = rooms
        .iter()
        .map(|(line, room)| format!("0:{line}:{room:.1}"))
        .collect::<Vec<_>>()
        .join(";");
    println!("caps|{room_text}");
}
