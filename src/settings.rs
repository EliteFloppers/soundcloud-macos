use std::{collections::BTreeMap, fs, io, path::Path};

use crate::links::{self, HOME};
use serde::{Deserialize, Serialize, de::DeserializeOwned};

// The Windows 1.0 host stored .NET-style names. Keep the format reversible.
#[derive(Clone, Debug, Serialize, Deserialize)]
#[serde(default, rename_all = "PascalCase")]
pub struct Settings {
    pub last_url: String,
    pub zoom: f64,
    pub show_details: bool,
    pub show_tray: bool,
    pub presence: bool,
}

impl Default for Settings {
    fn default() -> Self {
        Self {
            last_url: HOME.into(),
            zoom: 1.,
            show_details: true,
            show_tray: true,
            presence: false,
        }
    }
}

impl Settings {
    pub fn load(dir: &Path) -> Self {
        let value: serde_json::Value = read(&dir.join("settings.json")).unwrap_or_default();
        let mut settings: Self = serde_json::from_value(value.clone()).unwrap_or_default();
        #[cfg(windows)]
        let migrate_presence =
            value.get("Presence").is_none() && dir.join("presence-v1.json").is_file();
        #[cfg(windows)]
        if migrate_presence {
            settings.presence = true;
        }
        #[cfg(target_os = "macos")]
        if value.is_null() {
            use objc2_foundation::{NSUserDefaults, ns_string};
            let defaults = NSUserDefaults::standardUserDefaults();
            if let Some(saved) = defaults.stringForKey(ns_string!("lastURL")) {
                settings.last_url = saved.to_string();
            }
            settings.zoom = defaults.doubleForKey(ns_string!("pageZoom"));
            if defaults
                .objectForKey(ns_string!("showStatusItem"))
                .is_some()
            {
                settings.show_tray = defaults.boolForKey(ns_string!("showStatusItem"));
            }
        }
        if !(0.5..=3.).contains(&settings.zoom) {
            settings.zoom = 1.;
        }
        if !links::web_url(&settings.last_url).is_some_and(|u| links::is_main(&u)) {
            settings.last_url = HOME.into();
        }
        // The publisher clears the old snapshot at startup. Retain the opt-in
        // even if the user exits before navigating or changing any settings.
        #[cfg(windows)]
        if migrate_presence && (value.is_object() || !dir.join("settings.json").exists()) {
            let _ = settings.save(dir);
        }
        settings
    }
    pub fn save(&self, dir: &Path) -> io::Result<()> {
        save(&dir.join("settings.json"), self)
    }
}

pub type Gains = [f64; 6];
pub const MANUAL: &str = "Ручная настройка";
pub const PRESETS: [(&str, Gains); 6] = [
    ("Ровный", [0.; 6]),
    ("Больше баса", [6., 4., 1., 0., 0., 0.]),
    ("Вокал", [-2., -1., 1., 4., 3., 0.]),
    ("Электроника", [5., 3., -1., 0., 2., 4.]),
    ("Рок", [4., 2., -1., 1., 3., 3.]),
    ("Мягкий звук", [2., 1., 0., 0., -2., -4.]),
];

#[derive(Clone, Debug, Serialize, Deserialize, PartialEq)]
#[serde(default, rename_all = "PascalCase")]
pub struct Equalizer {
    pub enabled: bool,
    pub gains: Gains,
    pub preset: String,
    pub saved_presets: BTreeMap<String, Gains>,
}
impl Default for Equalizer {
    fn default() -> Self {
        Self {
            enabled: false,
            gains: [0.; 6],
            preset: MANUAL.into(),
            saved_presets: BTreeMap::new(),
        }
    }
}

#[derive(Debug, Deserialize)]
#[serde(tag = "action", content = "value", rename_all = "camelCase")]
pub enum Adjustment {
    Enable(bool),
    SetGains(Gains),
    Preset(String),
    Save(String),
    Reset,
}

fn sanitize(gains: &mut Gains) {
    for g in gains {
        *g = if g.is_finite() {
            g.clamp(-12., 12.)
        } else {
            0.
        };
    }
}
fn builtin(name: &str) -> Option<Gains> {
    PRESETS.iter().find(|(n, _)| *n == name).map(|&(_, g)| g)
}
fn available(name: &str) -> bool {
    !name.trim().is_empty()
        && name.chars().count() <= 64
        && !name.chars().any(char::is_control)
        && name != MANUAL
        && builtin(name).is_none()
}

