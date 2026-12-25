//! CCC: the installed Windows client updates itself.
//!
//! Every build carries its number (`data/flutter_assets/assets/ccc_build.json`,
//! written by `ccc/brand.sh`). Our server publishes which build is the latest
//! and where its installer is (`ccc/app-update/publish.sh`). The service asks
//! now and then; when the server has a newer build and nobody is connected, it
//! downloads the installer, checks its size and SHA-256 and runs it with
//! `--update`, the way the stock auto update does (`crate::updater`).
//!
//! The server is fixed when the client is built, and is not a setting: the
//! service runs what it downloads, with the rights of the system.
#![cfg_attr(not(target_os = "windows"), allow(dead_code, unused_imports))]

use hbb_common::{bail, log, ResultType};
use serde_derive::Deserialize;
use std::{io::Read, path::Path, time::Duration};

/// Where the latest build is published. `CCC_UPDATE_SERVER` at build time is
/// for trying a build against another server.
const SERVER: &str = match option_env!("CCC_UPDATE_SERVER") {
    Some(s) => s,
    None => "https://rd.cccwms.com",
};
const ARCH: &str = "x86_64";
const FIRST_CHECK: Duration = Duration::from_secs(90);
const INTERVAL: Duration = Duration::from_secs(30 * 60);
/// A build that did not install is not tried again before this: a client that
/// cannot update must not download the installer every half hour.
const RETRY_SAME_BUILD: Duration = Duration::from_secs(6 * 60 * 60);
const MANIFEST_MAX_BYTES: u64 = 16 * 1024;
const MANIFEST_TIMEOUT: Duration = Duration::from_secs(30);

/// What `ccc_build.json` says about the running build.
#[derive(Debug, Default, Clone, PartialEq, Deserialize)]
pub struct Build {
    /// Grows with every build. 0: not built for release, never updates itself.
    #[serde(default)]
    pub build: u64,
    #[serde(default)]
    pub version: String,
    #[serde(default)]
    pub time: String,
}

/// What the server says about the latest build.
#[derive(Debug, Default, Clone, PartialEq, Deserialize)]
pub struct Release {
    #[serde(default)]
    pub build: u64,
    #[serde(default)]
    pub version: String,
    #[serde(default)]
    pub time: String,
    /// Name of the installer, in the folder of the answer itself.
    #[serde(default)]
    pub file: String,
    #[serde(default)]
    pub size: u64,
    #[serde(default)]
    pub sha256: String,
}

/// A JSON object, and nothing else: serde would also take a list for a struct.
fn object(text: &str) -> Option<serde_json::Value> {
    let v: serde_json::Value = serde_json::from_str(text).ok()?;
    v.is_object().then_some(v)
}

pub fn parse_build(text: &str) -> Build {
    object(text)
        .and_then(|v| serde_json::from_value(v).ok())
        .unwrap_or_default()
}

/// `None` when the answer is not a release that can be checked after download.
pub fn parse_release(text: &str) -> Option<Release> {
    let mut r: Release = serde_json::from_value(object(text)?).ok()?;
    r.sha256 = r.sha256.to_lowercase();
    let plain_name = !r.file.is_empty()
        && r.file.ends_with(".exe")
        && r.file
            .chars()
            .all(|c| c.is_ascii_alphanumeric() || c == '-' || c == '_' || c == '.')
        && !r.file.contains("..");
    let sha_ok = r.sha256.len() == 64 && r.sha256.chars().all(|c| c.is_ascii_hexdigit());
    if r.build == 0 || r.size == 0 || !plain_name || !sha_ok {
        return None;
    }
    Some(r)
}

fn folder_url(server: &str) -> String {
    format!("{}/upload/ccc-app/windows", server.trim_end_matches('/'))
}

pub fn release_url(server: &str) -> String {
    format!("{}/{}.json", folder_url(server), ARCH)
}

pub fn file_url(server: &str, file: &str) -> String {
    format!("{}/{}", folder_url(server), file)
}

fn build_file(exe: &Path) -> Option<std::path::PathBuf> {
    Some(
        exe.parent()?
            .join("data")
            .join("flutter_assets")
            .join("assets")
            .join("ccc_build.json"),
    )
}

/// The build that is running; build 0 when it has no number.
pub fn running_build() -> Build {
    std::env::current_exe()
        .ok()
        .and_then(|exe| build_file(&exe))
        .and_then(|f| std::fs::read_to_string(f).ok())
        .map(|text| parse_build(&text))
        .unwrap_or_default()
}

/// Whether to try `build` now, given the build tried last and how long ago.
pub fn worth_trying(build: u64, last: Option<(u64, Duration)>) -> bool {
    match last {
        Some((tried, ago)) => tried != build || ago >= RETRY_SAME_BUILD,
        None => true,
    }
}

