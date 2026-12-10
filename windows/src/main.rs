#![cfg_attr(not(debug_assertions), windows_subsystem = "windows")]

mod analysis;
mod api;
mod auth;
mod catalog;
mod collection;
mod eq;
mod extras;
mod feed;
mod lyrics;
mod media;
mod models;
mod player;
mod reverb;
mod stream;
mod tray;
mod update;
mod vocals;
mod wave;
mod ynison;

use std::sync::Mutex;

use auth::Session;
use player::Player;
use tauri::{AppHandle, Emitter, LogicalPosition, LogicalSize, Manager, Size};

#[derive(Default)]
struct SavedWindowRect(Mutex<Option<WindowMode>>);

#[derive(Clone, Copy)]
struct WindowMode {
    position: tauri::PhysicalPosition<i32>,
    size: tauri::PhysicalSize<u32>,
    maximized: bool,
    fullscreen: bool,
    sidebar_hidden: bool,
}

impl WindowMode {
    fn restore(self, window: &tauri::WebviewWindow) -> tauri::Result<()> {
        window.set_max_size(None::<Size>)?;
        let min_width = if self.sidebar_hidden { 492.0 } else { 726.0 };
        window.set_min_size(Some(Size::Logical(LogicalSize::new(min_width, 600.0))))?;
        window.set_always_on_top(false)?;
        window.set_decorations(true)?;
        window.set_size(self.size)?;
        window.set_position(self.position)?;
        if self.maximized { window.maximize()?; }
        if self.fullscreen { window.set_fullscreen(true)?; }
        Ok(())
    }
}

#[tauri::command]
async fn current_session() -> Result<Option<Session>, String> {
    auth::current_session().await
}

/// A track resolved and downloaded ahead of time, so switching to it starts at once.
struct Prepared {
    track_id: String,
    quality: String,
    source: stream::StreamSource,
    input: player::Source,
}

#[derive(Default)]
struct Preloaded(Mutex<Option<Prepared>>);

#[derive(Default)]
struct PlaybackRequests(Mutex<(u64, u64)>);

/// Stream link plus the audio itself: a decrypted temp file, or the bytes of a direct link.
async fn prepare(track_id: &str, quality: &str) -> Result<(stream::StreamSource, player::Source), String> {
    let (token, _) = auth::account().await?;
    let source = stream::resolve(&token, track_id, stream::Quality::parse(quality)).await?;
    let input = if source.local {
        player::Source::File(source.location.clone().into())
    } else {
        let data = api::download_bytes(&source.location).await?;
        player::Source::Bytes { data, ext: stream::extension(&source.codec).to_owned() }
    };
    Ok((source, input))
}

fn lock_preloaded(app: &AppHandle) -> std::sync::MutexGuard<'_, Option<Prepared>> {
    app.state::<Preloaded>().inner().0.lock().unwrap_or_else(|p| p.into_inner())
}

/// Resolves the stream (or takes the preloaded one), loads it into the player and starts it.
#[tauri::command]
async fn play_track(app: AppHandle, track_id: String, quality: String, fade_seconds: Option<f64>) -> Result<stream::StreamSource, String> {
    let requests = app.state::<PlaybackRequests>();
    let ticket = {
        let mut ids = requests.0.lock().unwrap_or_else(|p| p.into_inner());
        ids.0 += 1;
        ids.0
    };
    let ready = {
        let mut slot = lock_preloaded(&app);
        match slot.take() {
            Some(p) if p.track_id == track_id && p.quality == quality => Some(p),
            other => {
                *slot = other;
                None
            }
        }
    };
    let (source, input) = match ready {
        Some(prepared) => (prepared.source, prepared.input),
        None => prepare(&track_id, &quality).await?,
    };
    let ids = requests.0.lock().unwrap_or_else(|p| p.into_inner());
    if ids.0 != ticket { return Err("Трек уже сменился".into()); }
    app.state::<Player>().load(input.clone(), fade_seconds.unwrap_or(0.0))?;
    vocals::track_changed(&app, input);
    Ok(source)
}

/// Gets the next track ready while this one plays (PlayerEngine.preloadNext).
#[tauri::command]
async fn preload_track(app: AppHandle, track_id: String, quality: String) -> Result<(), String> {
    let requests = app.state::<PlaybackRequests>();
    let ticket = {
        let mut ids = requests.0.lock().unwrap_or_else(|p| p.into_inner());
        ids.1 += 1;
        ids.1
    };
    if lock_preloaded(&app).as_ref().is_some_and(|p| p.track_id == track_id && p.quality == quality) {
        return Ok(());
    }
    let (source, input) = prepare(&track_id, &quality).await?;
    let ids = requests.0.lock().unwrap_or_else(|p| p.into_inner());
    if ids.1 != ticket { return Ok(()); }
    *lock_preloaded(&app) = Some(Prepared { track_id, quality, source, input });
    Ok(())
}

