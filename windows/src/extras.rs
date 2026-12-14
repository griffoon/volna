//! History, similar tracks, credits, clips and playlist editing (HistoryView.swift,
//! SimilarTracksView, TrackAboutView, ClipFinder.swift, PlaylistView editing, AddToPlaylistView).

use serde::Serialize;
use serde_json::{json, Value};

use crate::api::{self, BAD_RESPONSE};
use crate::models::{self, TrackView};
use crate::{auth, catalog};

/// What was played from: an album, a playlist, an artist or a wave (RecentContext).
#[derive(Serialize, Clone, Debug, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct RecentContext {
    pub id: String,
    /// "album", "playlist", "artist" or "wave".
    pub kind: String,
    pub title: String,
    pub cover: Option<String>,
    /// Album or artist id, or `uid:kind` of a playlist.
    pub target_id: Option<String>,
    pub seeds: Vec<String>,
}

#[derive(Serialize, Clone, Debug)]
pub struct HistoryGroup {
    /// The service returns track entries beyond the fullModelsCount limit.
    pub listens: usize,
    pub context: Option<RecentContext>,
    pub tracks: Vec<TrackView>,
}

#[derive(Serialize, Clone, Debug)]
pub struct HistoryDay {
    pub date: Option<String>,
    pub groups: Vec<HistoryGroup>,
}

#[derive(Serialize, Clone, Debug)]
pub struct Credit {
    pub title: String,
    pub value: String,
}

#[derive(Serialize, Clone, Debug)]
#[serde(rename_all = "camelCase")]
pub struct PlaylistPage {
    pub tracks: Vec<TrackView>,
    pub revision: Option<u64>,
    pub visibility: Option<String>,
    pub owner_uid: String,
}

/// A clip for the track: a real video link, or a YouTube search to try.
#[derive(Serialize, Clone, Debug)]
pub struct Clip {
    pub url: String,
    pub found: bool,
    pub inline: bool,
    pub fallback: String,
}


fn recent_context(item: &Value) -> Option<RecentContext> {
    let kind = item.get("type").and_then(Value::as_str)?;
    let model = item.pointer("/data/fullModel");
    match kind {
        "album" => {
            let album = models::album_view(model?)?;
            Some(RecentContext {
                id: format!("album-{}", album.id), kind: kind.into(), title: album.title, cover: album.cover,
                target_id: Some(album.id), seeds: Vec::new(),
            })
        }
        "playlist" => {
            let playlist = models::playlist_view(model?)?;
            Some(RecentContext {
                id: format!("playlist-{}", playlist.id), kind: kind.into(), title: playlist.title, cover: playlist.cover,
                target_id: Some(playlist.id), seeds: Vec::new(),
            })
        }
        "artist" => {
            let artist = models::artist_view(model?)?;
            Some(RecentContext {
                id: format!("artist-{}", artist.id), kind: kind.into(), title: artist.name, cover: artist.cover,
                target_id: Some(artist.id), seeds: Vec::new(),
            })
        }
        "wave" => {
            let seeds: Vec<String> = item
                .pointer("/data/itemId/seeds")
                .and_then(Value::as_array)
                .into_iter()
                .flatten()
                .filter_map(|s| s.as_str().map(str::to_owned))
                .collect();
            if seeds.is_empty() {
                return None;
            }
            let name = model
                .and_then(|m| models::text_field(m, "name").or_else(|| models::text_field(m, "title")))
                .unwrap_or_else(|| "Волна".into());
            Some(RecentContext {
                id: format!("wave-{}", seeds.join(",")), kind: kind.into(), title: name, cover: None,
                target_id: None, seeds,
            })
        }
        _ => None,
    }
}

