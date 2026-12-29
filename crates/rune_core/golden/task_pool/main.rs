// Reference for golden/task_pool. Mirrors the policy section of upstream
// crates/rune-core/src/task/pool.rs (l.92-345) and pool_timer.rs (l.1-120).
// crate::time::Instant is replaced by a fake nanosecond Instant so the policy runs
// without the crate. Nothing here spawns a thread.

use std::collections::VecDeque;
use std::time::Duration;

const LINGER: Duration = Duration::from_secs(10);

#[derive(Clone, Copy, PartialEq, Eq, PartialOrd, Ord)]
struct Instant(u64);

impl Instant {
    fn checked_add(self, d: Duration) -> Option<Instant> {
        let ns = u64::try_from(d.as_nanos()).ok()?;
        self.0.checked_add(ns).map(Instant)
    }

    fn saturating_duration_since(self, earlier: Instant) -> Duration {
        Duration::from_nanos(self.0.saturating_sub(earlier.0))
    }
}

#[derive(Clone, Copy, PartialEq, Eq)]
enum KeepPolicy {
    Default { keep: usize },
    Explicit { keep: usize },
}

impl KeepPolicy {
    fn keep(self) -> usize {
        match self {
            Self::Default { keep } | Self::Explicit { keep } => keep,
        }
    }
}

#[derive(Clone, Copy, PartialEq, Eq)]
enum WorkerAction {
    Exit,
    Tidy,
    Wait(Option<Duration>),
}

fn worker_exit_due(
    threads: usize,
    keep_policy: KeepPolicy,
    last_active: Instant,
    linger: Duration,
    keep_idle_exit: Option<Duration>,
) -> Option<Instant> {
    if threads > keep_policy.keep() {
        last_active.checked_add(linger)
    } else {
        match keep_policy {
            KeepPolicy::Default { .. } => keep_idle_exit.and_then(|dur| last_active.checked_add(dur)),
            KeepPolicy::Explicit { .. } => None,
        }
    }
}

fn next_worker_action(
    exit_due: Option<Instant>,
    tidy_due: Option<Instant>,
    now: Instant,
) -> WorkerAction {
    if exit_due.is_some_and(|due| now >= due) {
        return WorkerAction::Exit;
    }
    if tidy_due.is_some_and(|due| now >= due) {
        return WorkerAction::Tidy;
    }
    let exit_wait = exit_due.map(|due| due.saturating_duration_since(now));
    let tidy_wait = tidy_due.map(|due| due.saturating_duration_since(now));
    let wait = match (exit_wait, tidy_wait) {
        (Some(a), Some(b)) => Some(a.min(b)),
        (Some(a), None) => Some(a),
        (None, Some(b)) => Some(b),
        (None, None) => None,
    };
    WorkerAction::Wait(wait)
}

struct QueuedJob {
    id: u64,
    job: i32,
}

struct State {
    jobs: VecDeque<QueuedJob>,
    next_job_id: u64,
    idle: usize,
    threads: usize,
    spawning: usize,
    spawn_waiters: usize,
    keep_policy: KeepPolicy,
}

impl State {
    fn enqueue(&mut self, job: i32) -> u64 {
        let id = self.next_job_id;
        self.next_job_id += 1;
        self.jobs.push_back(QueuedJob { id, job });
        id
    }

    fn release_spawning(&mut self) -> bool {
        self.spawning = self.spawning.saturating_sub(1);
        self.threads == 0 && self.spawning == 0 && self.spawn_waiters > 0
    }

    fn set_keep(&mut self, keep: usize) -> bool {
        let next = KeepPolicy::Explicit { keep };
        if self.keep_policy == next {
            return false;
        }
        self.keep_policy = next;
        self.idle > 0
    }
}

fn remove_job(jobs: &mut VecDeque<QueuedJob>, id: u64) -> Option<i32> {
    let idx = jobs.iter().rposition(|entry| entry.id == id)?;
    jobs.remove(idx).map(|entry| entry.job)
}

#[derive(Clone, Copy, PartialEq, Eq)]
enum TidyHook {
    Global,
}

impl TidyHook {
    fn is_set(self, has_idle: bool) -> bool {
        match self {
            Self::Global => has_idle,
        }
    }
}