/// Reports a listen to play-audio. The start report has played 0; the end report has the seconds heard.
#[tauri::command]
async fn report_listen(
    track_id: String,
    album_id: Option<String>,
    duration_ms: u64,
    from: String,
    play_id: String,
    played: f64,
    position: f64,
) -> Result<(), String> {
    let (token, uid) = auth::account().await?;
    let listen = api::Listen {
        track_id: &track_id,
        album_id: album_id.as_deref(),
        duration_ms,
        from: &from,
        play_id: &play_id,
        played,
        position,
    };
    api::play_audio(&token, &uid, &listen).await
}

#[tauri::command]
fn set_playing(app: AppHandle, playing: bool) {
    app.state::<Player>().set_playing(playing);
}

#[tauri::command]
fn set_speed(app: AppHandle, speed: f32) -> Result<(), String> {
    app.state::<Player>().set_speed(speed)
}

#[tauri::command]
fn set_reverb(app: AppHandle, amount: f32) {
    app.state::<Player>().set_reverb(amount);
}

#[tauri::command]
fn set_eq(app: AppHandle, gains: Vec<f32>) {
    app.state::<Player>().set_eq(&gains);
}

#[tauri::command]
fn set_normalization_gain(app: AppHandle, gain: f32) {
    app.state::<Player>().set_normalization_gain(gain);
}

#[tauri::command]
fn set_volume(app: AppHandle, volume: f32) {
    app.state::<Player>().set_volume(volume);
}

#[tauri::command]
fn seek(app: AppHandle, seconds: f64) -> Result<(), String> {
    app.state::<Player>().seek(seconds)
}

#[tauri::command]
fn playback_status(app: AppHandle) -> player::Status {
    app.state::<Player>().status()
}

#[tauri::command]
async fn login_with_token(token: String) -> Result<Session, String> {
    auth::login_with_token(token.trim()).await
}

/// Async on purpose: a sync command runs on the main thread, and creating a webview there
/// blocks the event loop on Windows. The login page then never loads and the window won't close.
#[tauri::command]
async fn start_login(app: AppHandle) -> Result<(), String> {
    auth::open_login(&app)
}

#[tauri::command]
fn auth_url() -> String {
    auth::auth_url().to_owned()
}

#[tauri::command]
fn open_auth_browser() -> Result<(), String> {
    extras::open_url(auth::auth_url().to_owned())
}

#[tauri::command]
async fn set_mini_player(app: AppHandle, enable: bool, floating: bool, sidebar_hidden: bool) -> Result<(), String> {
    let window = app.get_webview_window("main").ok_or("Окно не найдено")?;
    let state = app.state::<SavedWindowRect>();
    let mut saved = state.0.lock().unwrap_or_else(|p| p.into_inner());
    let mut change = || -> tauri::Result<()> {
        if enable && saved.is_none() {
            let fullscreen = window.is_fullscreen()?;
            let maximized = window.is_maximized()?;
            if fullscreen { window.set_fullscreen(false)?; }
            if maximized { window.unmaximize()?; }
            let previous = WindowMode {
                position: window.outer_position()?, size: window.inner_size()?,
                maximized, fullscreen, sidebar_hidden,
            };
            *saved = Some(previous);
            let mini = LogicalSize::new(264.0, 264.0);
            window.set_decorations(false)?;
            window.set_min_size(Some(Size::Logical(mini)))?;
            window.set_max_size(Some(Size::Logical(mini)))?;
            window.set_size(mini)?;
            let scale = window.scale_factor()?;
            let pos = previous.position.to_logical::<f64>(scale);
            let width = previous.size.to_logical::<f64>(scale).width;
            window.set_position(LogicalPosition::new(pos.x + width - mini.width, pos.y))?;
            window.set_always_on_top(floating)?;
        } else if !enable {
            if let Some(previous) = *saved {
                previous.restore(&window)?;
                *saved = None;
            }
        }
        Ok(())
    };
    if let Err(error) = change() {
        if enable {
            if let Some(previous) = *saved {
                if previous.restore(&window).is_ok() { *saved = None; }
            }
        }
        return Err(error.to_string());
    }
    Ok(())
}

#[tauri::command]
fn set_mini_floating(app: AppHandle, floating: bool) -> Result<(), String> {
    let window = app.get_webview_window("main").ok_or("Окно не найдено")?;
    window.set_always_on_top(floating).map_err(|e| e.to_string())
}