/// Whether the file `name` of the temporary folder is an installer that an
/// update left behind: ours ("CCC-516135-x86_64.exe") or the copy that the
/// stock updater runs ("rustdesk-verified-<pid>-<random>.exe"). `keep` is the
/// installer that is about to be used.
pub fn is_leftover(name: &str, keep: Option<&str>) -> bool {
    if keep == Some(name) {
        return false;
    }
    let Some(stem) = name.strip_suffix(".exe") else {
        return false;
    };
    if let Some(rest) = stem.strip_prefix("rustdesk-verified-") {
        return !rest.is_empty() && rest.chars().all(|c| c.is_ascii_digit() || c == '-');
    }
    stem.strip_prefix("CCC-")
        .and_then(|rest| rest.strip_suffix(&format!("-{ARCH}")))
        .map(|build| !build.is_empty() && build.chars().all(|c| c.is_ascii_digit()))
        .unwrap_or(false)
}

/// Removes the installers of earlier updates: they are 26 MB each, twice per
/// update, on the system drive. One that is still in use stays for the next time.
#[cfg(target_os = "windows")]
fn tidy(keep: Option<&str>) {
    let Ok(entries) = std::fs::read_dir(std::env::temp_dir()) else {
        return;
    };
    for entry in entries.flatten() {
        let name = entry.file_name();
        let Some(name) = name.to_str() else {
            continue;
        };
        // a plain file only, never what a link points to
        let plain = entry.file_type().map(|t| t.is_file()).unwrap_or(false);
        if plain && is_leftover(name, keep) && std::fs::remove_file(entry.path()).is_ok() {
            log::info!("ccc update: removed the used installer {}", name);
        }
    }
}

/// Starts the checks, once, for as long as the process runs.
#[cfg(target_os = "windows")]
pub fn start() {
    static STARTED: std::sync::Once = std::sync::Once::new();
    STARTED.call_once(|| {
        std::thread::spawn(|| {
            std::thread::sleep(FIRST_CHECK);
            log::info!(
                "ccc update: this is build {}, the latest is asked from {}",
                running_build().build,
                release_url(SERVER)
            );
            loop {
                if let Err(e) = check() {
                    log::warn!("ccc update: {}", e);
                }
                std::thread::sleep(INTERVAL);
            }
        });
    });
}

#[cfg(target_os = "windows")]
fn fetch_release() -> ResultType<Option<Release>> {
    let url = release_url(SERVER);
    let client = crate::hbbs_http::create_http_client_with_url_strict(&url)?;
    let response = client.get(&url).timeout(MANIFEST_TIMEOUT).send()?;
    // No file on the server: nothing was published for Windows.
    if response.status().as_u16() == 404 {
        return Ok(None);
    }
    if !response.status().is_success() {
        bail!("the server answered {}", response.status());
    }
    let mut text = String::new();
    response
        .take(MANIFEST_MAX_BYTES)
        .read_to_string(&mut text)?;
    Ok(parse_release(&text))
}