#[derive(Clone, Copy, PartialEq, Eq)]
enum TimerThread {
    Stopped,
    Spawning(u64),
    SpawnExited(u64),
    Running(u64),
}

#[derive(Clone, Copy, PartialEq, Eq)]
enum TimerAction {
    Dispatch,
    Wait(Duration),
    Stop,
}

fn next_timer_action(
    next_due: Option<Instant>,
    now: Instant,
    linger_due: Option<Instant>,
) -> TimerAction {
    match next_due {
        Some(due) if now >= due => TimerAction::Dispatch,
        Some(due) => TimerAction::Wait(due.saturating_duration_since(now)),
        None => match linger_due {
            Some(due) if now >= due => TimerAction::Stop,
            Some(due) => TimerAction::Wait(due.saturating_duration_since(now)),
            None => TimerAction::Wait(LINGER),
        },
    }
}

struct DelayedJob {
    due: Instant,
    seq: u64,
    job: i32,
}

struct TimerState {
    pending: Vec<DelayedJob>,
    next_seq: u64,
    next_gen: u64,
    thread: TimerThread,
}

fn alloc_gen(t: &mut TimerState) -> u64 {
    let id = t.next_gen;
    t.next_gen = t.next_gen.wrapping_add(1);
    id
}

fn push_delayed(t: &mut TimerState, due: Instant, job: i32) {
    let seq = t.next_seq;
    t.next_seq = t.next_seq.wrapping_add(1);
    t.pending.push(DelayedJob { due, seq, job });
}

fn pop_earliest(t: &mut TimerState) -> Option<DelayedJob> {
    let idx = (0..t.pending.len()).min_by_key(|&i| (t.pending[i].due, t.pending[i].seq))?;
    Some(t.pending.remove(idx))
}

struct Rng(u64);

impl Rng {
    fn next_u64(&mut self) -> u64 {
        let mut x = self.0;
        x ^= x << 13;
        x ^= x >> 7;
        x ^= x << 17;
        self.0 = x;
        x
    }
}

fn opt_inst(o: Option<Instant>) -> String {
    match o {
        Some(i) => i.0.to_string(),
        None => "none".to_string(),
    }
}

fn opt_dur(o: Option<Duration>) -> String {
    match o {
        Some(d) => (d.as_nanos() as u64).to_string(),
        None => "none".to_string(),
    }
}

fn action_text(a: WorkerAction) -> String {
    match a {
        WorkerAction::Exit => "exit".to_string(),
        WorkerAction::Tidy => "tidy".to_string(),
        WorkerAction::Wait(w) => format!("wait:{}", opt_dur(w)),
    }
}

fn keep_text(p: KeepPolicy) -> String {
    match p {
        KeepPolicy::Default { keep } => format!("default:{keep}"),
        KeepPolicy::Explicit { keep } => format!("explicit:{keep}"),
    }
}

fn thread_text(t: TimerThread) -> String {
    match t {
        TimerThread::Stopped => "stopped".to_string(),
        TimerThread::Spawning(id) => format!("spawning:{id}"),
        TimerThread::SpawnExited(id) => format!("spawn_exited:{id}"),
        TimerThread::Running(id) => format!("running:{id}"),
    }
}

fn timer_action_text(a: TimerAction) -> String {
    match a {
        TimerAction::Dispatch => "dispatch".to_string(),
        TimerAction::Wait(d) => format!("wait:{}", d.as_nanos() as u64),
        TimerAction::Stop => "stop".to_string(),
    }
}