fn history_days(result: &Value) -> Vec<HistoryDay> {
    result
        .get("historyTabs")
        .and_then(Value::as_array)
        .into_iter()
        .flatten()
        .map(|day| HistoryDay {
            date: models::text_field(day, "date"),
            groups: day
                .get("items")
                .and_then(Value::as_array)
                .into_iter()
                .flatten()
                .map(|group| {
                    let entries = group
                        .get("tracks")
                        .and_then(Value::as_array)
                        .into_iter()
                        .flatten()
                        .filter(|t| t.get("type").and_then(Value::as_str) == Some("track"));
                    HistoryGroup {
                        context: group.get("context").and_then(recent_context),
                        listens: entries.clone().count(),
                        tracks: entries
                            .filter_map(|t| t.pointer("/data/fullModel").and_then(models::track_view))
                            .collect(),
                    }
                })
                .filter(|g| g.context.is_some() || g.listens > 0)
                .collect(),
        })
        .filter(|d| !d.groups.is_empty())
        .collect()
}

/// Listening history, newest day first, grouped by what each run was played from.
#[tauri::command]
pub async fn history() -> Result<Vec<HistoryDay>, String> {
    let (token, _) = auth::account().await?;
    let result = api::get_query(&token, "music-history", &[("fullModelsCount", "100")]).await?;
    Ok(history_days(&result))
}

#[tauri::command]
pub async fn similar_tracks(track_id: String) -> Result<Vec<TrackView>, String> {
    let (token, _) = auth::account().await?;
    let result = api::get(&token, &format!("tracks/{track_id}/similar")).await?;
    Ok(models::list(result.get("similarTracks"), models::track_view))
}

/// Writers, producers and the like, as Yandex lists them.
#[tauri::command]
pub async fn credits(track_id: String) -> Result<Vec<Credit>, String> {
    let (token, _) = auth::account().await?;
    let result = api::get(&token, &format!("tracks/{track_id}/credits")).await?;
    Ok(result
        .get("credits")
        .and_then(Value::as_array)
        .into_iter()
        .flatten()
        .filter_map(|c| Some(Credit { title: models::text_field(c, "title")?, value: models::text_field(c, "value")? }))
        .collect())
}

/// Prefer a Yandex preview playable in the app, then an external video, then YouTube search.
#[tauri::command]
pub async fn find_clip(
    track_id: String,
    artist: String,
    title: String,
    clip_ids: Option<Vec<u64>>,
) -> Result<Clip, String> {
    let (token, _) = auth::account().await?;
    let mut search = reqwest::Url::parse("https://www.youtube.com/results").map_err(|e| e.to_string())?;
    search.query_pairs_mut().append_pair("search_query", &format!("{artist} {title}"));
    let fallback = search.to_string();
    let mut ids = clip_ids.unwrap_or_default();
    if ids.is_empty() {
        if let Ok(tracks) = catalog::tracks_by_refs(&token, &[track_id.clone()]).await {
            ids = tracks.into_iter().next().map(|track| track.clip_ids).unwrap_or_default();
        }
    }
    if !ids.is_empty() {
        let ids = ids.iter().map(u64::to_string).collect::<Vec<_>>().join(",");
        if let Ok(clips) = api::get_query(&token, "clips", &[("clipIds", &ids)]).await {
            if let Some(url) = clips.as_array().into_iter().flatten().find_map(preview_url) {
                return Ok(Clip { url, found: true, inline: true, fallback });
            }
        }
    }
    if let Ok(supplement) = api::get(&token, &format!("tracks/{track_id}/supplement")).await {
        if let Some(url) = supplement.get("videos").and_then(Value::as_array).into_iter().flatten().find_map(video_link) {
            return Ok(Clip { url, found: true, inline: false, fallback });
        }
    }
    Ok(Clip { url: fallback.clone(), found: false, inline: false, fallback })
}

fn preview_url(clip: &Value) -> Option<String> {
    let preview = clip.get("previewUrl")?.as_str()?;
    let url = match preview.starts_with("//") {
        true => reqwest::Url::parse(&format!("https:{preview}")),
        false => reqwest::Url::parse(preview),
    }.ok()?;
    (url.scheme() == "https" && url.host_str().is_some() && url.username().is_empty() && url.password().is_none())
        .then(|| url.to_string())
}

