//! Portable wheel archives. Platform settings and executable bindings never enter the output.
use serde::{Deserialize, Serialize};
use std::collections::HashSet;
use unicode_general_category::{get_general_category, GeneralCategory};
use unicode_normalization::UnicodeNormalization;
use unicode_segmentation::UnicodeSegmentation;
use url::Url;

pub const LIMIT: usize = 512 * 1024;
pub const LOCAL_LIMIT: usize = 4 * 1024 * 1024;

#[derive(Debug, PartialEq, Eq)]
pub enum Error {
    Invalid,
    Unsupported,
    TooLarge,
}

use Error::{Invalid, TooLarge, Unsupported};

#[derive(Deserialize, Serialize)]
struct Archive {
    format: String,
    version: u8,
    platform: Option<String>,
    portable: Option<bool>,
    profile: Profile,
}

#[derive(Deserialize, Serialize)]
struct Profile {
    id: String,
    name: String,
    // Enforce the two-level limit during decoding, before walking the tree.
    actions: Vec<Item<Vec<Item<()>>>>,
}

#[derive(Deserialize, Serialize)]
struct Item<T> {
    id: String,
    kind: String,
    #[serde(rename = "searchScope", skip_serializing_if = "Option::is_none")]
    search_scope: Option<String>,
    name: String,
    symbol: String,
    target: String,
    #[serde(rename = "browserID", skip_serializing)]
    browser: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    placement: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    children: Option<T>,
}

fn valid_id(text: &str) -> bool {
    text.len() == 36
        && text.bytes().enumerate().all(|(i, b)| {
            if matches!(i, 8 | 13 | 18 | 23) {
                b == b'-'
            } else {
                b.is_ascii_hexdigit()
            }
        })
}

pub(crate) fn forbidden(c: char) -> bool {
    matches!(
        get_general_category(c),
        GeneralCategory::Control
            | GeneralCategory::Format
            | GeneralCategory::LineSeparator
            | GeneralCategory::ParagraphSeparator
    )
}

fn label(text: &str, limit: usize) -> bool {
    text.nfc().take(limit + 1).count() <= limit
        && text
            .chars()
            .all(|c| matches!(c, '\u{200c}' | '\u{200d}') || !forbidden(c))
}

pub(crate) fn website(text: &str) -> bool {
    let Some((scheme, rest)) = text.split_once("://") else {
        return false;
    };
    let authority = rest.split(['/', '?', '#']).next().unwrap_or_default();
    matches!(scheme.to_ascii_lowercase().as_str(), "http" | "https")
        && !authority.is_empty()
        && !authority.contains('@')
        && !text.contains('\\')
        && !text.chars().any(forbidden)
        && Url::parse(text).is_ok_and(|url| url.has_host() && url.port() != Some(0))
}

fn placement(value: Option<&str>) -> bool {
    matches!(
        value,
        Some(
            "left"
                | "right"
                | "top"
                | "bottom"
                | "topLeft"
                | "topRight"
                | "bottomLeft"
                | "bottomRight"
                | "maximize"
                | "center"
                | "previousDisplay"
                | "nextDisplay"
                | "restore"
                | "minimize"
                | "toggleTopmost"
                | "leftThird"
                | "rightThird"
                | "leftTwoThirds"
                | "rightTwoThirds"
        )
    )
}

