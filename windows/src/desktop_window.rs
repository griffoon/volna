//! Window geometry for the collapsible sidebar and the square mini-player.
use std::time::Duration;

use tauri::utils::config::WindowEffectsConfig;
use tauri::{AppHandle, LogicalSize, Manager, PhysicalPosition, PhysicalSize, Size, WebviewWindow};
use tokio::sync::Mutex;

const DESKTOP_MIN_WIDTH: f64 = 360.0;
const DESKTOP_MIN_HEIGHT: f64 = 600.0;
const SIDEBAR_DELTA: f64 = 234.0;
const MINI_DEFAULT: f64 = 264.0;
const MINI_MIN: f64 = 220.0;
const MINI_MAX: f64 = 420.0;

#[derive(Default)]
pub struct DesktopWindow(Mutex<Option<WindowMode>>);

#[derive(Clone, Copy)]
struct WindowMode {
    position: PhysicalPosition<i32>,
    size: PhysicalSize<u32>,
    maximized: bool,
    fullscreen: bool,
}

impl WindowMode {
    fn restore(self, window: &WebviewWindow) -> tauri::Result<()> {
        window.set_max_size(None::<Size>)?;
        window.set_min_size(Some(LogicalSize::new(DESKTOP_MIN_WIDTH, DESKTOP_MIN_HEIGHT)))?;
        window.set_always_on_top(false)?;
        window.set_decorations(true)?;
        if let Some(config) = window.config().app.windows.iter().find(|entry| entry.label == window.label()) {
            window.set_shadow(config.shadow)?;
            window.set_effects(config.window_effects.clone())?;
        }
        window.set_resizable(true)?;
        window.set_maximizable(true)?;
        window.set_size(self.size)?;
        window.set_position(self.position)?;
        if self.maximized {
            window.maximize()?;
        }
        if self.fullscreen {
            window.set_fullscreen(true)?;
        }
        Ok(())
    }
}

#[tauri::command]
pub async fn set_mini_player(app: AppHandle, enable: bool, floating: bool) -> Result<(), String> {
    let window = app.get_webview_window("main").ok_or("Окно не найдено")?;
    let state = app.state::<DesktopWindow>();
    let mut mode = state.0.lock().await;
    let change = (|| -> tauri::Result<()> {
        match (enable, *mode) {
            (true, None) => {
                let fullscreen = window.is_fullscreen()?;
                let maximized = window.is_maximized()?;
                if fullscreen {
                    window.set_fullscreen(false)?;
                }
                if maximized {
                    window.unmaximize()?;
                }
                let previous = WindowMode {
                    size: window.inner_size()?,
                    position: window.outer_position()?,
                    maximized,
                    fullscreen,
                };
                *mode = Some(previous);
                window.set_decorations(false)?;
                // Leave the corners outside the WebView's rounded mini-player transparent.
                window.set_shadow(false)?;
                window.set_effects(None::<WindowEffectsConfig>)?;
                window.set_maximizable(false)?;
                // The WebView resize handle changes both dimensions together.
                window.set_resizable(false)?;
                window.set_min_size(Some(LogicalSize::new(MINI_MIN, MINI_MIN)))?;
                window.set_max_size(Some(LogicalSize::new(MINI_MAX, MINI_MAX)))?;
                let side = LogicalSize::new(MINI_DEFAULT, MINI_DEFAULT);
                let physical = side.to_physical::<i32>(window.scale_factor()?);
                let mut position = previous.position;
                position.x += previous.size.width as i32 - physical.width;
                if let Some(monitor) = window.current_monitor()? {
                    let area = monitor.work_area();
                    position.x = position.x.clamp(
                        area.position.x,
                        area.position.x + (area.size.width as i32 - physical.width).max(0),
                    );
                    position.y = position.y.clamp(
                        area.position.y,
                        area.position.y + (area.size.height as i32 - physical.height).max(0),
                    );
                }
                window.set_size(side)?;
                window.set_position(position)?;
                window.set_always_on_top(floating)?;
            }
            (false, Some(previous)) => {
                previous.restore(&window)?;
                *mode = None;
            }
            _ => {}
        }
        Ok(())
    })();
    if let Err(error) = change {
        if enable {
            if let Some(previous) = *mode {
                if previous.restore(&window).is_ok() {
                    *mode = None;
                }
            }
        }
        return Err(error.to_string());
    }
    Ok(())
}

