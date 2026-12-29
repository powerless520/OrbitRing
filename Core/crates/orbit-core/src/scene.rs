//! Portable OrbitRingScene v1 only. Device bindings, shortcuts and consent stay with the host.
use crate::plugin::Step;
use crate::profile::{forbidden, LOCAL_LIMIT};
use serde::de::{value::MapAccessDeserializer, MapAccess, Visitor};
use serde::{Deserialize, Deserializer, Serialize};
use std::collections::HashSet;
use std::marker::PhantomData;
use unicode_normalization::UnicodeNormalization;
use unicode_segmentation::UnicodeSegmentation;

pub const LIMIT: usize = 65_536;
const NAME_UNITS: usize = 32;

#[derive(Debug, PartialEq, Eq)]
pub enum Error {
    Size,
    Format,
    Name,
    Text,
    Steps,
    Step(usize),
    Wait,
}

// Serde structs normally also accept positional arrays. The wire format requires
// named fields at both levels, including when called directly from the C ABI.
#[derive(Serialize)]
struct Object<T>(T);

impl<'de, T: Deserialize<'de>> Deserialize<'de> for Object<T> {
    fn deserialize<D: Deserializer<'de>>(deserializer: D) -> Result<Self, D::Error> {
        struct MapOnly<T>(PhantomData<T>);
        impl<'de, T: Deserialize<'de>> Visitor<'de> for MapOnly<T> {
            type Value = Object<T>;
            fn expecting(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
                f.write_str("a JSON object")
            }
            fn visit_map<A: MapAccess<'de>>(self, map: A) -> Result<Self::Value, A::Error> {
                T::deserialize(MapAccessDeserializer::new(map)).map(Object)
            }
        }
        deserializer.deserialize_map(MapOnly(PhantomData))
    }
}

#[derive(Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
struct Recipe {
    format: String,
    name: String,
    steps: Vec<Object<Step>>,
    text: String,
    version: u32,
}

fn valid_name(name: &str) -> bool {
    !name.trim().is_empty()
        && name.encode_utf16().count() <= NAME_UNITS
        && !name.chars().any(forbidden)
}

impl Recipe {
    fn validate(&self) -> Result<(), Error> {
        if self.format != "OrbitRingScene" || self.version != 1 {
            return Err(Error::Format);
        }
        if !valid_name(&self.name) {
            return Err(Error::Name);
        }
        if self.text.encode_utf16().count() > 4000
            || self
                .text
                .chars()
                .any(|c| !matches!(c, '\r' | '\n' | '\t') && forbidden(c))
        {
            return Err(Error::Text);
        }
        if !(1..=crate::workflow::MAX_STEPS as usize).contains(&self.steps.len()) {
            return Err(Error::Steps);
        }
        let mut total = 0;
        for (index, step) in self.steps.iter().enumerate() {
            let delay = step.0.validate().map_err(|_| Error::Step(index + 1))?;
            total += delay;
            if delay != 0 && index + 1 == self.steps.len() {
                return Err(Error::Wait);
            }
        }
        if total > crate::workflow::MAX_TOTAL_MS {
            return Err(Error::Wait);
        }
        Ok(())
    }
}

pub fn read(input: &[u8]) -> Result<Vec<u8>, Error> {
    if input.len() > LIMIT {
        return Err(Error::Size);
    }
    encode(input.strip_prefix(&[0xef, 0xbb, 0xbf]).unwrap_or(input))
}

pub fn encode(input: &[u8]) -> Result<Vec<u8>, Error> {
    // Host serializers may escape slashes or Unicode. Bound their input independently.
    if input.len() > LOCAL_LIMIT {
        return Err(Error::Size);
    }
    let Object(recipe): Object<Recipe> =
        serde_json::from_slice(input).map_err(|_| Error::Format)?;
    recipe.validate()?;
    let bytes = serde_json::to_vec(&recipe).map_err(|_| Error::Format)?;
    if bytes.len() > LIMIT {
        return Err(Error::Size);
    }
    Ok(bytes)
}

fn name_key(name: &str) -> String {
    // A locale-independent key on both hosts, including sharp S and final sigma.
    name.trim()
        .nfc()
        .flat_map(char::to_lowercase)
        .flat_map(char::to_uppercase)
        .nfc()
        .collect()
}

/// First element is the requested name. Count UTF-16 code units as in scene v1,
/// preserving the original spelling and cutting only at grapheme boundaries.
pub fn unique_name(input: &[u8]) -> Result<Vec<u8>, Error> {
    if input.len() > LOCAL_LIMIT {
        return Err(Error::Size);
    }
    let names: Vec<String> = serde_json::from_slice(input).map_err(|_| Error::Format)?;
    let (first, existing) = names.split_first().ok_or(Error::Format)?;
    if !valid_name(first) {
        return Err(Error::Name);
    }
    let base = first.trim();
    let used: HashSet<_> = existing.iter().map(|name| name_key(name)).collect();
    let mut candidate = base.to_owned();
    for n in 2.. {
        if !used.contains(&name_key(&candidate)) {
            break;
        }
        let suffix = format!(" ({n})");
        let mut remaining = NAME_UNITS - suffix.len();
        let mut prefix = String::new();
        for cluster in base.graphemes(true) {
            let Some(left) = remaining.checked_sub(cluster.encode_utf16().count()) else {
                break;
            };
            prefix.push_str(cluster);
            remaining = left;
        }
        candidate = format!("{}{suffix}", prefix.trim_end());
    }
    Ok(candidate.into_bytes())
}

/// Input is one platform check per editor row. No paths or bindings cross the ABI.
/// -2 disabled, -1 unavailable, 0 action, positive wait in ms. Never return a partial plan.
pub fn plan(input: &[u8]) -> Result<Vec<u8>, Error> {
    use crate::workflow::{MAX_DELAY_MS, MAX_STEPS, MAX_TOTAL_MS};
    if input.len() > 512 {
        return Err(Error::Size);
    }
    let steps: Vec<i32> = serde_json::from_slice(input).map_err(|_| Error::Format)?;
    if steps.is_empty() || steps.len() > MAX_STEPS as usize {
        return Err(Error::Steps);
    }
    let mut order = Vec::new();
    let mut issues = Vec::new();
    let mut delay = 0;
    for (i, value) in steps.into_iter().enumerate() {
        let number = i as i32 + 1;
        match value {
            -2 => continue,
            -1 => issues.push(-number),
            ms if (0..=MAX_DELAY_MS as i32).contains(&ms) => {
                delay += ms as u32;
                if delay > MAX_TOTAL_MS {
                    return Err(Error::Wait);
                }
                order.push(number);
            }
            _ => return Err(Error::Step(i + 1)),
        }
    }
    if issues.is_empty() && order.is_empty() {
        return Err(Error::Steps);
    }
    serde_json::to_vec(if issues.is_empty() { &order } else { &issues }).map_err(|_| Error::Format)
}
