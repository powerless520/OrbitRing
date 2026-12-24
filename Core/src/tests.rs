use super::*;

fn sample(s: OrbitState, dx: f64, dy: f64, ms: f64) -> OrbitState {
    orbit_track(s, 4, 5, dx, dy, 320., dx.hypot(dy), ms, 0)
}

#[test]
fn abi_and_defaults() {
    assert_eq!(std::mem::size_of::<OrbitState>(), 24);
    assert_eq!(orbit_abi_version(), 1);
    assert_eq!(orbit_hub_ratio(), 0.17);
    assert_eq!(orbit_dwell_ms(), 250.);
}

#[test]
fn all_boundaries_filter_jitter_and_allow_deliberate_switches() {
    for n in 3..=8 {
        for i in 0..n {
            for sign in [-1, 1] {
                let edge = orbit_bearing(i, n, -1, 0) + sign as f64 * PI / n as f64;
                let at = |d: f64| {
                    let (sin, cos) = (edge + sign as f64 * d / 120.).sin_cos();
                    orbit_direction(cos * 120., sin * 120., n, i)
                };
                for offset in [-3., -2., -1., 1., 2., 3.] {
                    assert_eq!(at(offset), i);
                }
                assert_eq!(at(6.), (i + sign).rem_euclid(n));
            }
        }
    }
}

#[test]
fn submenu_dwell_and_hub_reset() {
    let s = sample(OrbitState::clear(false), 0., -105., 1.);
    assert_eq!(s.open_at_ms, 251.);
    assert_eq!(sample(s, 0., -100., 250.).branch, -1);
    let opened = sample(s, 0., -100., 251.);
    assert_eq!(opened.branch, 0);
    assert_eq!(sample(opened, 160., 0., 255.).leaf, -1);
    assert_eq!(sample(opened, 190., 0., 260.).leaf, 1);
    let cancelled = sample(opened, 0., 0., 265.);
    assert_eq!(cancelled, OrbitState::clear(true));
    assert_eq!(sample(cancelled, 0., -56., 270.).root, -1);
    assert_eq!(sample(cancelled, 0., -60., 280.).open_at_ms, 530.);
}

#[test]
fn guarded_inputs_and_flick_timing() {
    for t in [55., 280.] {
        assert_eq!(orbit_flick(t, 0., 100., 330., 1), 1);
    }
    for t in [54., 281.] {
        assert_eq!(orbit_flick(t, 100., 0., 330., 1), 0);
    }
    assert_eq!(orbit_flick(100., 100., 0., 330., 0), 0);
    assert_eq!(orbit_direction(f64::NAN, 0., 5, -1), -1);
    assert_eq!(orbit_direction(1., 0., 0, -1), -1);
    let zero = OrbitState::clear(false);
    assert_eq!(
        orbit_track(zero, 0, 5, 100., 0., 320., 24., 10., SHIFTED),
        zero
    );
    assert_eq!(
        orbit_track(zero, 0, 5, 185., 0., 320., 140., 10., BOUNDED),
        zero
    );
    assert_eq!(orbit_track(zero, 0, 9, 100., 0., 320., 100., 10., 0), zero);
    assert_eq!(
        sample(
            OrbitState {
                branch: 100,
                ..zero
            },
            201.,
            0.,
            10.
        ),
        zero
    );
    assert_eq!(sample(zero, f64::INFINITY, 0., 10.), zero);
}

#[test]
fn replay_matches_253() {
    let mut state = OrbitState::clear(false);
    let mut digest = 0u32;
    for row in include_str!("../../Benchmarks/trace.csv").lines().skip(1) {
        let mut nums = row.split(',').map(|s| s.parse::<f64>().unwrap());
        let (ms, x, y) = (
            nums.next().unwrap(),
            nums.next().unwrap(),
            nums.next().unwrap(),
        );
        state = sample(state, x, y, ms);
        let code = 100 * (state.root + 1) + 10 * (state.branch + 1) + state.leaf + 1;
        digest = digest.wrapping_mul(31).wrapping_add(code as u32);
    }
    assert_eq!(digest, 166605165);
}

#[test]
fn projected_sectors_match_the_angle_reference() {
    for count in 3..=8 {
        for step in 0..3600 {
            let a = TAU * (step as f64) / 3600.;
            let (s, c) = a.sin_cos();
            for radius in [45., 60., 120., 240., 3600.] {
                for previous in -1..count {
                    let dx = c * radius;
                    let dy = s * radius;
                    assert_eq!(
                        direction(dx, dy, count, previous, radius),
                        exact_direction(dx, dy, count, previous, radius)
                    );
                }
            }
        }
    }
}

#[test]
fn in_place_and_value_apis_agree() {
    let mut state = OrbitState::clear(false);
    for (i, (dx, dy)) in [(0., -120.), (0., -120.), (210., 0.), (0., 0.)]
        .into_iter()
        .enumerate()
    {
        let ms = i as f64 * 300.;
        let expected = sample(state, dx, dy, ms);
        orbit_update(Some(&mut state), 4, 5, dx, dy, 320., dx.hypot(dy), ms, 0);
        assert_eq!(state, expected);
    }
}