fn video_link(video: &Value) -> Option<String> {
    if let Some(url) = models::text_field(video, "url").filter(|u| u.starts_with("http")) {
        return Some(url);
    }
    let id = models::text_field(video, "providerVideoId")?;
    match models::text_field(video, "provider")?.to_lowercase().as_str() {
        "youtube" => Some(format!("https://youtu.be/{id}")),
        "vimeo" => Some(format!("https://vimeo.com/{id}")),
        _ => None,
    }
}

/// Opens a link (a video, an artist's profile, concert tickets) in the default browser.
/// Only https: no plain http, files or custom schemes.
#[tauri::command]
pub fn open_url(url: String) -> Result<(), String> {
    let parsed = reqwest::Url::parse(&url).map_err(|e| e.to_string())?;
    let allowed = parsed.scheme() == "https" && parsed.host_str().is_some_and(|h| !h.is_empty());
    if !allowed {
        return Err("Эту ссылку открыть нельзя".into());
    }
    std::process::Command::new("rundll32")
        .args(["url.dll,FileProtocolHandler", parsed.as_str()])
        .spawn()
        .map(|_| ())
        .map_err(|e| e.to_string())
}

// ---------- playlists ----------

/// Tracks of any playlist plus what editing needs (its revision and owner).
#[tauri::command]
pub async fn playlist_page(id: String) -> Result<PlaylistPage, String> {
    let (owner, kind) = id.split_once(':').ok_or("Неверный плейлист")?;
    let (token, _) = auth::account().await?;
    let playlist = api::get(&token, &format!("users/{owner}/playlists/{kind}")).await?;
    let shorts = playlist.get("tracks").and_then(Value::as_array).cloned().unwrap_or_default();
    let embedded: Vec<TrackView> = shorts.iter().filter_map(|s| s.get("track")).filter_map(models::track_view).collect();
    let tracks = if embedded.len() == shorts.len() {
        embedded
    } else {
        crate::catalog::tracks_by_refs(&token, &models::short_refs(&shorts)).await?
    };
    Ok(PlaylistPage {
        tracks,
        revision: playlist.get("revision").and_then(Value::as_u64),
        visibility: models::text_field(&playlist, "visibility"),
        owner_uid: owner.to_owned(),
    })
}

#[tauri::command]
pub async fn create_playlist(title: String, public: bool) -> Result<models::PlaylistView, String> {
    let (token, uid) = auth::account().await?;
    let visibility = if public { "public" } else { "private" };
    let result = api::post_form(
        &token,
        &format!("users/{uid}/playlists/create"),
        &[("title", title.trim().to_owned()), ("visibility", visibility.to_owned())],
    )
    .await?;
    models::playlist_view(&result).ok_or_else(|| BAD_RESPONSE.into())
}

fn own_kind(id: &str, uid: &str) -> Result<String, String> {
    match id.split_once(':') {
        Some((owner, kind)) if owner == uid => Ok(kind.to_owned()),
        _ => Err("Это не твой плейлист".into()),
    }
}

#[tauri::command]
pub async fn rename_playlist(id: String, title: String) -> Result<(), String> {
    let (token, uid) = auth::account().await?;
    let kind = own_kind(&id, &uid)?;
    api::post_form(&token, &format!("users/{uid}/playlists/{kind}/name"), &[("value", title.trim().to_owned())]).await?;
    Ok(())
}

#[tauri::command]
pub async fn set_playlist_public(id: String, public: bool) -> Result<(), String> {
    let (token, uid) = auth::account().await?;
    let kind = own_kind(&id, &uid)?;
    let value = if public { "public" } else { "private" };
    api::post_form(&token, &format!("users/{uid}/playlists/{kind}/visibility"), &[("value", value.to_owned())]).await?;
    Ok(())
}

#[tauri::command]
pub async fn delete_playlist(id: String) -> Result<(), String> {
    let (token, uid) = auth::account().await?;
    let kind = own_kind(&id, &uid)?;
    api::post_form(&token, &format!("users/{uid}/playlists/{kind}/delete"), &[]).await?;
    Ok(())
}