#[cfg(target_os = "windows")]
fn check() -> ResultType<()> {
    let mine = running_build();
    if mine.build == 0 {
        return Ok(());
    }
    let Some(release) = fetch_release()? else {
        return Ok(());
    };
    if release.build <= mine.build {
        tidy(None);
        return Ok(());
    }
    tidy(Some(&release.file));
    // Never under a remote session; the next round tries again.
    if !crate::updater::has_no_active_conns() {
        log::info!(
            "ccc update: build {} waits until nobody is connected",
            release.build
        );
        return Ok(());
    }
    // Once the update is through, this process is gone and so is the note.
    static LAST_TRY: std::sync::Mutex<Option<(u64, std::time::Instant)>> =
        std::sync::Mutex::new(None);
    {
        let mut last = LAST_TRY.lock().unwrap_or_else(|e| e.into_inner());
        if !worth_trying(release.build, (*last).map(|(b, at)| (b, at.elapsed()))) {
            return Ok(());
        }
        *last = Some((release.build, std::time::Instant::now()));
    }
    log::info!(
        "ccc update: build {} -> {} ({})",
        mine.build,
        release.build,
        release.file
    );
    let url = file_url(SERVER, &release.file);
    let file = std::env::temp_dir().join(&release.file);
    crate::updater::ensure_verified_update_artifact(&url, &file, release.size, &release.sha256)?;
    if !crate::updater::has_no_active_conns() {
        // Somebody connected meanwhile: that was no try, the download is kept.
        *LAST_TRY.lock().unwrap_or_else(|e| e.into_inner()) = None;
        return Ok(());
    }
    let name = format!("{} build {}", release.version, release.build);
    crate::updater::update_new_version(false, &name, &file, &release.sha256);
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    const SHA: &str = "1aa7f139164fe1746999d900c5e24a719d9e563dc96fdcdb552fefbdcf37459b";

    fn release(file: &str, sha: &str, build: u64, size: u64) -> String {
        format!(
            r#"{{"build": {build}, "version": "1.5.5", "time": "2026-12-25 16:32", "commit": "2926c08", "file": "{file}", "size": {size}, "sha256": "{sha}"}}"#
        )
    }

    #[test]
    fn the_build_of_this_client() {
        let b = parse_build(
            r#"{"build": 516032, "version": "1.5.5", "time": "2026-12-25 16:32", "commit": "2926c08"}"#,
        );
        assert_eq!(b.build, 516032);
        assert_eq!(b.version, "1.5.5");
        assert_eq!(parse_build("").build, 0);
        assert_eq!(parse_build("[1]").build, 0);
        assert_eq!(parse_build("{}").build, 0);
    }

    #[test]
    fn the_latest_build() {
        let r = parse_release(&release("CCC-516100-x86_64.exe", SHA, 516100, 30_000_000));
        let r = r.expect("a release");
        assert_eq!(r.build, 516100);
        assert_eq!(r.size, 30_000_000);
        assert_eq!(r.sha256, SHA);
        // an upper-case checksum is the same checksum
        let upper = SHA.to_uppercase();
        let r = parse_release(&release("CCC-1-x86_64.exe", &upper, 1, 1)).expect("a release");
        assert_eq!(r.sha256, SHA);
    }

    #[test]
    fn what_cannot_be_checked_is_no_release() {
        assert!(parse_release("not json").is_none());
        let list = format!(r#"[7, "1.5.5", "t", "CCC-7-x86_64.exe", 1, "{SHA}"]"#);
        assert!(parse_release(&list).is_none());
        assert!(parse_release(&release("CCC-1-x86_64.exe", SHA, 0, 1)).is_none());
        assert!(parse_release(&release("CCC-1-x86_64.exe", SHA, 1, 0)).is_none());
        assert!(parse_release(&release("CCC-1-x86_64.exe", "abc", 1, 1)).is_none());
        assert!(parse_release(&release("", SHA, 1, 1)).is_none());
    }

    #[test]
    fn the_installer_stays_in_the_folder_of_the_server() {
        for file in [
            "../CCC.exe",
            "a/b.exe",
            "a\\b.exe",
            "https://example.com/a.exe",
            "CCC..exe",
            "CCC.msi",
            "C:evil.exe",
        ] {
            assert!(parse_release(&release(file, SHA, 1, 1)).is_none(), "{file}");
        }
    }

    #[test]
    fn a_build_that_did_not_install_waits() {
        let hour = Duration::from_secs(60 * 60);
        assert!(worth_trying(7, None));
        assert!(!worth_trying(7, Some((7, Duration::from_secs(30 * 60)))));
        assert!(!worth_trying(7, Some((7, hour * 5))));
        assert!(worth_trying(7, Some((7, hour * 6))));
        // a newer build is tried at once
        assert!(worth_trying(8, Some((7, Duration::from_secs(60)))));
    }

    #[test]
    fn what_an_update_leaves_behind() {
        assert!(is_leftover("CCC-516135-x86_64.exe", None));
        assert!(is_leftover("CCC-516135-x86_64.exe", Some("CCC-516136-x86_64.exe")));
        assert!(!is_leftover("CCC-516135-x86_64.exe", Some("CCC-516135-x86_64.exe")));
        assert!(is_leftover("rustdesk-verified-10308-7299368243007003205.exe", None));
        // nothing else in the folder is ours
        assert!(!is_leftover("CCC-x86_64.exe", None));
        assert!(!is_leftover("CCC-516135-x86_64.exe.part", None));
        assert!(!is_leftover("CCC-51a-x86_64.exe", None));
        assert!(!is_leftover("rustdesk-verified-.exe", None));
        assert!(!is_leftover("rustdesk-verified-setup.exe", None));
        assert!(!is_leftover("chrome_installer.log", None));
        assert!(!is_leftover("setup.exe", None));
    }

    #[test]
    fn where_the_server_publishes() {
        assert_eq!(
            release_url("https://rd.example.com/"),
            "https://rd.example.com/upload/ccc-app/windows/x86_64.json"
        );
        assert_eq!(
            file_url("https://rd.example.com", "CCC-7-x86_64.exe"),
            "https://rd.example.com/upload/ccc-app/windows/CCC-7-x86_64.exe"
        );
    }

    #[test]
    fn the_build_number_lies_next_to_the_program() {
        let f = build_file(Path::new("/opt/ccc/CCC.exe")).expect("a path");
        assert!(f.ends_with("data/flutter_assets/assets/ccc_build.json"));
    }
}
