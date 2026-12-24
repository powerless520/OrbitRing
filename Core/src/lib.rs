//! Pure, allocation-free wheel decisions. Both native clients own their input and state.
//! No pointers, callbacks, window handles or strings are retained.
use std::f64::consts::{FRAC_1_SQRT_2, FRAC_PI_2, PI, TAU};

const HUB: f64 = 0.17;
const DWELL_MS: f64 = 250.0;
const FLICK_START_MS: f64 = 55.;
const FLICK_END_MS: f64 = 280.;
const BOUNDED: u32 = 1;
const SHIFTED: u32 = 2;

#[repr(C)]
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct OrbitState {
    pub open_at_ms: f64,
    pub root: i32,
    pub branch: i32,
    pub leaf: i32,
    pub rearm: i32,
}

impl OrbitState {
    fn clear(rearm: bool) -> Self {
        Self {
            open_at_ms: -1.,
            root: -1,
            branch: -1,
            leaf: -1,
            rearm: rearm as i32,
        }
    }
}

#[no_mangle]
pub extern "C" fn orbit_hub_ratio() -> f64 {
    HUB
}
#[no_mangle]
pub extern "C" fn orbit_dwell_ms() -> f64 {
    DWELL_MS
}
#[no_mangle]
pub extern "C" fn orbit_flick_start_ms() -> f64 {
    FLICK_START_MS
}
#[no_mangle]
pub extern "C" fn orbit_flick_end_ms() -> f64 {
    FLICK_END_MS
}

#[no_mangle]
pub extern "C" fn orbit_abi_version() -> u32 {
    1
}

#[no_mangle]
pub extern "C" fn orbit_bearing(index: i32, count: i32, child: i32, children: i32) -> f64 {
    if !(0..count).contains(&index) {
        return 0.;
    }
    let parent = index as f64 * TAU / count as f64 - FRAC_PI_2;
    if (0..children).contains(&child) {
        parent + child as f64 * TAU / children as f64
    } else {
        parent
    }
}

// The previous sector wins only inside the 4-point / 3-degree hysteresis band.
#[inline]
fn direction(dx: f64, dy: f64, count: i32, previous: i32, radius: f64) -> i32 {
    // Fold the wheel at its vertical axis and compare the Y projection with the
    // bisectors cos((2k+1) * pi / count). A 4-point arc projects to at most
    // 4 points on either axis, so only that narrow band needs the exact angle.
    let edges: &[f64] = match count {
        3 => &[0.5],
        4 => &[FRAC_1_SQRT_2, -FRAC_1_SQRT_2],
        5 => &[0.8090169943749475, -0.30901699437494734],
        6 => &[0.8660254037844387, 0., -0.8660254037844387],
        7 => &[0.9009688679024191, 0.22252093395631445, -0.6234898018587335],
        8 => &[
            0.9238795325112867,
            0.38268343236508984,
            -0.38268343236508984,
            -0.9238795325112867,
        ],
        _ => return -1,
    };
    // Odd-sized wheels have a bisector pointing straight down.
    if count % 2 == 1 && dy > 0. && dx.abs() <= 4. {
        return exact_direction(dx, dy, count, previous, radius);
    }
    let mut sector = 0;
    for &edge in edges {
        let separation = dy + edge * radius;
        if separation.abs() <= 4. {
            return exact_direction(dx, dy, count, previous, radius);
        }
        if separation < 0. {
            break;
        }
        sector += 1;
    }
    if dx < 0. && sector > 0 {
        count - sector
    } else {
        sector
    }
}

fn exact_direction(dx: f64, dy: f64, count: i32, previous: i32, radius: f64) -> i32 {
    let turns = (dy.atan2(dx) + FRAC_PI_2) / TAU;
    let rounded = (turns * count as f64 + 0.5).floor() as i32;
    let next = if rounded < 0 {
        rounded + count
    } else if rounded >= count {
        0
    } else {
        rounded
    };
    if previous == next || !(0..count).contains(&previous) {
        return next;
    }
    let delta = (turns - turns.floor() - previous as f64 / count as f64).abs();
    let limit = PI / count as f64 + (PI / 60.).min(4. / radius);
    if delta.min(1. - delta) * TAU < limit {
        previous
    } else {
        next
    }
}

