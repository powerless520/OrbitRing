use orbit_core::{
    plugin,
    profile::{self, Mode},
    scene, Sample, State, Workflow,
};
use std::panic::catch_unwind;

#[no_mangle]
pub extern "C" fn orbit_abi_version() -> u32 {
    4
}

#[no_mangle]
pub extern "C" fn orbit_v1_workflow(
    state: Workflow,
    event: u32,
    index: u32,
    delay_ms: u32,
) -> Workflow {
    catch_unwind(|| state.advance(event, index, delay_ms)).unwrap_or(Workflow { phase: 6, ..state })
}

fn transform(op: u32, bytes: &[u8]) -> Result<Vec<u8>, i32> {
    if op == 11 {
        return orbit_core::search::rank(bytes).map_err(|_| -1);
    }
    if matches!(op, 20..=23) {
        return orbit_core::automation::decide(op, bytes)
            .map(|value| value.to_string().into_bytes())
            .ok_or(-1);
    }
    if matches!(op, 8..=10 | 12) {
        return match op {
            8 => scene::read(bytes),
            9 => scene::encode(bytes),
            12 => scene::plan(bytes),
            _ => scene::unique_name(bytes),
        }
        .map_err(|error| match error {
            scene::Error::Size => -3,
            scene::Error::Format => -1,
            scene::Error::Name => -20,
            scene::Error::Text => -21,
            scene::Error::Steps => -22,
            scene::Error::Wait => -23,
            scene::Error::Step(index) => -30 - index as i32,
        });
    }
    if matches!(op, 5..=7) {
        return match op {
            5 => plugin::read(bytes),
            6 => plugin::encode(bytes),
            _ => plugin::plan(bytes),
        }
        .map_err(|error| match error {
            plugin::Error::Size => -3,
            plugin::Error::Malformed => -1,
            plugin::Error::Metadata => -10,
            plugin::Error::Command => -11,
            plugin::Error::Step => -12,
            plugin::Error::Duration => -13,
            plugin::Error::Unavailable => -14,
        });
    }
    match op {
        1 => profile::convert(bytes, Mode::ImportWindows),
        2 => profile::convert(bytes, Mode::ImportMac),
        3 => profile::convert(bytes, Mode::ExportPortable),
        4 => profile::unique_name(bytes),
        _ => return Err(-2),
    }
    .map_err(|error| match error {
        profile::Error::Invalid => -1,
        profile::Error::Unsupported => -2,
        profile::Error::TooLarge => -3,
    })
}

/// Bounded UTF-8 transport. No heap allocation crosses the ABI.
///
/// # Safety
/// Input must be readable for len bytes. For nonzero capacity, output must be
/// writable for capacity bytes and disjoint from input until the call returns.
#[no_mangle]
pub unsafe extern "C" fn orbit_v1_config(
    op: u32,
    input: *const u8,
    len: u32,
    output: *mut u8,
    capacity: u32,
) -> i32 {
    if input.is_null() || len == 0 || (capacity > 0 && output.is_null()) {
        return -1;
    }
    if len as usize > profile::LOCAL_LIMIT {
        return -3;
    }
    catch_unwind(|| {
        // SAFETY: caller owns the input for this synchronous call, length bounded above.
        let bytes = unsafe { std::slice::from_raw_parts(input, len as usize) };
        let data = match transform(op, bytes) {
            Ok(data) => data,
            Err(code) => return code,
        };
        if capacity > 0 {
            if data.len() > capacity as usize {
                return -4;
            }
            // SAFETY: caller provides a separate buffer and we checked the extent.
            unsafe { std::ptr::copy_nonoverlapping(data.as_ptr(), output, data.len()) };
        }
        data.len() as i32
    })
    .unwrap_or(-1)
}

#[no_mangle]
pub extern "C" fn orbit_v1_direction(dx: f64, dy: f64, count: i32, previous: i32) -> i32 {
    catch_unwind(|| orbit_core::direction(dx, dy, count, previous))
        .ok()
        .flatten()
        .unwrap_or(-1)
}

#[no_mangle]
pub extern "C" fn orbit_v1_fit(
    size: f64,
    factor: f64,
    usable: f64,
    clearance: f64,
    padding: f64,
) -> f64 {
    catch_unwind(|| orbit_core::fit(size, factor, usable, clearance, padding))
        .ok()
        .flatten()
        .unwrap_or(0.)
}

#[no_mangle]
pub extern "C" fn orbit_v1_flick(ms: f64, dx: f64, dy: f64, diameter: f64) -> u32 {
    catch_unwind(|| orbit_core::flick(ms, dx, dy, diameter)).unwrap_or(false) as u32
}

#[no_mangle]
pub extern "C" fn orbit_v2_step(layout: u64, state: State, sample: Sample) -> State {
    catch_unwind(|| state.step(layout, sample))
        .ok()
        .flatten()
        .unwrap_or(State::INVALID)
}

// Optional ABI v4 entry. Both borrows end synchronously. Keep the by-value
// function as the single implementation for Swift and older Windows hosts.
#[no_mangle]
pub extern "C" fn orbit_v2_update(layout: u64, state: Option<&mut State>, sample: Option<&Sample>) {
    if let Some(state) = state {
        *state = match sample {
            Some(input) => orbit_v2_step(layout, *state, *input),
            None => State::INVALID,
        };
    }
}

