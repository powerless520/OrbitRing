use orbit_core::profile::{convert, unique_name, Error, Mode, LIMIT};
use serde_json::{json, Value};

const MAC: &[u8] = include_bytes!("../../../../Shared/Example.orbitring.json");
const WIN: &[u8] = include_bytes!("../../../../Shared/FromWindows.orbitring.json");
const FIVE: &[u8] = include_bytes!("../../../../Shared/Five.orbitring.json");

fn sample() -> Value {
    serde_json::from_slice(MAC).unwrap()
}

fn portable(archive: &Value) -> Result<Value, Error> {
    let bytes = convert(&serde_json::to_vec(archive).unwrap(), Mode::ImportWindows)?;
    Ok(serde_json::from_slice(&bytes).unwrap())
}

#[test]
fn platform_samples_round_trip_without_semantic_drift() {
    let search: &[u8] = include_bytes!("../../../../Shared/Fixtures/Search.orbitring.json");
    for source in [MAC, WIN, FIVE, search] {
        let windows = convert(source, Mode::ImportWindows).unwrap();
        let mac = convert(&windows, Mode::ImportMac).unwrap();
        assert_eq!(windows, mac);
        assert_eq!(mac, convert(&mac, Mode::ExportPortable).unwrap());
        let before: Value = serde_json::from_slice(source).unwrap();
        let after: Value = serde_json::from_slice(&mac).unwrap();
        assert_eq!(before["profile"], after["profile"]);
        assert_eq!(after["portable"], true);
    }
}

#[test]
fn layout_ratios_are_portable_but_local_group_references_are_not() {
    let mut profile = sample();
    for placement in ["leftThird", "rightThird", "leftTwoThirds", "rightTwoThirds"] {
        let item = &mut profile["profile"]["actions"][0];
        item["kind"] = json!("window");
        item["placement"] = json!(placement);
        item["target"] = json!("");
        let result = portable(&profile).unwrap();
        assert_eq!(result["profile"]["actions"][0]["placement"], placement);
    }
    let item = &mut profile["profile"]["actions"][0];
    item["kind"] = json!("layoutRef");
    item["target"] = json!("undo");
    let result = portable(&profile).unwrap();
    assert_eq!(result["profile"]["actions"][0]["kind"], "unassigned");
    assert_eq!(result["profile"]["actions"][0]["target"], "");
}

#[test]
fn window_state_actions_survive_portable_imports() {
    let mut profile = sample();
    for (index, placement) in ["minimize", "toggleTopmost", "unknown"].iter().enumerate() {
        let item = &mut profile["profile"]["actions"][index];
        item["kind"] = json!("window");
        item["placement"] = json!(placement);
        item["target"] = json!("");
    }
    let output = portable(&profile).unwrap();
    let items = &output["profile"]["actions"];
    assert_eq!(items[0]["placement"], "minimize");
    assert_eq!(items[1]["placement"], "toggleTopmost");
    assert_eq!(items[2]["kind"], "unassigned");
    let bytes = serde_json::to_vec(&output).unwrap();
    let mac: Value = serde_json::from_slice(&convert(&bytes, Mode::ImportMac).unwrap()).unwrap();
    assert_eq!(mac, output);
}

#[test]
fn preserve_native_archives_and_migrate_foreign_actions() {
    for version in 1..=6 {
        let path = format!(
            "{}/../../../Shared/Fixtures/Profiles/mac-v{version}.json",
            env!("CARGO_MANIFEST_DIR")
        );
        let data = std::fs::read(path).unwrap();
        assert_eq!(convert(&data, Mode::ImportMac).unwrap(), data);
        let converted = convert(&data, Mode::ImportWindows).unwrap();
        let v: Value = serde_json::from_slice(&converted).unwrap();
        assert_eq!(v["version"], 7);
        let actions = &v["profile"]["actions"];
        assert_eq!(
            actions[0]["kind"],
            if version == 6 { "window" } else { "unassigned" }
        );
        assert_eq!(actions[1]["target"], "~/Downloads");
        assert_eq!(actions[2]["name"], "Cafe\u{301}");
        assert_eq!(actions[2]["kind"], "unassigned");
        assert_eq!(actions[2]["target"], "");
        assert_eq!(converted, convert(&converted, Mode::ImportMac).unwrap());
    }
}

