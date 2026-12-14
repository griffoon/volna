//! Update checks and verified NSIS downloads from Volna's GitHub releases.

use std::fs;
use std::path::{Path, PathBuf};

use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};
use tauri::{AppHandle, Emitter, Manager};

const LATEST: &str = "https://api.github.com/repos/griffoon/volna/releases/latest";
/// Files are only taken from this project's own releases.
const ASSET_PREFIX: &str = "https://github.com/griffoon/volna/releases/download/";
const AGENT: &str = concat!("Volna/", env!("CARGO_PKG_VERSION"), " (updater)");
const FILES: [&str; 2] = ["volna.exe", "WebView2Loader.dll"];
const OLD: &str = "old";
const SETUP: &str = "Volna-Windows-x64-setup.exe";
const MAX_INSTALLER_SIZE: u64 = 128 * 1024 * 1024;
static INSTALL: tokio::sync::Mutex<()> = tokio::sync::Mutex::const_new(());
const CHANGELOG: &str = include_str!("../CHANGELOG.md");

#[derive(Deserialize)]
struct Release {
    tag_name: String,
    body: Option<String>,
    html_url: String,
    assets: Vec<Asset>,
}

#[derive(Deserialize)]
struct Asset {
    name: String,
    size: u64,
    browser_download_url: String,
    /// "sha256:<hex>", reported by GitHub for release assets.
    digest: Option<String>,
}

#[derive(Serialize, Clone)]
#[serde(rename_all = "camelCase")]
pub struct UpdateInfo {
    pub version: String,
    pub current: String,
    pub notes: String,
    pub page: String,
    pub size: u64,
    pub portable: bool,
}

/// "v0.3.10" → [0, 3, 10]; anything after the first non-digit in a part is dropped.
fn parse(version: &str) -> Vec<u64> {
    version
        .trim_start_matches(['v', 'V'])
        .split('.')
        .map(|part| part.chars().take_while(char::is_ascii_digit).collect::<String>().parse().unwrap_or(0))
        .collect()
}

fn is_newer(candidate: &str, current: &str) -> bool {
    parse(candidate) > parse(current)
}

fn client() -> Result<reqwest::Client, String> {
    reqwest::Client::builder().user_agent(AGENT).timeout(std::time::Duration::from_secs(120)).build().map_err(|e| e.to_string())
}

async fn latest() -> Result<Release, String> {
    let response = client()?.get(LATEST).header("Accept", "application/vnd.github+json").send().await.map_err(|e| e.to_string())?;
    if !response.status().is_success() {
        return Err(format!("GitHub: HTTP {}", response.status()));
    }
    response.json().await.map_err(|e| e.to_string())
}

fn setup_asset(release: &Release) -> Option<&Asset> {
    let expected = format!("{ASSET_PREFIX}{}/{SETUP}", release.tag_name);
    release.assets.iter().find(|asset| {
        asset.name == SETUP && asset.browser_download_url == expected
            && (1..=MAX_INSTALLER_SIZE).contains(&asset.size)
    })
}

fn portable() -> Result<bool, String> {
    let exe = std::env::current_exe().map_err(|e| e.to_string())?;
    let directory = exe.parent().ok_or("Нет папки программы")?;
    Ok(!directory.join("uninstall.exe").is_file())
}

fn can_install(release: &str, current: &str, portable: bool) -> bool {
    is_newer(release, current) || (portable && parse(release) == parse(current))
}

/// Offers the setup file for updates, and for switching the current portable version to NSIS.
#[tauri::command]
pub async fn check_update() -> Result<Option<UpdateInfo>, String> {
    let release = latest().await?;
    let current = env!("CARGO_PKG_VERSION");
    let portable = portable()?;
    if !can_install(&release.tag_name, current, portable) {
        return Ok(None);
    }
    let asset = setup_asset(&release).ok_or("В выпуске нет установщика Windows")?;
    Ok(Some(UpdateInfo {
        version: release.tag_name.trim_start_matches('v').to_owned(),
        current: current.to_owned(),
        notes: release.body.clone().unwrap_or_default(),
        page: release.html_url.clone(),
        size: asset.size,
        portable,
    }))
}

/// Runs the verified installer after the user selects Install or Update.
#[tauri::command]
pub async fn install_update(app: AppHandle, version: String) -> Result<(), String> {
    let _install = INSTALL.try_lock().map_err(|_| "Установщик уже загружается")?;
    let release = latest().await?;
    let portable = portable()?;
    if release.tag_name.trim_start_matches('v') != version {
        return Err("Появился другой выпуск. Проверьте обновления снова.".into());
    }
    if !can_install(&release.tag_name, env!("CARGO_PKG_VERSION"), portable) {
        return Err("Уже установлена актуальная версия".into());
    }
    let asset = setup_asset(&release).ok_or("В выпуске нет установщика Windows")?;
    let bytes = download(&app, asset).await?;
    verify(&bytes, asset)?;
    let dir = app.path().app_cache_dir().map_err(|e| e.to_string())?.join("updates");
    fs::create_dir_all(&dir).map_err(|e| e.to_string())?;
    let installer = dir.join(format!("Volna-{}-setup.exe", uuid::Uuid::new_v4()));
    fs::write(&installer, bytes).map_err(|e| e.to_string())?;
    let mut process = std::process::Command::new(&installer);
    if !portable {
        process.args(["/P", "/R", "/UPDATE"]);
    }
    if let Err(error) = process.spawn() {
        let _ = fs::remove_file(installer);
        return Err(format!("Не удалось открыть установщик: {error}"));
    }
    let _ = app.emit("update-progress", 1.0);
    crate::tray::quit(&app);
    Ok(())
}

