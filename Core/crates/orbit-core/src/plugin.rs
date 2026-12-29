//! Only portable declarations cross this boundary. Never accept a local binding
//! or an enabled flag from a manifest, even when preparing a single command.
use crate::profile::{forbidden, website};
use serde::{Deserialize, Serialize};
use std::collections::HashSet;

pub const LIMIT: usize = 65_536;

#[derive(Debug, PartialEq, Eq)]
pub enum Error {
    Size,
    Malformed,
    Metadata,
    Command,
    Step,
    Duration,
    Unavailable,
}

#[derive(Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
struct Manifest {
    format: String,
    version: u32,
    id: String,
    name: String,
    revision: u32,
    commands: Vec<Command>,
}

#[derive(Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
struct Command {
    id: String,
    name: String,
    steps: Vec<Step>,
}

#[derive(Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
pub(crate) struct Step {
    kind: String,
    value: String,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Request {
    manifest: Manifest,
    command: String,
}

fn token(value: &str) -> bool {
    value.len() <= 32
        && value.as_bytes().first().is_some_and(u8::is_ascii_lowercase)
        && value
            .bytes()
            .all(|b| b.is_ascii_lowercase() || b.is_ascii_digit() || matches!(b, b'-' | b'_'))
}

fn caption(text: &str) -> bool {
    !text.trim().is_empty() && text.encode_utf16().count() <= 48 && !text.chars().any(forbidden)
}

impl Step {
    pub(crate) fn validate(&self) -> Result<u32, Error> {
        let value = self.value.as_str();
        if value.len() > 2048 || value.chars().any(forbidden) {
            return Err(Error::Step);
        }
        let allowed = match self.kind.as_str() {
            "folder" | "terminal" => {
                matches!(value, "~" | "~/Desktop" | "~/Documents" | "~/Downloads")
            }
            "browser" => value.is_empty(),
            "application" => token(value),
            "website" => {
                value
                    .get(..8)
                    .is_some_and(|p| p.eq_ignore_ascii_case("https://"))
                    && !value.chars().any(char::is_whitespace)
                    && website(value)
            }
            "wait" => {
                let ms: u32 = value.parse().map_err(|_| Error::Duration)?;
                if !(1..=crate::workflow::MAX_DELAY_MS).contains(&ms) || value != ms.to_string() {
                    return Err(Error::Duration);
                }
                return Ok(ms);
            }
            _ => false,
        };
        allowed.then_some(0).ok_or(Error::Step)
    }
}

impl Manifest {
    fn checked_bytes(&self) -> Result<Vec<u8>, Error> {
        if self.format != "OrbitRingPlugin"
            || self.version != 1
            || self.id.len() > 100
            || !self.id.contains('.')
            || !self.id.split('.').all(token)
            || !(1..=999999).contains(&self.revision)
            || !caption(&self.name)
        {
            return Err(Error::Metadata);
        }
        if !(1..=12).contains(&self.commands.len()) {
            return Err(Error::Command);
        }
        let mut ids = HashSet::new();
        for command in &self.commands {
            if !token(&command.id)
                || !ids.insert(&command.id)
                || !caption(&command.name)
                || !(1..=crate::workflow::MAX_STEPS as usize).contains(&command.steps.len())
            {
                return Err(Error::Command);
            }
            let mut waited = 0;
            for (i, step) in command.steps.iter().enumerate() {
                let delay = step.validate()?;
                waited += delay;
                if waited > crate::workflow::MAX_TOTAL_MS
                    || (delay > 0 && i + 1 == command.steps.len())
                {
                    return Err(Error::Duration);
                }
            }
        }
        let bytes = serde_json::to_vec(self).map_err(|_| Error::Malformed)?;
        if bytes.len() > LIMIT {
            return Err(Error::Size);
        }
        Ok(bytes)
    }
}

pub fn read(input: &[u8]) -> Result<Vec<u8>, Error> {
    if input.is_empty() || input.len() > LIMIT {
        return Err(Error::Size);
    }
    encode(input.strip_prefix(&[0xef, 0xbb, 0xbf]).unwrap_or(input))
}

// Host encoders may escape non-ASCII text or slashes. Only the compact
// representation needs to fit the file limit when exporting an in-memory draft.
pub fn encode(input: &[u8]) -> Result<Vec<u8>, Error> {
    let manifest: Manifest = serde_json::from_slice(input).map_err(|_| Error::Malformed)?;
    manifest.checked_bytes()
}

pub fn plan(input: &[u8]) -> Result<Vec<u8>, Error> {
    let request: Request = serde_json::from_slice(input).map_err(|_| Error::Malformed)?;
    request.manifest.checked_bytes()?;
    let command = request
        .manifest
        .commands
        .iter()
        .find(|c| c.id == request.command)
        .ok_or(Error::Unavailable)?;
    serde_json::to_vec(&command.steps).map_err(|_| Error::Malformed)
}
