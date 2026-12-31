//! Goal tests for #164 through the real binary: a bare scan never relinks a Resource of an
//! unavailable root (spec §7, §9.1 **Bare scan:**).
//!
//! Isolation as in tests/cli_scan_empty_root.rs: everything lives under the system temp dir, the
//! environment is cleared, and no ancestor of the temp dir may hold ignore rules.

#[cfg(feature = "goal")]
mod goal {
    use assert_cmd::Command;
    use serde_json::{Value, json};
    use std::path::PathBuf;
    use tempfile::TempDir;

    struct Env {
        _tmp: TempDir,
        base: PathBuf,
    }

    impl Env {
        fn new() -> Env {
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
            for d in ["a", "b", "cfg", "home"] {
                std::fs::create_dir_all(base.join(d)).unwrap();
            }
            Env { _tmp: tmp, base }
        }

        fn dir(&self, name: &str) -> PathBuf {
            self.base.join(name)
        }

        fn s(&self, name: &str) -> String {
            self.dir(name).to_str().unwrap().to_string()
        }

        fn put(&self, name: &str, bytes: &[u8]) {
            std::fs::write(self.dir(name), bytes).unwrap();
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
    }

    /// Rows 1 and 2: with `a` emptied (or gone) and a copy of its file in `b`, a bare scan leaves
    /// the Resource where it was, `ambiguous` with the copy, which is not registered; `relink`
    /// then settles it.
    #[test]
    fn emptied_roots_resource_is_ambiguous_with_its_copy() {
        for gone in [false, true] {
            let env = Env::new();
            env.put("a/one.txt", b"one and only\n");
            env.put("b/keep.txt", b"keep me here\n");
            let (a, b) = (env.s("a"), env.s("b"));
            env.json(10, &["scan", &a]);
            env.json(11, &["scan", &b]);
            std::fs::remove_file(env.dir("a/one.txt")).unwrap();
            if gone {
                std::fs::remove_dir(env.dir("a")).unwrap();
            }
            env.put("b/copy.txt", b"one and only\n");
            let before = env.resources();
            let (old, copy) = (env.s("a/one.txt"), env.s("b/copy.txt"));

            let v = env.json(1, &["scan"]);
            assert_eq!(v["unavailable"][0]["root"], json!(a), "gone {gone}: {v}");
            assert_eq!(v["relinked"], json!([]), "gone {gone}: {v}");
            assert_eq!(v["counts"]["ambiguous"], 1, "gone {gone}: {v}");
            assert_eq!(v["ambiguous"][0]["resource"]["path"], json!(old), "{v}");
            assert_eq!(v["ambiguous"][0]["candidates"], json!([copy]), "{v}");
            assert_eq!(v["counts"]["added"], 0, "the copy is not registered: {v}");
            assert_eq!(v["added"], json!([]), "{v}");
            assert_eq!(v["missing"], json!([]), "{v}");
            assert_eq!(v["schema_version"], 1);
            assert_eq!(env.resources(), before, "gone {gone}");

            let id = v["ambiguous"][0]["resource"]["id"].as_str().unwrap();
            let settled = env.json(2, &["relink", id, &copy]);
            assert_eq!(settled["resource"]["path"], json!(copy), "{settled}");
        }
    }
}