#[tauri::command]
fn resize_window_delta(app: AppHandle, delta_w: f64, min_w: f64) -> Result<(), String> {
    let window = app.get_webview_window("main").ok_or("Окно не найдено")?;
    if window.is_fullscreen().unwrap_or(false) || window.is_maximized().unwrap_or(false) {
        return Ok(());
    }
    let scale = window.scale_factor().unwrap_or(1.0);
    let current = window
        .inner_size()
        .map(|s| s.to_logical::<f64>(scale))
        .unwrap_or(LogicalSize::new(1180.0, 760.0));
    if delta_w < 0.0 {
        let _ = window.set_min_size(Some(Size::Logical(LogicalSize::new(min_w, 600.0))));
    }
    let target_w = (current.width + delta_w).max(min_w);
    let _ = window.set_size(Size::Logical(LogicalSize::new(target_w, current.height)));
    if delta_w > 0.0 {
        let _ = window.set_min_size(Some(Size::Logical(LogicalSize::new(min_w, 600.0))));
    }
    Ok(())
}

#[tauri::command]
fn quit_app(app: AppHandle) {
    tray::quit(&app);
}

#[tauri::command]
async fn logout(app: AppHandle) -> Result<(), String> {
    auth::forget_token()?;
    if let Some(window) = app.get_webview_window(auth::LOGIN_LABEL) {
        let _ = window.close();
    }
    {
        let requests = app.state::<PlaybackRequests>();
        let mut ids = requests.0.lock().unwrap_or_else(|p| p.into_inner());
        ids.0 += 1;
        ids.1 += 1;
    }
    ynison::stop(&app).await;
    *lock_preloaded(&app) = None;
    *app.state::<wave::Wave>().lock().unwrap_or_else(|p| p.into_inner()) = Default::default();
    vocals::clear(&app);
    app.state::<Player>().stop()?;
    tray::set_tray_track(app.clone(), None);
    media::clear(&app);
    app.emit("session-changed", Option::<Session>::None).map_err(|e| e.to_string())
}

/// Flag the updater passes to the new copy: wait for the old one to quit first, or the
/// single-instance check would hand over to it and close.
const AFTER_UPDATE: &str = "--after-update";

fn main() {
    if std::env::args().any(|a| a == AFTER_UPDATE) {
        std::thread::sleep(std::time::Duration::from_millis(1800));
    }
    tauri::Builder::default()
        // A second start (shortcut, double click) shows the running copy instead.
        .plugin(tauri_plugin_single_instance::init(|app, _args, _cwd| tray::show_window(app)))
        .on_window_event(tray::on_window_event)
        .setup(|app| {
            update::cleanup();
            if let Err(e) = tray::init(app.handle()) {
                eprintln!("[tray] {e}");
            }
            // Opening the audio device can fail (no output); that is a startup error, not a crash later.
            app.manage(Player::start()?);
            app.manage(wave::Wave::default());
            app.manage(Preloaded::default());
            app.manage(PlaybackRequests::default());
            app.manage(SavedWindowRect::default());
            app.manage(vocals::Vocals::default());
            app.manage(ynison::Ynison::default());
            analysis::start(app.handle().clone());
            if let Err(e) = media::init(app.handle()) {
                eprintln!("[media] no media keys: {e}");
            }
            Ok(())
        })
        .invoke_handler(tauri::generate_handler![
            current_session,
            start_login,
            auth_url,
            open_auth_browser,
            set_mini_player,
            set_mini_floating,
            resize_window_delta,
            login_with_token,
            logout,
            play_track,
            preload_track,
            set_playing,
            set_volume,
            set_normalization_gain,
            set_eq,
            set_speed,
            set_reverb,
            vocals::vocals_state,
            vocals::vocals_install,
            vocals::set_vocal_cut,
            seek,
            playback_status,
            report_listen,
            catalog::liked_tracks,
            catalog::playlists,
            catalog::playlist_tracks,
            catalog::album,
            catalog::artist,
            catalog::search,
            catalog::genre_trees,
            catalog::genre,
            collection::collection_items,
            collection::change_collection,
            catalog::search_suggest,
            catalog::set_like,
            catalog::dislike,
            catalog::cover_data,
            feed::home_feed,
            feed::albums,
            catalog::tracks,
            catalog::artist_tracks,
            catalog::liked_artist_ids,
            catalog::set_artist_like,
            ynison::ynison_start,
            ynison::ynison_snapshot,
            ynison::ynison_pause,
            ynison::ynison_skip,
            extras::history,
            extras::similar_tracks,
            extras::credits,
            extras::find_clip,
            extras::open_url,
            extras::playlist_page,
            extras::create_playlist,
            extras::rename_playlist,
            extras::set_playlist_public,
            extras::delete_playlist,
            extras::add_to_playlist,
            extras::remove_from_playlist,
            wave::wave_start,
            wave::wave_more,
            wave::wave_feedback,
            wave::wave_characters,
            wave::wave_last,
            wave::wave_settings,
            lyrics::get_lyrics,
            media::media_update,
            tray::set_close_to_tray,
            tray::set_tray_track,
            update::check_update,
            update::install_update,
            update::whats_new,
            quit_app
        ])
        .run(tauri::generate_context!())
        .expect("failed to run Volna");
}
