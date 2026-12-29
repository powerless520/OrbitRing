//! Local workflow decisions. No settings, script bodies or OS handles cross this boundary.
use crate::workflow::MAX_STEPS;

/// The host resolves IDs and executes actions. An invalid request must never select an action.
pub fn decide(op: u32, bytes: &[u8]) -> Option<u8> {
    match op {
        20 => {
            let (condition, ok, output, pattern): (u8, bool, String, String) =
                serde_json::from_slice(bytes).ok()?;
            let run = match condition {
                0 => true,
                1 => ok,
                2 => !ok,
                3 if !pattern.is_empty() => ok && output.contains(&pattern),
                4 if !pattern.is_empty() => ok && output == pattern,
                5 => ok && !output.is_empty(),
                _ => return None,
            };
            Some(u8::from(run))
        }
        21 => {
            // Count only executed actions. Disabled, unmatched and wait steps are neutral.
            let (success, failed): (u32, u32) = serde_json::from_slice(bytes).ok()?;
            (success.checked_add(failed)? <= MAX_STEPS)
                .then_some(u8::from(success > 0 && failed == 0))
        }
        22 => {
            // 0 stop, 1 continue, 2 ask, 3 retry. Exhausted retries require a user decision.
            let (policy, remaining): (u8, u8) = serde_json::from_slice(bytes).ok()?;
            match (policy, remaining) {
                (0..=2, 0..=5) => Some(policy),
                (3, 0) => Some(2),
                (3, 1..=5) => Some(3),
                _ => None,
            }
        }
        23 => {
            // Exclusive upper bound for parallel opens. A prefill or mixed tail runs alone.
            let (mode, prefill, count): (u8, bool, u8) = serde_json::from_slice(bytes).ok()?;
            if !(1..=MAX_STEPS).contains(&u32::from(count)) {
                return None;
            }
            match mode {
                0 => Some(0),
                1 | 2 => Some(count - u8::from(prefill || mode == 2)),
                _ => None,
            }
        }
        _ => None,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn shared_condition_examples() {
        let cases: Vec<serde_json::Value> = serde_json::from_slice(include_bytes!(
            "../../../../Shared/Fixtures/automation.json"
        ))
        .unwrap();
        for row in cases {
            let args = [
                &row["condition"],
                &row["ok"],
                &row["output"],
                &row["pattern"],
            ];
            assert_eq!(
                decide(20, &serde_json::to_vec(&args).unwrap()),
                row["run"].as_bool().map(u8::from),
                "{row}"
            );
        }
    }

    #[test]
    fn failed_outputs_cannot_select_success_branches() {
        for (condition, expected) in [1, 0, 1, 0, 0, 0].into_iter().enumerate() {
            let input = format!(r#"[{condition},false,"old","old"]"#);
            assert_eq!(decide(20, input.as_bytes()), Some(expected));
        }
        assert_eq!(decide(20, br#"[3,true,"ready",""]"#), None);
        assert_eq!(decide(20, br#"[6,true,"ready",""]"#), None);
    }

    #[test]
    fn completion_recovery_and_batches() {
        assert_eq!(decide(21, b"[0,0]"), Some(0));
        assert_eq!(decide(21, b"[1,0]"), Some(1));
        assert_eq!(decide(21, b"[1,1]"), Some(0));
        assert_eq!(decide(21, b"[32,1]"), None);
        assert_eq!(decide(22, b"[3,0]"), Some(2));
        assert_eq!(decide(22, b"[3,1]"), Some(3));
        assert_eq!(decide(22, b"[3,6]"), None);
        assert_eq!(decide(23, b"[1,true,9]"), Some(8));
        assert_eq!(decide(23, b"[1,false,32]"), Some(32));
        assert_eq!(decide(23, b"[2,false,1]"), Some(0));
        assert_eq!(decide(23, b"[0,false,9]"), Some(0));
        assert_eq!(decide(23, b"[1,false,0]"), None);
    }
}