#[test]
fn update_matches_step() {
    let mut state = State::default();
    for ms in [0., 249., 250., 300., 5.] {
        let input = Sample {
            ms,
            dx: 0.,
            dy: -100.,
            travel: 100.,
            diameter: 330.,
            bounded: 0,
            shifted: 0,
            dwell_ms: 250,
            turn_angle: 0,
            turn_distance: 44.,
        };
        let expected = orbit_v2_step(0x010104, state, input);
        orbit_v2_update(0x010104, Some(&mut state), Some(&input));
        assert_eq!(
            (state.root, state.branch, state.leaf, state.open_ms),
            (
                expected.root,
                expected.branch,
                expected.leaf,
                expected.open_ms
            )
        );
    }
    assert_eq!(state.root, -2);
    orbit_v2_update(0, None, None);
    let mut state = State::default();
    orbit_v2_update(0, Some(&mut state), None);
    assert_eq!(state.root, -2);
}

#[test]
fn config_buffers() {
    let input = br#"["A","a"]"#;
    let mut output = [0xAA; 6];
    let mut call = |op, cap| unsafe {
        orbit_v1_config(
            op,
            input.as_ptr(),
            input.len() as u32,
            output.as_mut_ptr(),
            cap,
        )
    };
    assert_eq!(call(4, 0), 5);
    assert_eq!(call(4, 4), -4);
    assert_eq!(call(99, 6), -2);
    assert_eq!(call(1, 6), -1);
    assert_eq!(output, [0xAA; 6]);
    assert_eq!(
        unsafe {
            orbit_v1_config(
                4,
                input.as_ptr(),
                input.len() as u32,
                output.as_mut_ptr(),
                5,
            )
        },
        5
    );
    assert_eq!(&output[..5], b"A (2)");
    assert_eq!(output[5], 0xAA);
}

#[test]
fn plugin_transport() {
    let dev = include_bytes!("../../../../Shared/Plugins/Developer.plugin.json");
    let compact = transform(5, dev).unwrap();
    assert_eq!(transform(6, &compact).unwrap(), compact);
    let request = format!(
        r#"{{"manifest":{},"command":"missing"}}"#,
        std::str::from_utf8(dev).unwrap()
    );
    assert_eq!(transform(7, request.as_bytes()), Err(-14));
    let mut output = [0xAA; 8];
    let rc = unsafe { orbit_v1_config(5, dev.as_ptr(), dev.len() as u32, output.as_mut_ptr(), 8) };
    assert_eq!(rc, -4);
    assert_eq!(output, [0xAA; 8]);
    let state = Workflow {
        count: 1,
        ..Default::default()
    };
    let waiting = orbit_v1_workflow(state, 0, 0, 200);
    assert_eq!((waiting.phase, waiting.waited_ms), (2, 200));
    assert_eq!(orbit_v1_workflow(waiting, 3, 0, 0).phase, 5);
}

#[test]
fn abi_contract() {
    assert_eq!(std::mem::size_of::<State>(), 56);
    assert_eq!(std::mem::size_of::<Sample>(), 64);
    assert_eq!(std::mem::size_of::<Workflow>(), 16);
    assert_eq!(orbit_abi_version(), 4);
    let sample = Sample {
        ms: 0.,
        dx: 0.,
        dy: -100.,
        travel: 100.,
        diameter: 330.,
        bounded: 0,
        shifted: 0,
        dwell_ms: 250,
        turn_angle: 0,
        turn_distance: 44.,
    };
    assert_eq!(orbit_v2_step(0, State::default(), sample), State::INVALID);
    assert_eq!(
        orbit_v2_step(0x010104, State::default(), sample).open_ms,
        250.
    );
}

#[test]
fn scene_abi_reports_invalid_indices_and_never_writes_on_failure() {
    assert_eq!(transform(12, b"[0,-1,0,-1]").unwrap(), b"[-2,-4]");
    assert_eq!(transform(12, b"[0,-2,100,0]").unwrap(), b"[1,3,4]");
    let input = br#"{"format":"OrbitRingScene","version":1,"name":"A","steps":[{"kind":"browser","value":""},{"kind":"wait","value":"30001"}],"text":""}"#;
    let valid = br#"{"format":"OrbitRingScene","version":1,"name":"A","steps":[{"kind":"browser","value":""}],"text":""}"#;
    let mut output = [0xa5; 256];
    for op in [8, 9] {
        let transform = |data: &[u8], dst: &mut [u8]| unsafe {
            orbit_v1_config(
                op,
                data.as_ptr(),
                data.len() as u32,
                dst.as_mut_ptr(),
                dst.len() as u32,
            )
        };
        assert_eq!(transform(input, &mut output), -32);
        let size = transform(valid, &mut []);
        assert!(size > 0);
        assert_eq!(transform(valid, &mut output[..size as usize - 1]), -4);
        assert_eq!(output, [0xa5; 256]);
        assert_eq!(transform(valid, &mut output), size);
        assert_eq!(output[size as usize], 0xa5);
        output.fill(0xa5);
    }
    assert_eq!(transform(10, br#"["A","a"]"#).unwrap(), b"A (2)");
}

#[test]
fn automation_does_not_shadow_ranking_or_scene_preflight() {
    let search = br#"[["edit"],["editor","","",""],["edit","","",""]]"#;
    assert_eq!(transform(11, search).unwrap(), b"[1,0]");
    assert_eq!(transform(12, b"[0,-2,1,0]").unwrap(), b"[1,3,4]");
    assert_eq!(transform(20, br#"[3,true,"ready","read"]"#).unwrap(), b"1");
    assert_eq!(transform(21, b"[0,1]").unwrap(), b"0");
    assert_eq!(transform(22, b"[3,1]").unwrap(), b"3");
    assert_eq!(transform(23, b"[2,true,32]").unwrap(), b"31");
    assert_eq!(transform(23, b"[]"), Err(-1));
    // The same tuple has different meanings in these two operations.
    assert_eq!(transform(12, b"[1,0]").unwrap(), b"[1,2]");
    assert_eq!(transform(21, b"[1,0]").unwrap(), b"1");
    assert_eq!(transform(13, b"[3,1]"), Err(-2));
}
