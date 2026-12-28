//! Only validated URLs and typed commands cross the OS → player boundary.
use serde::{Deserialize, Serialize};
use url::{Position, Url};

pub const HOME: &str = "https://soundcloud.com/discover";

#[derive(Debug, Clone, Copy, Deserialize, Serialize, PartialEq)]
#[serde(rename_all = "camelCase")]
pub enum Transport {
    Play,
    Pause,
    Toggle,
    Next,
    Previous,
    Like,
    Shuffle,
    Repeat,
    ToggleQueue,
    ToggleMute,
    LoadLibrary,
}

#[derive(Debug, Clone, Deserialize, PartialEq)]
#[serde(tag = "type", content = "value", rename_all = "camelCase")]
pub enum Action {
    Transport(Transport),
    Volume(f64),
    Seek(f64),
    Search(String),
    Navigate(String),
    Open(String),
    Show,
    Back,
    Forward,
    Current,
    Artist,
    Reload,
    Zoom(i8),
    FocusSearch,
    FocusLink,
}

pub fn web_url(text: &str) -> Option<Url> {
    if text.len() > 8192 || text.chars().any(char::is_control) {
        return None;
    }
    let url = Url::parse(text).ok()?;
    (matches!(url.scheme(), "https" | "http")
        && url.host_str().is_some()
        && url.username().is_empty()
        && url.password().is_none())
    .then_some(url)
}

pub fn is_main(url: &Url) -> bool {
    url.scheme() == "https"
        && url.port().is_none()
        && matches!(
            url.host_str(),
            Some("soundcloud.com" | "www.soundcloud.com" | "m.soundcloud.com")
        )
}

/// Only ordinary SoundCloud pages belong in preferences and the local UI.
/// Never save a sign-in redirect, including a token returned in its fragment.
pub fn can_restore(input: &str) -> bool {
    let Some(url) = web_url(input).filter(is_main) else {
        return false;
    };
    if matches!(
        url.path_segments().and_then(|mut parts| parts.next()),
        Some("connect" | "sign-in" | "sign-out" | "oauth" | "auth" | "login" | "reset-password")
    ) {
        return false;
    }
    let sensitive = |key: &str| {
        matches!(
            key.to_ascii_lowercase().as_str(),
            "code"
                | "access_token"
                | "oauth_token"
                | "refresh_token"
                | "id_token"
                | "token"
                | "password"
        )
    };
    !url.query_pairs().any(|(key, _)| sensitive(&key))
        && !url.fragment().is_some_and(|hash| {
            url::form_urlencoded::parse(hash.as_bytes()).any(|(key, _)| sensitive(&key))
        })
}

pub fn is_auth(url: &Url) -> bool {
    if url.scheme() != "https" || url.port().is_some() {
        return false;
    }
    let host = url.host_str().unwrap_or_default();
    matches!(
        host,
        "secure.soundcloud.com"
            | "api-auth.soundcloud.com"
            | "checkout.soundcloud.com"
            | "appleid.apple.com"
            | "account.apple.com"
    ) || ((host == "facebook.com" || host.ends_with(".facebook.com"))
        && (url.path().contains("oauth") || url.path().starts_with("/login")))
}

pub fn is_google(url: &Url) -> bool {
    url.host_str() == Some("accounts.google.com")
}

pub fn in_app(url: &Url) -> bool {
    is_main(url)
        || is_auth(url)
        || is_share(url)
        || (cfg!(target_os = "macos") && is_google(url) && url.scheme() == "https")
}

fn is_share(url: &Url) -> bool {
    url.scheme() == "https" && url.port().is_none() && url.host_str() == Some("on.soundcloud.com")
}

pub fn user_link(input: &str) -> Option<Url> {
    let text = input.trim();
    let mut url = if text.contains("://") {
        web_url(text)?
    } else {
        web_url(&format!("https://{text}"))?
    };
    if url.scheme() == "http" {
        url.set_scheme("https").ok()?;
    }
    (is_main(&url) || is_share(&url)).then_some(url)
}

pub fn artwork_url(input: &str) -> bool {
    web_url(input).is_some_and(|u| {
        let h = u.host_str().unwrap_or_default();
        u.scheme() == "https"
            && u.port().is_none()
            && (h == "sndcdn.com" || h.ends_with(".sndcdn.com"))
    })
}

pub fn site_path(url: &Url) -> &str {
    &url[Position::BeforePath..]
}