fn main() {
    let mut rng = Rng(0x9E37_79B9_7F4A_7C15);
    let year_ns: u64 = 1_000_000_000_000;
    for i in 0..1000 {
        let r = rng.next_u64();
        let threads = (r % 6) as usize;
        let keep = ((r >> 8) % 4) as usize;
        let explicit = (r >> 16) & 1 == 1;
        let kp = if explicit {
            KeepPolicy::Explicit { keep }
        } else {
            KeepPolicy::Default { keep }
        };
        let last = rng.next_u64() % year_ns;
        let linger = rng.next_u64() % 20_000_000_000;
        let r = rng.next_u64();
        let idle_exit = if r & 1 == 1 {
            Some(Duration::from_nanos((r >> 1) % 120_000_000_000))
        } else {
            None
        };
        let exit_due = worker_exit_due(
            threads,
            kp,
            Instant(last),
            Duration::from_nanos(linger),
            idle_exit,
        );
        let r = rng.next_u64();
        let tidy_due = if r & 1 == 1 {
            Some(Instant((r >> 1) % year_ns))
        } else {
            None
        };
        let now = rng.next_u64() % (year_ns + year_ns / 5);
        let action = next_worker_action(exit_due, tidy_due, Instant(now));
        println!(
            "w {i} threads={threads} keep={} exit_due={} tidy_due={} now={now} action={}",
            keep_text(kp),
            opt_inst(exit_due),
            opt_inst(tidy_due),
            action_text(action)
        );

        let mut st = State {
            jobs: VecDeque::new(),
            next_job_id: 0,
            idle: 0,
            threads: 0,
            spawning: 0,
            spawn_waiters: 0,
            keep_policy: kp,
        };
        st.threads = (rng.next_u64() % 4) as usize;
        st.spawning = (rng.next_u64() % 3) as usize;
        st.idle = (rng.next_u64() % 3) as usize;
        st.spawn_waiters = (rng.next_u64() % 2) as usize;
        let n_jobs = rng.next_u64() % 4;
        for _ in 0..n_jobs {
            let r = rng.next_u64();
            st.enqueue((r % 100) as i32);
        }
        let target = rng.next_u64() % (st.next_job_id + 2);
        let removed = remove_job(&mut st.jobs, target);
        let jobs_text: Vec<String> = st
            .jobs
            .iter()
            .map(|j| format!("{}:{}", j.id, j.job))
            .collect();
        println!(
            "s {i} threads={} spawning={} idle={} waiters={} jobs=[{}] removed={}",
            st.threads,
            st.spawning,
            st.idle,
            st.spawn_waiters,
            jobs_text.join(","),
            match removed {
                Some(v) => v.to_string(),
                None => "none".to_string(),
            }
        );
        let notify_release = st.release_spawning();
        let keep_req = (rng.next_u64() % 4) as usize;
        let notify_keep = st.set_keep(keep_req);
        println!(
            "k {i} spawning={} set_keep={} notify_release={} notify_keep={} keep={}",
            st.spawning,
            keep_req,
            notify_release as u8,
            notify_keep as u8,
            st.keep_policy.keep()
        );
        let _ = TidyHook::Global.is_set(st.idle > 0);

        let mut tm = TimerState {
            pending: Vec::new(),
            next_seq: 0,
            next_gen: rng.next_u64() % 1000,
            thread: TimerThread::Stopped,
        };
        let r = rng.next_u64();
        let tid = (r >> 2) % 7;
        tm.thread = match r % 4 {
            0 => TimerThread::Stopped,
            1 => TimerThread::Spawning(tid),
            2 => TimerThread::SpawnExited(tid),
            _ => TimerThread::Running(tid),
        };
        let n_timers = rng.next_u64() % 4;
        for _ in 0..n_timers {
            let due = rng.next_u64() % year_ns;
            let payload = (rng.next_u64() % 100) as i32;
            push_delayed(&mut tm, Instant(due), payload);
        }
        let r = rng.next_u64();
        let next_due = if r & 1 == 1 {
            Some(Instant((r >> 1) % year_ns))
        } else {
            None
        };
        let r = rng.next_u64();
        let linger_due = if r & 1 == 1 {
            Some(Instant((r >> 1) % year_ns))
        } else {
            None
        };
        let t_action = next_timer_action(next_due, Instant(now), linger_due);
        let gen_id = alloc_gen(&mut tm);
        let popped = match pop_earliest(&mut tm) {
            Some(j) => format!("{}:{}:{}", j.due.0, j.seq, j.job),
            None => "none".to_string(),
        };
        println!(
            "t {i} next_due={} linger_due={} action={} gen={gen_id} popped={popped} pending={} next_seq={} next_gen={} thread={}",
            opt_inst(next_due),
            opt_inst(linger_due),
            timer_action_text(t_action),
            tm.pending.len(),
            tm.next_seq,
            tm.next_gen,
            thread_text(tm.thread)
        );
    }
}