impl Equalizer {
    pub fn load(dir: &Path) -> Self {
        let mut eq: Self = read(&dir.join("equalizer.json")).unwrap_or_default();
        sanitize(&mut eq.gains);
        eq.saved_presets.retain(|k, g| {
            sanitize(g);
            available(k)
        });
        if builtin(&eq.preset).is_none() && !eq.saved_presets.contains_key(&eq.preset) {
            eq.preset = MANUAL.into();
        }
        eq
    }
    pub fn adjust(&mut self, edit: Adjustment) -> Result<(), &'static str> {
        match edit {
            Adjustment::Enable(active) => self.enabled = active,
            Adjustment::SetGains(mut gains) => {
                sanitize(&mut gains);
                self.gains = gains;
                self.preset = MANUAL.into();
                self.enabled = true;
            }
            Adjustment::Reset => {
                self.gains = [0.; 6];
                self.preset = MANUAL.into();
            }
            Adjustment::Preset(name) => {
                if name != MANUAL {
                    self.gains = builtin(&name)
                        .or_else(|| self.saved_presets.get(&name).copied())
                        .ok_or("Неизвестный пресет")?;
                    self.enabled = true;
                }
                self.preset = name;
            }
            Adjustment::Save(name) => {
                let name = name.trim();
                if !available(name) {
                    return Err("Выбери другое название пресета");
                }
                self.saved_presets.insert(name.to_owned(), self.gains);
                self.preset = name.into();
            }
        }
        Ok(())
    }
    pub fn config(&self) -> serde_json::Value {
        serde_json::json!({"enabled": self.enabled, "gains": self.gains})
    }
    pub fn save(&self, dir: &Path) -> io::Result<()> {
        save(&dir.join("equalizer.json"), self)
    }
}

fn read<T: DeserializeOwned>(path: &Path) -> Option<T> {
    if fs::metadata(path).ok()?.len() > 2_000_000 {
        return None;
    }
    serde_json::from_slice(&fs::read(path).ok()?).ok()
}

pub fn save(path: &Path, value: &impl Serialize) -> io::Result<()> {
    let data = serde_json::to_vec(value)?;
    let tmp = path.with_extension(format!("{}.tmp", std::process::id()));
    fs::write(&tmp, data)?;
    if let Err(e) = fs::rename(&tmp, path) {
        let _ = fs::remove_file(tmp);
        return Err(e);
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    #[cfg(windows)]
    #[test]
    fn presence_migration_survives_removal_of_the_old_snapshot() {
        let dir = tempfile::tempdir().unwrap();
        let dir = dir.path();
        assert!(!Settings::load(dir).presence);
        fs::write(dir.join("settings.json"), r#"{"Zoom":0.9}"#).unwrap();
        fs::write(dir.join("presence-v1.json"), "{}").unwrap();
        assert!(Settings::load(dir).presence);
        fs::remove_file(dir.join("presence-v1.json")).unwrap();
        let mut reloaded = Settings::load(dir);
        assert!(reloaded.presence);
        assert_eq!(reloaded.zoom, 0.9);
        reloaded.presence = false;
        reloaded.save(dir).unwrap();
        fs::write(dir.join("presence-v1.json"), "{}").unwrap();
        assert!(!Settings::load(dir).presence);
    }
    #[test]
    fn migrates_windows_settings_and_local_presets() {
        let dir = tempfile::tempdir().unwrap();
        fs::write(
            dir.path().join("settings.json"),
            r#"{"LastUrl":"https://soundcloud.com/you/likes","Zoom":0.9}"#,
        )
        .unwrap();
        fs::write(dir.path().join("equalizer.json"), r#"{"Enabled":true,"Gains":[1,0,42,-22,4,1],"Preset":"Мой","SavedPresets":{"Мой":[1,0,42,-22,4,1]}}"#).unwrap();
        let settings = Settings::load(dir.path());
        assert_eq!(
            (settings.last_url.as_str(), settings.zoom),
            ("https://soundcloud.com/you/likes", 0.9)
        );
        assert!(settings.show_details);
        let mut eq = Equalizer::load(dir.path());
        assert!(eq.enabled);
        assert_eq!(eq.gains, [1., 0., 12., -12., 4., 1.]);
        assert_eq!(eq.gains, eq.saved_presets["Мой"]);
        assert!(eq.adjust(Adjustment::Save(" Рок ".into())).is_err());
        eq.adjust(Adjustment::Preset("Вокал".into())).unwrap();
        eq.adjust(Adjustment::Save(" Новый ".into())).unwrap();
        eq.save(dir.path()).unwrap();
        assert_eq!(eq, Equalizer::load(dir.path()));
        eq.adjust(Adjustment::Reset).unwrap();
        assert_eq!(eq.gains, [0.; 6]);
        assert_eq!(eq.preset, MANUAL);
    }
    #[test]
    fn invalid_settings_do_not_block_start_or_navigate_offsite() {
        let dir = tempfile::tempdir().unwrap();
        fs::write(
            dir.path().join("settings.json"),
            r#"{"LastUrl":"https://other.example","Zoom":7}"#,
        )
        .unwrap();
        fs::write(dir.path().join("equalizer.json"), "[broken").unwrap();
        let settings = Settings::load(dir.path());
        assert_eq!(settings.last_url, HOME);
        assert_eq!(settings.zoom, 1.);
        assert_eq!(Equalizer::load(dir.path()), Equalizer::default());
    }
}
