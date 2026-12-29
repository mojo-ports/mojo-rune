use std::collections::VecDeque;

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
enum ReplyState {
    Pending,
    Ready,
    Closed,
}

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
enum ReplyError {
    Disconnected,
}

fn main() {
    let mut queue = VecDeque::new();
    let mut closed = false;
    let first = if closed { Err(1) } else { queue.push_back(1); Ok(()) };
    let second = if closed { Err(2) } else { queue.push_back(2); Ok(()) };
    println!("queue accepted={}{} pending={}", first.is_ok() as u8, second.is_ok() as u8, queue.len());
    closed = true;
    let rejected = if closed { Err(3) } else { queue.push_back(3); Ok(()) };
    let next1 = queue.pop_front().unwrap_or(-1);
    let next2 = queue.pop_front().unwrap_or(-1);
    println!("queue rejected={} next={next1} next={next2} drained={}", rejected.unwrap_err(), queue.is_empty() as u8);

    let mut wakes = 0;
    let mut state = ReplyState::Pending;
    let mut value: Option<Result<i32, ReplyError>> = None;
    println!("reply initial={state:?} wakes={wakes}");
    if state == ReplyState::Pending {
        state = ReplyState::Ready;
        value = Some(Ok(42));
        wakes += 1;
    }
    println!("reply delivered={state:?} wakes={wakes} value={}", value.as_ref().unwrap().as_ref().unwrap());
    state = ReplyState::Closed;
    value = None;
    println!("reply taken={state:?} wakes={wakes} empty={}", value.is_none() as u8);

    let blocked_state = ReplyState::Ready;
    let mut blocked_submitted = false;
    let mut blocked_wakes = 0;
    let blocked_error = ReplyError::Disconnected;
    if blocked_submitted && blocked_state == ReplyState::Ready {
        blocked_wakes += 1;
    }
    println!("reply disconnect-before-submit={blocked_state:?} wakes={blocked_wakes}");
    blocked_submitted = true;
    if blocked_submitted && blocked_state == ReplyState::Ready && blocked_wakes == 0 {
        blocked_wakes += 1;
    }
    println!("reply disconnect-submitted={blocked_state:?} wakes={blocked_wakes} error={:?}", blocked_error);

    let mut fast_state = ReplyState::Pending;
    let mut fast_wakes = 0;
    if fast_state == ReplyState::Pending {
        fast_state = ReplyState::Ready;
        fast_wakes += 1;
    }
    let fast_submitted = true;
    if fast_submitted && fast_state == ReplyState::Ready && fast_wakes == 0 {
        fast_wakes += 1;
    }
    println!("reply fast-before-submit={fast_state:?} wakes={fast_wakes}");
}
