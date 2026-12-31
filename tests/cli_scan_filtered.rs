//! Goal tests for #159 through the real binary: `scan --prune` keeps a Resource whose renamed
//! file a scan filter hides (spec §7, §9.1 **Scan:**).
//!
//! The filtered files are plain text ruled out by `--media-type image/*`, so the tests hold with
//! and without a MIME database. Isolation as in tests/cli_scan_empty_root.rs: everything lives
//! under the system temp dir, the environment is cleared, and no ancestor of the temp dir may
//! hold ignore rules.

#[cfg(feature = "goal")]
mod goal {
    use assert_cmd::Command;
    use serde_json::{Value, json};
    use std::path::PathBuf;
    use tempfile::TempDir;

    const CONTENT: &[u8] = b"one and only\n";
    /// The same size as `CONTENT`.
    const OTHER: &[u8] = b"two and many\n";
    const MEDIA_TYPE: [&str; 2] = ["--media-type", "image/*"];
    const MAX_SIZE: [&str; 2] = ["--max-size", "4B"];

    struct Env {
        _tmp: TempDir,
        base: PathBuf,
    }

    impl Env {
        /// `a/one.txt` cataloged, then renamed to `a/two.txt` holding `content`.
        fn renamed(content: &[u8]) -> Env {
            let tmp = tempfile::tempdir().unwrap();
            let base = std::fs::canonicalize(tmp.path()).unwrap();
            for dir in base.ancestors().skip(1) {
                for name in [".gitignore", ".ignore", ".haliignore", ".git", ".jj"] {
                    assert!(
                        !dir.join(name).exists(),
                        "{} exists: the host's ignore rules would reach the scan root; point TMPDIR elsewhere",
                        dir.join(name).display()
                    );
                }
            }
            for d in ["a", "cfg", "home"] {
                std::fs::create_dir_all(base.join(d)).unwrap();
            }
            let env = Env { _tmp: tmp, base };
            std::fs::write(env.dir("a/one.txt"), CONTENT).unwrap();
            env.json(10, &["scan", &env.s("a")]);
            std::fs::remove_file(env.dir("a/one.txt")).unwrap();
            std::fs::write(env.dir("a/two.txt"), content).unwrap();
            env
        }

        fn dir(&self, name: &str) -> PathBuf {
            self.base.join(name)
        }

        fn s(&self, name: &str) -> String {
            self.dir(name).to_str().unwrap().to_string()
        }

        fn resources(&self) -> String {
            std::fs::read_to_string(self.dir("data/resources.ttl")).unwrap()
        }

        /// A successful `--json` run.
        fn json(&self, seed: u32, args: &[&str]) -> Value {
            let out = Command::cargo_bin("hali")
                .unwrap()
                .env_clear()
                .env("HOME", self.dir("home"))
                .env("XDG_STATE_HOME", self.dir("state"))
                .env("XDG_CONFIG_HOME", self.dir("cfg"))
                .env("HALI_DATA_DIR", self.dir("data"))
                .env("GIT_CONFIG_GLOBAL", self.dir("gitconfig"))
                .env("GIT_CONFIG_SYSTEM", self.dir("gitconfig-system"))
                .env("HALI_TEST_NOW", "2026-10-24T09:30:00Z")
                .env("HALI_TEST_ID_SEED", seed.to_string())
                .timeout(std::time::Duration::from_secs(60))
                .arg("--json")
                .args(args)
                .output()
                .unwrap();
            assert_eq!(
                out.status.code(),
                Some(0),
                "{args:?}: {}",
                String::from_utf8_lossy(&out.stderr)
            );
            serde_json::from_slice(&out.stdout).unwrap()
        }

        /// `scan a <filter> <extra>`, with `--yes` so that a wrong prune shows in the output.
        fn scan(&self, filter: [&str; 2], extra: &[&str]) -> Value {
            let root = self.s("a");
            let mut args = vec!["--yes", "scan", root.as_str()];
            args.extend(filter);
            args.extend(extra);
            self.json(1, &args)
        }

        /// The one Resource is `ambiguous` with `a/two.txt`, still recorded at `a/one.txt`.
        fn assert_kept(&self, v: &Value) {
            let (old, new) = (self.s("a/one.txt"), self.s("a/two.txt"));
            assert_eq!(v["counts"]["ambiguous"], 1, "{v}");
            assert_eq!(v["ambiguous"][0]["resource"]["path"], json!(old), "{v}");
            assert_eq!(v["ambiguous"][0]["candidates"], json!([new]), "{v}");
            assert_eq!(v["pruned"], json!([]), "{v}");
            assert_eq!(v["relinked"], json!([]), "{v}");
            assert_eq!(v["added"], json!([]), "{v}");
            assert_eq!(v["counts"]["missing"], 1, "{v}");
            assert_eq!(v["schema_version"], 1);
        }
    }

    /// Row 1: hidden by `--media-type`; `relink` then settles it.
    #[test]
    fn media_type_filter_keeps_renamed() {
        let env = Env::renamed(CONTENT);
        let before = env.resources();
        let v = env.scan(MEDIA_TYPE, &["--prune"]);
        env.assert_kept(&v);
        assert_eq!(v["skipped"], json!([]), "{v}");
        assert_eq!(env.resources(), before);

        let id = v["ambiguous"][0]["resource"]["id"].as_str().unwrap();
        let new = env.s("a/two.txt");
        let settled = env.json(2, &["relink", id, &new]);
        assert_eq!(settled["resource"]["path"], json!(new), "{settled}");
    }

    /// Row 2: hidden by `--max-size`; the file is still `too_large` in `skipped`.
    #[test]
    fn max_size_filter_keeps_renamed() {
        let env = Env::renamed(CONTENT);
        let before = env.resources();
        let v = env.scan(MAX_SIZE, &["--prune"]);
        env.assert_kept(&v);
        assert_eq!(
            v["skipped"],
            json!([{"path": env.s("a/two.txt"), "reason": "too_large"}]),
            "{v}"
        );
        assert_eq!(env.resources(), before);
    }

    /// Row 3 (guard): a filtered file with other content does not stop the prune.
    #[test]
    fn unmatched_is_still_pruned() {
        for filter in [MEDIA_TYPE, MAX_SIZE] {
            let env = Env::renamed(OTHER);
            let v = env.scan(filter, &["--prune"]);
            assert_eq!(v["counts"]["pruned"], 1, "{filter:?}: {v}");
            assert_eq!(v["pruned"][0]["path"], json!(env.s("a/one.txt")), "{v}");
            assert_eq!(v["ambiguous"], json!([]), "{v}");
            assert_eq!(v["added"], json!([]), "{v}");
        }
    }

    /// Row 7: the same without `--prune`, and a dry run of the prune would forget nothing.
    #[test]
    fn no_prune_and_dry_run_report_ambiguous() {
        for filter in [MEDIA_TYPE, MAX_SIZE] {
            let env = Env::renamed(CONTENT);
            let before = env.resources();

            let dry = env.scan(filter, &["--prune", "--dry-run"]);
            env.assert_kept(&dry);
            assert_eq!(dry["dry_run"], true, "{dry}");
            assert_eq!(dry["changes"], json!([]), "{dry}");

            env.assert_kept(&env.scan(filter, &[]));
            assert_eq!(env.resources(), before, "{filter:?}");
        }
    }
}