/// Puts the track first in one of the user's playlists.
#[tauri::command]
pub async fn add_to_playlist(id: String, track_id: String, album_id: Option<String>) -> Result<(), String> {
    let (token, uid) = auth::account().await?;
    let kind = own_kind(&id, &uid)?;
    let current = api::get(&token, &format!("users/{uid}/playlists/{kind}")).await?;
    let revision = current.get("revision").and_then(Value::as_u64).unwrap_or(1);
    let mut item = json!({ "id": track_id });
    if let Some(album) = album_id {
        item["albumId"] = json!(album);
    }
    let diff = json!([{ "op": "insert", "at": 0, "tracks": [item] }]).to_string();
    api::post_form(
        &token,
        &format!("users/{uid}/playlists/{kind}/change-relative"),
        &[("diff", diff), ("revision", revision.to_string())],
    )
    .await?;
    Ok(())
}

/// Removes the track at `index`; `revision` must be the playlist's current one. Returns the new one.
#[tauri::command]
pub async fn remove_from_playlist(id: String, index: u64, revision: u64) -> Result<Option<u64>, String> {
    let (token, uid) = auth::account().await?;
    let kind = own_kind(&id, &uid)?;
    let diff = json!([{ "op": "delete", "from": index, "to": index + 1 }]).to_string();
    let updated = api::post_form(
        &token,
        &format!("users/{uid}/playlists/{kind}/change"),
        &[("kind", kind.clone()), ("revision", revision.to_string()), ("diff", diff)],
    )
    .await?;
    Ok(updated.get("revision").and_then(Value::as_u64))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn history_groups_contexts_and_tracks() {
        let result = json!({ "historyTabs": [{ "date": "2026-11-05", "items": [{
            "context": { "type": "wave", "data": { "itemId": { "seeds": ["user:onyourwave"] }, "fullModel": { "name": "Моя волна" } } },
            "tracks": [
                { "type": "track", "data": { "fullModel": { "id": 1, "title": "Song" } } },
                { "type": "track", "data": {} }
            ]
        }]}]});
        let days = history_days(&result);
        assert_eq!(days.len(), 1);
        let group = &days[0].groups[0];
        assert_eq!(group.context.as_ref().map(|c| c.title.as_str()), Some("Моя волна"));
        assert_eq!(group.tracks.len(), 1);
        assert_eq!(group.listens, 2);
    }

    #[test]
    fn history_counts_repeats_without_full_models() {
        let result = json!({"historyTabs": [{"date": "2026-11-06", "items": [{
            "tracks": [{"type":"track"}, {"type":"track"}, {"type":"album"}]
        }]}]});
        let days = history_days(&result);
        assert_eq!(days[0].groups[0].listens, 2);
        assert!(days[0].groups[0].tracks.is_empty());
    }

    #[test]
    fn preview_url_requires_https() {
        assert_eq!(preview_url(&json!({ "previewUrl": "//video.example/1.mp4" })).as_deref(), Some("https://video.example/1.mp4"));
        assert!(preview_url(&json!({ "previewUrl": "file:///clip.mp4" })).is_none());
        assert!(preview_url(&json!({ "previewUrl": "https://user@video.example/clip.mp4" })).is_none());
    }

    #[test]
    fn video_link_prefers_url_then_provider() {
        assert_eq!(video_link(&json!({ "provider": "YouTube", "providerVideoId": "abc" })).as_deref(), Some("https://youtu.be/abc"));
        assert_eq!(video_link(&json!({ "url": "https://vimeo.com/1" })).as_deref(), Some("https://vimeo.com/1"));
        assert!(video_link(&json!({ "provider": "other", "providerVideoId": "x" })).is_none());
    }

    #[test]
    fn only_own_playlists_are_editable() {
        assert_eq!(own_kind("42:3", "42").unwrap(), "3");
        assert!(own_kind("7:3", "42").is_err());
    }

    #[test]
    fn open_url_refuses_anything_but_https() {
        assert!(open_url("http://youtube.com/x".into()).is_err());
        assert!(open_url("file:///C:/Windows/notepad.exe".into()).is_err());
        assert!(open_url("javascript:alert(1)".into()).is_err());
    }
}