#[no_mangle]
pub extern "C" fn orbit_direction(dx: f64, dy: f64, count: i32, previous: i32) -> i32 {
    if !(3..=8).contains(&count) || !dx.is_finite() || !dy.is_finite() {
        return -1;
    }
    direction(dx, dy, count, previous, (dx * dx + dy * dy).sqrt())
}

#[no_mangle]
pub extern "C" fn orbit_flick(elapsed_ms: f64, dx: f64, dy: f64, diameter: f64, room: i32) -> i32 {
    let threshold = (diameter * 0.28).max(80.);
    (room != 0
        && diameter.is_finite()
        && diameter > 0.
        && dx.is_finite()
        && dy.is_finite()
        && (FLICK_START_MS..=FLICK_END_MS).contains(&elapsed_ms)
        && dx * dx + dy * dy >= threshold * threshold) as i32
}

// Native windows reserve different space for shadows and screen insets.
#[no_mangle]
pub extern "C" fn orbit_fit(
    diameter: f64,
    factor: f64,
    shortest_side: f64,
    clearance: f64,
    reserved: f64,
    padding: f64,
) -> f64 {
    let normal = diameter.min(((shortest_side - reserved) / factor).max(1.));
    let margin = normal * factor / 2. + padding;
    let blend = (1. - clearance / margin).clamp(0., 1.);
    normal.min((normal * (1. - 0.18 * blend)).max(240.))
}

#[inline]
fn children(groups: u32, index: i32) -> i32 {
    ((groups >> (index * 4)) & 15) as i32
}

#[no_mangle]
pub extern "C" fn orbit_track(
    mut state: OrbitState,
    groups: u32,
    count: i32,
    dx: f64,
    dy: f64,
    diameter: f64,
    travel: f64,
    now_ms: f64,
    bounds: u32,
) -> OrbitState {
    if !(3..=8).contains(&count)
        || !dx.is_finite()
        || !dy.is_finite()
        || !diameter.is_finite()
        || diameter <= 0.
        || !travel.is_finite()
        || !now_ms.is_finite()
    {
        return OrbitState::clear(false);
    }
    let radius = (dx * dx + dy * dy).sqrt();
    let hub = diameter * HUB;
    let rearm = state.rearm != 0 || (radius <= hub && state.root >= 0);
    let shifted = bounds & SHIFTED != 0;
    let limit = if state.branch < 0 { 0.50 } else { 0.79 };
    if travel < (if shifted { 28. } else { 10. })
        || radius <= hub + (if rearm { 4. } else { 0. })
        || ((bounds & BOUNDED != 0 || shifted) && radius > diameter * limit)
    {
        return OrbitState::clear(rearm);
    }
    state.rearm = 0;
    if state.branch >= 0 && radius >= diameter * 0.49 {
        if state.branch != state.root || state.branch >= count {
            return OrbitState::clear(false);
        }
        let n = children(groups, state.branch);
        if !(3..=8).contains(&n) {
            return OrbitState::clear(false);
        }
        state.leaf = if radius < diameter * 0.51 {
            -1
        } else if state.branch == 0 {
            direction(dx, dy, n, state.leaf, radius)
        } else {
            let (s, c) = (state.branch as f64 * TAU / count as f64).sin_cos();
            direction(dx * c + dy * s, dy * c - dx * s, n, state.leaf, radius)
        };
        return state;
    }
    let next = direction(dx, dy, count, state.root, radius);
    let n = children(groups, next);
    if n != 0 && (!(3..=8).contains(&n) || radius > diameter / 2.) {
        return OrbitState::clear(false);
    }
    if next != state.root {
        state = OrbitState::clear(false);
        state.root = next;
        if n > 0 {
            state.open_at_ms = now_ms + DWELL_MS;
        }
    } else {
        state.leaf = -1;
        if n > 0 && state.open_at_ms >= 0. && now_ms >= state.open_at_ms {
            state.branch = next;
            state.open_at_ms = -1.;
        }
    }
    state
}

// Blittable ref on .NET avoids passing and returning two copies of the whole state.
#[no_mangle]
pub extern "C" fn orbit_update(
    state: Option<&mut OrbitState>,
    groups: u32,
    count: i32,
    dx: f64,
    dy: f64,
    diameter: f64,
    travel: f64,
    now_ms: f64,
    bounds: u32,
) {
    if let Some(s) = state {
        *s = orbit_track(*s, groups, count, dx, dy, diameter, travel, now_ms, bounds);
    }
}

#[cfg(test)]
mod tests;
