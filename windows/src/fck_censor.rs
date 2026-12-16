//! Optional audio replacements from the public FckCensorData catalogue.

use std::collections::HashMap;
use std::time::{Duration, Instant};

use serde::Deserialize;
use tokio::sync::Mutex;
use url::Url;

use crate::{api, player, stream};

const INDEX_URL: &str = "https://raw.githubusercontent.com/Hazzz895/FckCensorData/refs/heads/main/list.json";
const MAX_AUDIO_BYTES: usize = 64 * 1024 * 1024;

#[derive(Deserialize)]
struct Index {
    tracks: HashMap<String, String>,
}

struct Cache {
    index: Option<Index>,
    refresh_at: Instant,
}

static CACHE: Mutex<Option<Cache>> = Mutex::const_new(None);

async fn lookup(id: &str) -> Option<Url> {
    let mut cache = CACHE.lock().await;
    let now = Instant::now();
    if cache.as_ref().is_none_or(|entry| now >= entry.refresh_at) {
        let fetched = fetch_index().await;
        let refresh_at = Instant::now() + Duration::from_secs(if fetched.is_some() { 3600 } else { 60 });
        let previous = cache.take().and_then(|entry| entry.index);
        *cache = Some(Cache { index: fetched.or(previous), refresh_at });
    }
    let location = cache.as_ref()?.index.as_ref()?.tracks.get(id)?;
    let url = Url::parse(location).ok()?;
    if url.scheme() != "https" || url.host().is_none() || !url.username().is_empty() || url.password().is_some() {
        return None;
    }
    Some(url)
}

async fn fetch_index() -> Option<Index> {
    api::http().get(INDEX_URL).timeout(Duration::from_secs(5))
        .send().await.ok()?.error_for_status().ok()?.json().await.ok()
}

pub async fn replacement(track_id: &str) -> Option<(stream::StreamSource, player::Source)> {
    let id = track_id.split(':').next()?;
    let url = lookup(id).await?;
    let mut response = tokio::time::timeout(Duration::from_secs(10), api::http().get(url.clone()).send())
        .await.ok()?.ok()?.error_for_status().ok()?;
    let length = response.content_length();
    if length.is_some_and(|size| size > MAX_AUDIO_BYTES as u64) { return None; }

    // Buffer a few seconds for probing and hand off the same response to the downloader.
    let mut data = Vec::new();
    while data.len() < 96 * 1024 {
        let Some(chunk) = tokio::time::timeout(Duration::from_secs(15), response.chunk()).await.ok()?.ok()? else { break };
        if data.len() + chunk.len() > MAX_AUDIO_BYTES { return None; }
        data.extend_from_slice(&chunk);
    }
    let codec = if data.starts_with(b"ID3") || matches!(data.as_slice(), [0xff, second, ..] if *second & 0xe6 == 0xe2) {
        "mp3"
    } else if data.starts_with(b"fLaC") {
        "flac"
    } else if data.get(4..8) == Some(b"ftyp") {
        "m4a"
    } else {
        return None;
    };
    let input = player::Source::Streaming {
        reader: crate::progressive::Reader::start(response, data, length, MAX_AUDIO_BYTES),
        ext: codec.into(),
    };
    let probe = input.clone();
    tokio::task::spawn_blocking(move || player::validate_source(&probe)).await.ok()?.ok()?;
    let source = stream::StreamSource {
        location: url.into(),
        local: false,
        codec: codec.into(),
        kbps: None,
        is_replacement: true,
    };
    Some((source, input))
}