async fn download(app: &AppHandle, asset: &Asset) -> Result<Vec<u8>, String> {
    let mut response = client()?.get(&asset.browser_download_url).send().await.map_err(|e| e.to_string())?;
    if !response.status().is_success() {
        return Err(format!("загрузка: HTTP {}", response.status()));
    }
    let mut data = Vec::with_capacity(asset.size as usize);
    let mut last = 0.0;
    while let Some(chunk) = response.chunk().await.map_err(|e| e.to_string())? {
        if data.len() as u64 + chunk.len() as u64 > asset.size {
            return Err("Размер установщика не совпал".into());
        }
        data.extend_from_slice(&chunk);
        let share = data.len() as f64 / asset.size.max(1) as f64;
        if share - last > 0.02 {
            last = share;
            let _ = app.emit("update-progress", share.min(0.99));
        }
    }
    Ok(data)
}

fn verify(bytes: &[u8], asset: &Asset) -> Result<(), String> {
    if bytes.len() as u64 != asset.size {
        return Err("Установщик скачался не целиком".into());
    }
    let expected = asset.digest.as_deref()
        .and_then(|digest| digest.strip_prefix("sha256:"))
        .ok_or("GitHub не опубликовал контрольную сумму установщика")?;
    let actual = hex::encode(Sha256::digest(bytes));
    if !actual.eq_ignore_ascii_case(expected) {
        return Err("Контрольная сумма установщика не совпала".into());
    }
    Ok(())
}

fn old_path(path: &Path) -> PathBuf {
    let mut name = path.file_name().unwrap_or_default().to_os_string();
    name.push(".");
    name.push(OLD);
    path.with_file_name(name)
}

/// Removes what the last update set aside. Called at start, when the old exe is no longer running.
pub fn cleanup() {
    let Some(dir) = std::env::current_exe().ok().and_then(|p| p.parent().map(Path::to_owned)) else { return };
    for name in FILES {
        let _ = fs::remove_file(old_path(&dir.join(name)));
    }
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub struct WhatsNew {
    pub version: String,
    pub notes: String,
}

/// This version and its part of the built-in CHANGELOG («Что нового» after an update).
#[tauri::command]
pub fn whats_new() -> WhatsNew {
    let version = env!("CARGO_PKG_VERSION");
    WhatsNew { version: version.to_owned(), notes: section(CHANGELOG, version) }
}

fn section(changelog: &str, version: &str) -> String {
    let header = format!("## v{version}");
    let mut lines = changelog.lines().skip_while(|l| !l.starts_with(&header));
    lines.next();
    lines.take_while(|l| !l.starts_with("## ")).collect::<Vec<_>>().join("\n").trim().to_owned()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn versions_compare_by_number() {
        assert!(is_newer("v0.3.1", "0.3.0"));
        assert!(is_newer("v0.10.0", "0.9.9"));
        assert!(!is_newer("v0.3.0", "0.3.0"));
        assert!(!is_newer("v0.2.9", "0.3.0"));
    }

    #[test]
    fn changelog_section_is_found() {
        let text = "# Изменения\n\n## v0.3.0 — C1PH0N1C\n\n- one\n- two\n\n## v0.2.3\n\n- old\n";
        assert_eq!(section(text, "0.3.0"), "- one\n- two");
        assert_eq!(section(text, "9.9.9"), "");
    }

    #[test]
    fn portable_can_switch_to_same_version_installer() {
        assert!(can_install("v0.14.2", "0.14.2", true));
        assert!(!can_install("v0.14.2", "0.14.2", false));
        assert!(!can_install("v0.14.1", "0.14.2", true));
    }

    #[test]
    fn verify_rejects_a_wrong_digest() {
        let asset = Asset {
            name: SETUP.into(),
            size: 3,
            browser_download_url: String::new(),
            digest: Some(format!("sha256:{}", "0".repeat(64))),
        };
        assert!(verify(b"abc", &asset).is_err());
        assert!(verify(b"abc", &Asset {
            name: SETUP.into(),
            size: 3,
            browser_download_url: String::new(),
            digest: None,
        }).is_err());
        let ok = Asset { digest: Some(format!("sha256:{}", hex::encode(Sha256::digest(b"abc")))), ..asset };
        assert!(verify(b"abc", &ok).is_ok());
    }
}