fn level<T>(items: &mut [Item<T>]) -> Result<(), Error> {
    if !(3..=8).contains(&items.len()) {
        return Err(Invalid);
    }
    let mut ids = HashSet::new();
    for item in items {
        if !valid_id(&item.id)
            || !ids.insert(item.id.to_ascii_lowercase())
            || item.kind.is_empty()
            || item.kind.len() > 40
            || !label(&item.name, 128)
            || !label(&item.symbol, 128)
            || item.target.len() > 8192
            || item.target.chars().any(char::is_control)
            || (item.kind == "group") != item.children.is_some()
        {
            return Err(Invalid);
        }
        let common = matches!(
            item.target.as_str(),
            "~" | "~/Desktop" | "~/Documents" | "~/Downloads"
        );
        if item.kind != "search" {
            item.search_scope = None;
        }
        let keep = match item.kind.as_str() {
            "color" | "colorHex" | "colorRGB" | "colorHSL" | "recentColors" | "clipboard" => {
                if !item.target.is_empty() {
                    return Err(Invalid);
                }
                true
            }
            "search" => {
                if !item.target.is_empty()
                    || !matches!(
                        item.search_scope.as_deref(),
                        None | Some("all" | "apps" | "actions" | "files" | "favorites" | "clips")
                    )
                {
                    return Err(Invalid);
                }
                true
            }
            "group" => {
                if item.browser.is_some() {
                    return Err(Invalid);
                }
                true
            }
            "screenshot" | "captureClipboard" | "trash" | "browser" | "unassigned" => true,
            "folder" => common,
            "terminal" => item.target.is_empty() || common,
            "window" => placement(item.placement.as_deref()),
            "website" => {
                // Match the editor for pasted URLs. Keep control characters and plugin URLs strict.
                let trimmed = item.target.trim();
                if item.target.chars().any(forbidden) || !website(trimmed) {
                    return Err(Invalid);
                }
                if trimmed.len() != item.target.len() {
                    item.target = trimmed.to_owned();
                }
                true
            }
            _ => false,
        };
        if !keep || item.browser.is_some() {
            item.search_scope = None;
            item.kind = "unassigned".into();
            if item.name.trim().is_empty() {
                item.name = "待配置".into();
            }
        }
        if item.kind != "window" {
            item.placement = None;
        }
        if !matches!(item.kind.as_str(), "website" | "terminal" | "folder") {
            item.target.clear();
        }
    }
    Ok(())
}

fn key(text: &str) -> String {
    text.nfc().flat_map(char::to_lowercase).nfc().collect()
}

/// The first entry is the requested name. Compare normalized keys, but slice
/// the original spelling only at extended grapheme boundaries.
pub fn unique_name(input: &[u8]) -> Result<Vec<u8>, Error> {
    if input.len() > LOCAL_LIMIT {
        return Err(TooLarge);
    }
    let names: Vec<String> = serde_json::from_slice(input).map_err(|_| Invalid)?;
    let (name, existing) = names.split_first().ok_or(Invalid)?;
    let base = name.trim();
    if base.is_empty() || !label(name, 24) {
        return Err(Invalid);
    }
    let used: HashSet<_> = existing.iter().map(|n| key(n)).collect();
    let mut candidate = base.to_owned();
    for n in 2.. {
        if !used.contains(&key(&candidate)) {
            break;
        }
        let suffix = format!(" ({n})");
        let mut remaining = 24 - suffix.len();
        let mut prefix = String::new();
        for cluster in base.graphemes(true) {
            let Some(left) = remaining.checked_sub(cluster.nfc().count()) else {
                break;
            };
            remaining = left;
            prefix.push_str(cluster);
        }
        candidate = format!("{}{suffix}", prefix.trim_end());
    }
    Ok(candidate.into_bytes())
}

#[derive(Clone, Copy, PartialEq, Eq)]
pub enum Mode {
    ImportWindows,
    ImportMac,
    ExportPortable,
}

pub fn convert(input: &[u8], mode: Mode) -> Result<Vec<u8>, Error> {
    let max = if mode == Mode::ExportPortable {
        LOCAL_LIMIT
    } else {
        LIMIT
    };
    if input.len() > max {
        return Err(TooLarge);
    }
    let input = input.strip_prefix(&[0xef, 0xbb, 0xbf]).unwrap_or(input);
    let mut archive: Archive = serde_json::from_slice(input).map_err(|_| Invalid)?;
    if archive.format != "OrbitRing" {
        return Err(Unsupported);
    }
    let source = match archive.version {
        1..=6 if archive.platform.is_none() && archive.portable.is_none() => "macOS",
        7 => match archive.platform.as_deref() {
            Some(platform @ ("macOS" | "windows")) => platform,
            _ => return Err(Unsupported),
        },
        _ => return Err(Unsupported),
    };
    // Native Mac files contain version-specific fields (e.g. key chords) and
    // historically used grapheme counts. Swift must validate the original bytes.
    if mode == Mode::ImportMac && source == "macOS" && archive.portable != Some(true) {
        return Ok(input.to_vec());
    }
    let profile = &mut archive.profile;
    if !valid_id(&profile.id) || profile.name.trim().is_empty() || !label(&profile.name, 24) {
        return Err(Invalid);
    }
    level(&mut profile.actions)?;
    for item in &mut profile.actions {
        if let Some(children) = item.children.as_mut() {
            level(children)?;
        }
    }
    archive.version = 7;
    archive.platform = Some(source.into());
    archive.portable = Some(true);
    let output = serde_json::to_vec(&archive).map_err(|_| Invalid)?;
    if output.len() > LIMIT {
        return Err(TooLarge);
    }
    Ok(output)
}