#[tauri::command]
pub async fn set_mini_floating(app: AppHandle, floating: bool) -> Result<(), String> {
    let window = app.get_webview_window("main").ok_or("Окно не найдено")?;
    let state = app.state::<DesktopWindow>();
    let mode = state.0.lock().await;
    if mode.is_some() {
        window.set_always_on_top(floating).map_err(|error| error.to_string())?;
    }
    Ok(())
}

#[tauri::command]
pub async fn resize_mini_player(app: AppHandle, side: f64) -> Result<(), String> {
    let side = side.is_finite().then(|| side.clamp(MINI_MIN, MINI_MAX)).ok_or("Некорректный размер окна")?;
    let window = app.get_webview_window("main").ok_or("Окно не найдено")?;
    let state = app.state::<DesktopWindow>();
    let mode = state.0.lock().await;
    if mode.is_some() {
        window.set_size(LogicalSize::new(side, side)).map_err(|error| error.to_string())?;
    }
    Ok(())
}

#[tauri::command]
pub async fn resize_window_delta(app: AppHandle, delta_w: f64, min_w: f64) -> Result<(), String> {
    if !delta_w.is_finite() || !min_w.is_finite() {
        return Err("Некорректный размер окна".into());
    }
    let window = app.get_webview_window("main").ok_or("Окно не найдено")?;
    let state = app.state::<DesktopWindow>();
    let mode = state.0.lock().await;
    if mode.is_some() || window.is_fullscreen().unwrap_or(false) || window.is_maximized().unwrap_or(false) {
        return Ok(());
    }

    let resize = || -> tauri::Result<(PhysicalSize<u32>, u32)> {
        let scale = window.scale_factor()?;
        let size = window.inner_size()?;
        let left = window.outer_position()?.x;
        let frame = window.outer_size()?.width.saturating_sub(size.width);
        let available = window.current_monitor()?.map(|monitor| {
            let area = monitor.work_area();
            let right = i64::from(area.position.x) + i64::from(area.size.width);
            (right - i64::from(left) - i64::from(frame)).max(0) as u32
        });
        let width = sidebar_width(size.width, scale, delta_w, min_w, available);
        Ok((size, width))
    };
    let (initial, target) = resize().map_err(|error| error.to_string())?;
    if initial.width == target {
        return Ok(());
    }
    let started = tokio::time::Instant::now();
    let duration = Duration::from_millis(220);
    loop {
        if window.is_fullscreen().unwrap_or(false) || window.is_maximized().unwrap_or(false) {
            break;
        }
        let fraction = (started.elapsed().as_secs_f64() / duration.as_secs_f64()).min(1.0);
        let ease = fraction * fraction * (3.0 - 2.0 * fraction);
        let width = (f64::from(initial.width) + (f64::from(target) - f64::from(initial.width)) * ease).round() as u32;
        window.set_size(PhysicalSize::new(width, initial.height)).map_err(|error| error.to_string())?;
        if fraction == 1.0 {
            break;
        }
        tokio::time::sleep(Duration::from_millis(16)).await;
    }
    Ok(())
}

fn sidebar_width(current: u32, scale: f64, delta: f64, minimum: f64, available: Option<u32>) -> u32 {
    let minimum = (minimum.max(DESKTOP_MIN_WIDTH) * scale).ceil() as u32;
    let target = (f64::from(current) + delta.clamp(-SIDEBAR_DELTA, SIDEBAR_DELTA) * scale).round() as u32;
    let limit = match available {
        // If the window already extends past the edge, keep the left edge and do not grow it.
        Some(width) if delta > 0.0 => width.max(current),
        Some(width) => width,
        None => u32::MAX,
    };
    target.min(limit).max(minimum)
}

#[cfg(test)]
mod tests {
    use super::sidebar_width;

    #[test]
    fn sidebar_keeps_left_edge_and_respects_work_area_at_high_dpi() {
        assert_eq!(sidebar_width(1770, 1.5, -234.0, 726.0, Some(1900)), 1419);
        assert_eq!(sidebar_width(1500, 1.5, 234.0, 726.0, Some(1620)), 1620);
        assert_eq!(sidebar_width(1500, 1.5, 234.0, 726.0, Some(1400)), 1500);
        assert_eq!(sidebar_width(1250, 1.5, -234.0, 726.0, Some(1900)), 1089);
    }
}
