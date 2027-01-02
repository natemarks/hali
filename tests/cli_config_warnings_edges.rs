//! Edge cases of the unknown-config-key warnings (#190).

use assert_cmd::cargo::cargo_bin;
use serde_json::Value;
use std::process::{Command, Output, Stdio};
use tempfile::TempDir;

/// A `hali` run in `root`, which holds its config, data and home dirs.
fn command(root: &TempDir, args: &[&str]) -> Command {
    let mut command = Command::new(cargo_bin("hali"));
    command
        .env_clear()
        .env("XDG_CONFIG_HOME", root.path().join("cfg"))
        .env("HOME", root.path().join("home"))
        .env("HALI_DATA_DIR", root.path().join("data"))
        .current_dir(root.path())
        .stdin(Stdio::null())
        .args(args);
    command
}

fn env(config: &str) -> TempDir {
    let root = tempfile::tempdir().unwrap();
    std::fs::create_dir_all(root.path().join("cfg/hali")).unwrap();
    std::fs::create_dir_all(root.path().join("home")).unwrap();
    std::fs::create_dir_all(root.path().join("files")).unwrap();
    std::fs::write(root.path().join("cfg/hali/config.toml"), config).unwrap();
    std::fs::write(root.path().join("files/notes.txt"), "some notes\n").unwrap();
    root
}

fn run(root: &TempDir, args: &[&str]) -> Output {
    command(root, args).output().unwrap()
}

/// Every write to `/dev/full` fails.
#[cfg(target_os = "linux")]
#[test]
fn unwritable_stderr_does_not_fail_the_command() {
    for json in [&[][..], &["--json"]] {
        let root = env("zeta = 1\n");
        let full = std::fs::OpenOptions::new()
            .write(true)
            .open("/dev/full")
            .unwrap();
        let status = command(&root, &["add", "files/notes.txt"])
            .args(json)
            .stdout(Stdio::null())
            .stderr(full)
            .status()
            .unwrap();
        assert_eq!(status.code(), Some(0), "{json:?}");

        let found = run(&root, &["find"]);
        let stdout = String::from_utf8(found.stdout).unwrap();
        assert!(stdout.contains("notes.txt"), "{json:?}: {stdout:?}");
    }
}

#[test]
fn invalid_scan_exclude_has_no_warnings() {
    let root = env("zeta = 1\n[scan]\nexclude = [\"!a\"]\n");

    let text = run(&root, &["scan", "files"]);
    let stderr = String::from_utf8(text.stderr).unwrap();
    assert_eq!(text.status.code(), Some(3), "{stderr}");
    assert!(stderr.starts_with("error: "), "{stderr:?}");
    assert!(!stderr.contains("warning:"), "{stderr:?}");

    let json = run(&root, &["scan", "files", "--json"]);
    let stderr = String::from_utf8(json.stderr).unwrap();
    assert_eq!(json.status.code(), Some(3), "{stderr}");
    let envelope: Value =
        serde_json::from_str(&stderr).unwrap_or_else(|e| panic!("{e}: {stderr:?}"));
    assert_eq!(envelope["error"]["rule"], "CONFIG_INVALID");
}
