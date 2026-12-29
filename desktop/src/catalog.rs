//! Language packs, settings and where they live.

use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};
use std::io::Read;
use std::path::PathBuf;

#[derive(Deserialize)]
pub struct Language {
    pub id: String,
    pub name: String,
    /// The code the models know this language by, when it isn't the id.
    pub code: Option<String>,
}

#[derive(Deserialize)]
pub struct Pack {
    pub id: String,
    pub bytes: u64,
    pub sha256: String,
    pub languages: Vec<Language>,
}

#[derive(Deserialize)]
pub struct Catalog {
    #[serde(rename = "baseURL")]
    base_url: String,
    pub packs: Vec<Pack>,
}

pub fn catalog() -> &'static Catalog {
    static CATALOG: std::sync::OnceLock<Catalog> = std::sync::OnceLock::new();
    CATALOG.get_or_init(|| serde_json::from_str(include_str!("../../Resources/catalog.json")).expect("catalog.json"))
}

/// Models shipped with the app: `models/` next to the program.
pub fn bundled() -> PathBuf {
    std::env::var_os("GOOYA_MODELS").map(PathBuf::from).unwrap_or_else(|| {
        let exe = std::env::current_exe().unwrap_or_default();
        exe.parent().map(|p| p.join("models")).unwrap_or_default()
    })
}

fn downloads() -> PathBuf {
    dirs::data_dir().unwrap_or_default().join("Gooya/models")
}

impl Pack {
    pub fn file(&self) -> PathBuf {
        let shipped = bundled().join(format!("{}.tzf", self.id));
        if shipped.exists() { shipped } else { downloads().join(format!("{}.tzf", self.id)) }
    }

    pub fn installed(&self) -> bool {
        self.file().exists()
    }

    pub fn name(&self) -> String {
        let names: Vec<&str> = self.languages.iter().take(4).map(|l| l.name.as_str()).collect();
        format!("{} ({} MB)", names.join(", "), self.bytes / 1_000_000)
    }

    /// Downloads the pack, checks it against the catalog's SHA-256 and unpacks it.
    pub fn install(&self) -> Result<(), String> {
        let url = format!("{}{}.tzf.gz", catalog().base_url, self.id);
        // The system's own TLS and certificates, so company proxies work.
        let tls = ureq::tls::TlsConfig::builder()
            .provider(ureq::tls::TlsProvider::NativeTls)
            .root_certs(ureq::tls::RootCerts::PlatformVerifier)
            .build();
        let agent: ureq::Agent = ureq::Agent::config_builder().tls_config(tls).build().into();
        let mut response = agent.get(&url).call().map_err(|e| format!("The download failed: {e}"))?;
        let mut archive = vec![];
        response.body_mut().as_reader().read_to_end(&mut archive).map_err(|e| format!("The download failed: {e}"))?;
        let digest: String = Sha256::digest(&archive).iter().map(|b| format!("{b:02x}")).collect();
        if digest != self.sha256 {
            return Err("The download was damaged. Try again.".into());
        }
        let folder = downloads();
        std::fs::create_dir_all(&folder).map_err(|e| e.to_string())?;
        let partial = folder.join(format!("{}.partial", self.id));
        let mut output = std::fs::File::create(&partial).map_err(|e| e.to_string())?;
        std::io::copy(&mut flate2::read::GzDecoder::new(&archive[..]), &mut output).map_err(|e| e.to_string())?;
        std::fs::rename(&partial, folder.join(format!("{}.tzf", self.id))).map_err(|e| e.to_string())
    }
}

impl Catalog {
    pub fn pack_for(&self, language: &str) -> Option<&Pack> {
        self.packs.iter().find(|p| p.languages.iter().any(|l| l.id == language))
    }

    /// What TinyASR and the language detector call the language `id`.
    pub fn code<'a>(&'a self, id: &'a str) -> &'a str {
        self.packs.iter().flat_map(|p| &p.languages).find(|l| l.id == id).and_then(|l| l.code.as_deref()).unwrap_or(id)
    }

    pub fn installed_languages(&self) -> Vec<&Language> {
        self.packs.iter().filter(|p| p.installed()).flat_map(|p| &p.languages).collect()
    }
}

#[derive(Serialize, Deserialize, Clone)]
#[serde(default)]
pub struct Settings {
    /// A language id from the catalog, or "auto".
    pub language: String,
    /// The languages "auto" chooses between. Empty means every installed one.
    pub auto_languages: Vec<String>,
    pub remove_fillers: bool,
    /// "right-ctrl", "right-alt", "right-win" or "caps-lock".
    pub talk_key: String,
    pub custom_words: Vec<String>,
}

impl Default for Settings {
    fn default() -> Self {
        Settings {
            language: "en".into(),
            auto_languages: vec![],
            remove_fillers: true,
            talk_key: "right-ctrl".into(),
            custom_words: vec![],
        }
    }
}

pub fn settings_file() -> PathBuf {
    dirs::config_dir().unwrap_or_default().join("Gooya/settings.json")
}

impl Settings {
    pub fn load() -> Settings {
        match std::fs::read_to_string(settings_file()) {
            Ok(json) => serde_json::from_str(&json).unwrap_or_else(|e| {
                eprintln!("Settings ignored: {e}");
                Settings::default()
            }),
            Err(_) => {
                let settings = Settings::default();
                settings.save();
                settings
            }
        }
    }

    pub fn save(&self) {
        let file = settings_file();
        let written = std::fs::create_dir_all(file.parent().unwrap_or(&file))
            .and_then(|_| std::fs::write(&file, serde_json::to_string_pretty(self).unwrap_or_default()));
        if let Err(e) = written {
            eprintln!("Settings not saved: {e}");
        }
    }
}