#[test]
fn private_fields_are_removed_at_both_levels() {
    let mut v = sample();
    v["rules"] = json!(["PRIVATE"]);
    v["profile"]["actions"][0]["kind"] = json!("futureAction");
    v["profile"]["actions"][0]["target"] = json!("PRIVATE");
    v["profile"]["actions"][0]["name"] = json!("原分区");
    let child = &mut v["profile"]["actions"][4]["children"][0];
    child["browserID"] = json!("PRIVATE");
    child["chord"] = json!({"PRIVATE": true});
    let result = portable(&v).unwrap();
    assert!(!result.to_string().contains("PRIVATE"));
    let items = &result["profile"]["actions"];
    assert_eq!(items[0]["kind"], "unassigned");
    assert_eq!(items[0]["name"], "原分区");
    assert_eq!(items[4]["children"][0]["kind"], "unassigned");
    assert_eq!(items[4]["children"][0]["target"], "");
}

#[test]
fn invalid_archives_do_not_produce_output() {
    for (path, bad) in [
        ("/version", json!(8)),
        ("/version", json!(5)),
        ("/format", json!("Other")),
        ("/platform", json!("other")),
        ("/profile/name", json!("  ")),
        ("/profile/name", json!("x\u{202e}")),
        ("/profile/name", json!("😀".repeat(25))),
        ("/profile/id", json!("not-a-uuid")),
        ("/profile/actions", json!([])),
        (
            "/profile/actions/0/id",
            sample()["profile"]["actions"][1]["id"].clone(),
        ),
        ("/profile/actions/1/name", json!("x".repeat(129))),
        ("/profile/actions/1/target", json!("字".repeat(2731))),
        ("/profile/actions/4/children", json!([null])),
        (
            "/profile/actions/4/children/0",
            sample()["profile"]["actions"][4].clone(),
        ),
    ] {
        let mut v = sample();
        *v.pointer_mut(path).unwrap() = bad;
        assert!(portable(&v).is_err(), "{path}");
    }
    for uri in [
        "file:///tmp",
        "javascript:void(0)",
        "http:///missing",
        "https://u:p@a.test",
        "https://example.com:0",
        "https://example.com:65536",
        "https://a.test\\b",
    ] {
        let mut v = sample();
        v["profile"]["actions"][4]["children"][0]["target"] = json!(uri);
        assert_eq!(portable(&v), Err(Error::Invalid), "{uri}");
    }
    for bytes in [
        &b"\xff"[..],
        b"{",
        b"null",
        br#"{"format":"OrbitRing","format":"OrbitRing"}"#,
    ] {
        assert_eq!(convert(bytes, Mode::ImportWindows), Err(Error::Invalid));
    }
    let mut padded = MAC.to_vec();
    padded.resize(LIMIT, b' ');
    assert!(convert(&padded, Mode::ImportWindows).is_ok());
    padded.push(b' ');
    assert_eq!(convert(&padded, Mode::ImportWindows), Err(Error::TooLarge));
}

#[test]
fn nfc_limits_and_grapheme_safe_suffixes_preserve_spelling() {
    let mut v = sample();
    v["profile"]["name"] = json!("e\u{301}".repeat(24));
    v["profile"]["actions"][0]["name"] = json!("🌎".repeat(128));
    assert_eq!(portable(&v).unwrap()["profile"], v["profile"]);
    for emoji in ["👍🏽", "🇭🇰", "✈️", "👩‍💻"] {
        let prefix = "字".repeat(19);
        let name = format!("{prefix}{emoji}12");
        let input = serde_json::to_vec(&[&name, &name]).unwrap();
        assert_eq!(
            unique_name(&input).unwrap(),
            format!("{prefix} (2)").as_bytes()
        );
    }
    let input = serde_json::to_vec(&["Cafe\u{301}", "CAFÉ", "café (2)"]).unwrap();
    assert_eq!(unique_name(&input).unwrap(), "Cafe\u{301} (3)".as_bytes());
}

#[test]
fn portable_website_trims_spaces_but_rejects_unsafe_targets() {
    let mut archive = sample();
    let item = &mut archive["profile"]["actions"][4]["children"][0];
    item["target"] = json!("  https://example.org/a%20b  ");
    let converted = portable(&archive).unwrap();
    assert_eq!(
        converted["profile"]["actions"][4]["children"][0]["target"],
        "https://example.org/a%20b"
    );
    for target in [" file:///tmp/demo", "\nhttps://example.org", "   "] {
        archive["profile"]["actions"][4]["children"][0]["target"] = json!(target);
        assert_eq!(portable(&archive), Err(Error::Invalid));
    }
}