pub fn relative(path: &str) -> Option<Url> {
    if !path.starts_with('/')
        || path.starts_with("//")
        || path.contains('\\')
        || path.chars().any(char::is_control)
        || path.len() > 8192
    {
        return None;
    }
    let url = Url::parse(HOME).ok()?.join(path).ok()?;
    (is_main(&url) && !site_path(&url).starts_with("//")).then_some(url)
}

pub fn launch(input: &str) -> Option<Action> {
    use Transport::*;
    if input.len() > 8192 {
        return None;
    }
    if let Some(u) = user_link(input) {
        return Some(Action::Open(u.to_string()));
    }
    let url = Url::parse(input).ok()?;
    if url.scheme() != "scd"
        || !url.username().is_empty()
        || url.password().is_some()
        || url.port().is_some()
    {
        return None;
    }
    let command = match url.host_str()?.to_ascii_lowercase().as_str() {
        "play-pause" | "toggle" => Toggle,
        "play" => Play,
        "pause" => Pause,
        "next" => Next,
        "prev" | "previous" => Previous,
        "like" => Like,
        "shuffle" => Shuffle,
        "repeat" => Repeat,
        "queue" => ToggleQueue,
        "mute" => ToggleMute,
        "show" => return Some(Action::Show),
        "volume" => {
            let n = url.path().trim_matches('/').parse::<f64>().ok()?;
            return n
                .is_finite()
                .then_some(Action::Volume(n.clamp(0., 100.) / 100.));
        }
        "search" => {
            let (_, query) = url.query_pairs().find(|(key, _)| key == "q")?;
            return (!query.trim().is_empty()).then(|| Action::Search(query.trim().to_owned()));
        }
        "open" => {
            let path = site_path(&url);
            let path = if path.is_empty() { "/" } else { path };
            return relative(path).map(|u| Action::Navigate(site_path(&u).to_owned()));
        }
        _ => return None,
    };
    Some(Action::Transport(command))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn sign_in_redirects_are_never_saved_as_the_last_page() {
        assert!(can_restore("https://soundcloud.com/search?q=code"));
        assert!(can_restore("https://soundcloud.com/artist/track#t=62"));
        for url in [
            "https://soundcloud.com/connect/confirm",
            "https://secure.soundcloud.com/",
            "https://soundcloud.com/login",
            "https://soundcloud.com/?%63ode=test",
            "https://soundcloud.com/discover#state=test&access_token=test",
        ] {
            assert!(!can_restore(url), "{url}");
        }
    }

    #[test]
    fn urls_cannot_escape_player() {
        for invalid in [
            "file:///tmp/a",
            "https://soundcloud.com.fake.invalid/",
            "https://soundcloud.com:8989/",
            "https://soundcloud.com@evil.invalid",
            "https://u:p@soundcloud.com/",
            "javascript:alert(1)",
            "https://accounts.google.com/",
            "",
        ] {
            assert!(user_link(invalid).is_none(), "{invalid}");
        }
        for bad in [
            "//evil.invalid",
            "/\\evil.invalid",
            "/a/..//evil.invalid",
            "not-root",
            "/\t/foo",
        ] {
            assert!(relative(bad).is_none(), "{bad}");
        }
        assert_eq!(
            user_link(" soundcloud.com/new artist ").unwrap().as_str(),
            "https://soundcloud.com/new%20artist"
        );
        assert!(user_link("http://on.soundcloud.com/foo").is_some());
        assert!(artwork_url("https://i1.sndcdn.com/abc.jpg"));
        assert!(!artwork_url("https://evilsndcdn.com/abc.jpg"));
    }

    #[test]
    fn scheme_commands_are_bounded_and_typed() {
        assert_eq!(
            launch("scd://play-pause"),
            Some(Action::Transport(Transport::Toggle))
        );
        assert_eq!(
            launch("scd://search?q=%D0%B0+%26+b"),
            Some(Action::Search("а & b".into()))
        );
        assert_eq!(launch("scd://volume/129"), Some(Action::Volume(1.0)));
        assert_eq!(launch("scd://volume/32.5"), Some(Action::Volume(0.325)));
        assert_eq!(
            launch("scd://open/you/sets?q=a%20b#part"),
            Some(Action::Navigate("/you/sets?q=a%20b#part".into()))
        );
        for bad in [
            "scd://volume/NaN",
            "scd://volume/-inf",
            "scd://quit",
            "scd://open//malicious.example",
            "scd://debug-query?s=body",
            "file://foo",
        ] {
            assert_eq!(launch(bad), None, "{bad}");
        }
    }
}
