//! Yandex OAuth uses the default browser. Only a verified token is saved to Credential Manager.

use std::sync::Mutex;

use serde::Serialize;
use url::Url;

use crate::api;

const SERVICE: &str = "dev.volna.desktop";
const LEGACY_SERVICE: &str = "dev.ciphonic.desktop";
const ACCOUNT: &str = "oauth-token";
/// Client id of the official Yandex Music app; the only one allowed to read the music API.
const AUTH_URL: &str =
    "https://oauth.yandex.ru/authorize?response_type=token&client_id=23cabbbdc6cd418abb4b39c32c41195d";

pub fn auth_url() -> &'static str {
    AUTH_URL
}

/// Extracts `access_token` from either a full OAuth redirect URL or a raw pasted token.
fn extract_token(raw: &str) -> Option<String> {
    let text = raw.trim();
    let token = if let Ok(url) = Url::parse(text) {
        if url.scheme() != "https" && url.scheme() != "http" {
            return None;
        }
        url::form_urlencoded::parse(url.fragment()?.as_bytes())
            .find_map(|(key, value)| (key == "access_token").then(|| value.into_owned()))?
    } else {
        text.to_owned()
    };
    (!token.is_empty() && token.bytes().all(|b| b.is_ascii_alphanumeric() || b"-._~+/=".contains(&b)))
        .then_some(token)
}

/// Token and uid of the signed-in account, so calls don't re-check account/status each time.
static ACCOUNT_CACHE: Mutex<Option<(String, String)>> = Mutex::new(None);

fn cache_account(token: &str, uid: &str) -> Result<bool, String> {
    let mut cache = ACCOUNT_CACHE.lock().unwrap_or_else(|p| p.into_inner());
    if stored_token()?.as_deref() != Some(token) {
        return Ok(false);
    }
    *cache = Some((token.to_owned(), uid.to_owned()));
    Ok(true)
}

/// Token plus uid for calls that need the account; verified once per token.
pub async fn account() -> Result<(String, String), String> {
    let token = {
        let cache = ACCOUNT_CACHE.lock().unwrap_or_else(|p| p.into_inner());
        let token = stored_token()?.ok_or("Нужен вход")?;
        if let Some((known, uid)) = cache.as_ref() {
            if known == &token {
                return Ok((token, uid.clone()));
            }
        }
        token
    };
    let session = api::verify(&token).await?;
    if cache_account(&token, &session.uid)? {
        Ok((token, session.uid))
    } else {
        Err("Вход изменился".into())
    }
}

#[derive(Serialize, Clone, Debug)]
#[serde(rename_all = "camelCase")]
pub struct Session {
    pub uid: String,
    pub login: Option<String>,
    pub display_name: Option<String>,
    pub has_plus: bool,
}

fn entry() -> Result<keyring::Entry, String> {
    credential(SERVICE)
}

fn credential(service: &str) -> Result<keyring::Entry, String> {
    keyring::Entry::new(service, ACCOUNT).map_err(|e| e.to_string())
}

pub fn stored_token() -> Result<Option<String>, String> {
    match entry()?.get_password() {
        Ok(token) if !token.is_empty() => Ok(Some(token)),
        Ok(_) | Err(keyring::Error::NoEntry) => Ok(None),
        Err(e) => Err(e.to_string()),
    }
}

fn store_token(token: &str) -> Result<(), String> {
    entry()?.set_password(token).map_err(|e| e.to_string())
}

pub fn forget_token() -> Result<(), String> {
    let mut cache = ACCOUNT_CACHE.lock().unwrap_or_else(|p| p.into_inner());
    delete_credentials()?;
    *cache = None;
    Ok(())
}

fn delete_credentials() -> Result<(), String> {
    for service in [LEGACY_SERVICE, SERVICE] {
        match credential(service)?.delete_credential() {
            Ok(()) | Err(keyring::Error::NoEntry) => {}
            Err(error) => return Err(error.to_string()),
        }
    }
    Ok(())
}

/// The session restored from the stored token, or None when nobody is logged in.
/// A rejected token is dropped so the user sees the login screen.
pub async fn current_session() -> Result<Option<Session>, String> {
    let Some(token) = stored_token()? else {
        return Ok(None);
    };
    match api::verify(&token).await {
        Ok(session) => Ok(cache_account(&token, &session.uid)?.then_some(session)),
        Err(e) if e == api::UNAUTHORIZED => {
            let mut cache = ACCOUNT_CACHE.lock().unwrap_or_else(|p| p.into_inner());
            if stored_token()?.as_deref() == Some(token.as_str()) {
                delete_credentials()?;
                *cache = None;
            }
            Ok(None)
        }
        Err(e) => Err(e),
    }
}

/// Checks a token (or pasted redirect URL) against the API and keeps it.
pub async fn login_with_token(raw: &str) -> Result<Session, String> {
    let token = extract_token(raw).ok_or("Вставьте токен или полную ссылку после входа")?;
    let session = api::verify(&token).await?;
    let mut cache = ACCOUNT_CACHE.lock().unwrap_or_else(|p| p.into_inner());
    store_token(&token)?;
    *cache = Some((token, session.uid.clone()));
    Ok(session)
}

#[cfg(test)]
mod tests {
    use super::extract_token;

    #[test]
    fn accepts_token_or_redirect_and_rejects_missing_token() {
        assert_eq!(extract_token(" sample-token ").as_deref(), Some("sample-token"));
        assert_eq!(extract_token("https://oauth.yandex.ru/verification_code#access_token=sample-token&expires_in=300").as_deref(), Some("sample-token"));
        assert_eq!(extract_token("https://oauth.yandex.ru/verification_code#access_token="), None);
        assert_eq!(extract_token("https://oauth.yandex.ru/verification_code#access_token=first%2Bsecond").as_deref(), Some("first+second"));
        assert_eq!(extract_token("https://oauth.yandex.ru/verification_code#other_access_token=x"), None);
        assert_eq!(extract_token("two words"), None);
    }
}
