//! Collection actions shared by album, artist and playlist pages.
use serde_json::{json, Value};
use crate::{api, auth, models};

#[tauri::command]
pub async fn collection_items(kind: String) -> Result<Value, String> {
    let (token, uid) = auth::account().await?;
    match kind.as_str() {
        "pin" => {
            let result = api::get(&token, "pins").await?;
            let pins: Vec<_> = result["pins"].as_array().into_iter().flatten().filter_map(|pin| {
                let kind = pin["type"].as_str()?.trim_end_matches("_item");
                let data = &pin["data"];
                let id = match kind {
                    "playlist" => format!("{}:{}", models::id_string(&data["uid"])?, models::id_string(&data["kind"])?),
                    "artist" | "album" => models::id_string(&data["id"])?,
                    _ => return None,
                };
                let cover = data.pointer("/cover/uri").or_else(|| data.pointer("/cover/itemsUri/0")).and_then(Value::as_str);
                Some(json!({ "kind": kind, "id": id, "title": data.get("title").or_else(|| data.get("name")),
                    "cover": models::cover_url(cover) }))
            }).collect();
            Ok(json!(pins))
        }
        "presave" => {
            let result = api::get_query(&token, &format!("users/{uid}/presaves"),
                &[("includeReleased", "false"), ("includeUpcoming", "true")]).await?;
            Ok(json!(models::list(result.get("upcomingAlbums"), models::album_view)))
        }
        "album" | "playlist" => {
            let result = api::get(&token, &format!("users/{uid}/likes/{kind}s")).await?;
            let ids: Vec<_> = result.as_array().into_iter().flatten().filter_map(|item| {
                if kind == "album" {
                    models::id_string(&item["album"]["id"]).or_else(|| models::id_string(&item["id"]))
                } else {
                    let p = &item["playlist"];
                    Some(format!("{}:{}", models::id_string(&p["uid"])?, models::id_string(&p["kind"])?))
                }
            }).collect();
            Ok(json!(ids))
        }
        _ => Err("Неизвестный раздел коллекции".into()),
    }
}

#[tauri::command]
pub async fn change_collection(action: String, kind: String, id: String, enabled: bool) -> Result<(), String> {
    let (token, uid) = auth::account().await?;
    match (action.as_str(), kind.as_str()) {
        ("like", "album" | "playlist") => {
            let operation = if enabled { "add-multiple" } else { "remove" };
            let field = if kind == "album" { "album-ids" } else { "playlist-ids" };
            api::post_form(&token, &format!("users/{uid}/likes/{kind}s/{operation}"), &[(field, id)]).await?;
        }
        ("presave", "album") => {
            let operation = if enabled { "add" } else { "remove" };
            let mut form = vec![("albumId", id)];
            if enabled { form.push(("likeAfterRelease", "true".into())); }
            api::post_form(&token, &format!("users/{uid}/presaves/{operation}"), &form).await?;
        }
        ("pin", "artist" | "album" | "playlist") => {
            let number = |s: &str| s.parse::<u64>().map(Value::from).unwrap_or_else(|_| Value::from(s));
            let body = if kind == "playlist" {
                let (owner, list) = id.split_once(':').ok_or("Неверный плейлист")?;
                json!({ "uid": number(owner), "kind": number(list) })
            } else { json!({ "id": number(&id) }) };
            api::update_pin(&token, &kind, &body, enabled).await?;
        }
        _ => return Err("Неизвестное действие с коллекцией".into()),
    }
    Ok(())
}
