//! Tests for #163 through the real binary: a bare scan treats a remembered root that holds no
//! file, but has cataloged Resources under it, as unavailable (spec §7, §9.1 **Bare scan:**).
//!
//! Isolation as in tests/cli_scan_roots.rs: everything lives under the system temp dir, the
//! environment is cleared, and no ancestor of the temp dir may hold ignore rules.

#[cfg(feature = "goal")]
mod goal {
    use assert_cmd::Command;
    use serde_json::{Value, json};
    use std::cell::Cell;
    use std::ffi::CString;
    use std::os::unix::ffi::OsStrExt;
    use std::path::PathBuf;
    use tempfile::TempDir;

    const REASON: &str = "empty, but resources are cataloged under it";

    struct Env {
        _tmp: TempDir,
        base: PathBuf,
        seed: Cell<u32>,
    }

    struct Out {
        code: Option<i32>,
        stdout: String,
        stderr: String,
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
            Env {
                _tmp: tmp,
                base,
                seed: Cell::new(10),
            }
        }

        fn dir(&self, name: &str) -> PathBuf {
            self.base.join(name)
        }

        fn s(&self, name: &str) -> String {
            self.dir(name).to_str().unwrap().to_string()
        }

        fn put(&self, name: &str, bytes: &[u8]) {
            let path = self.dir(name);
            std::fs::create_dir_all(path.parent().unwrap()).unwrap();
            std::fs::write(path, bytes).unwrap();
        }

        fn remove(&self, name: &str) {
            std::fs::remove_file(self.dir(name)).unwrap();
        }

        fn resources(&self) -> String {
            std::fs::read_to_string(self.dir("data/resources.ttl")).unwrap()
        }

        fn roots_json(&self) -> String {
            std::fs::read_to_string(self.dir("state/hali/roots.json")).unwrap()
        }

        fn exec(&self, seed: u32, tty: Option<&[u8]>, args: &[&str]) -> Out {
            let mut cmd = Command::cargo_bin("hali").unwrap();
            cmd.env_clear()
                .env("HOME", self.dir("home"))
                .env("XDG_STATE_HOME", self.dir("state"))
                .env("XDG_CONFIG_HOME", self.dir("cfg"))
                .env("HALI_DATA_DIR", self.dir("data"))
                .env("GIT_CONFIG_GLOBAL", self.dir("gitconfig"))
                .env("GIT_CONFIG_SYSTEM", self.dir("gitconfig-system"))
                .env("HALI_TEST_NOW", "2026-10-24T09:30:00Z")
                .env("HALI_TEST_ID_SEED", seed.to_string())
                .timeout(std::time::Duration::from_secs(60))
                .write_stdin(tty.unwrap_or_default().to_vec());
            if tty.is_some() {
                cmd.env("HALI_TEST_TTY", "1");
            }
            let out = cmd.args(args).output().unwrap();
            Out {
                code: out.status.code(),
                stdout: String::from_utf8(out.stdout).unwrap(),
                stderr: String::from_utf8(out.stderr).unwrap(),
            }
        }

        fn run(&self, args: &[&str]) -> Out {
            self.exec(1, None, args)
        }

        /// A successful `--json` run.
        fn json(&self, args: &[&str]) -> Value {
            let out = self.run(args);
            assert_eq!(out.code, Some(0), "{}", out.stderr);
            serde_json::from_str(&out.stdout).unwrap()
        }

        /// Catalogs and remembers a root, with ids no other run mints.
        fn scan_root(&self, name: &str, flags: &[&str]) {
            let root = self.s(name);
            let mut args = vec!["--json", "scan", root.as_str()];
            args.extend_from_slice(flags);
            let seed = self.seed.get();
            self.seed.set(seed + 1);
            let out = self.exec(seed, None, &args);
            assert_eq!(out.code, Some(0), "setup failed: {}", out.stderr);
        }
    }

    fn paths(list: &Value) -> Vec<String> {
        list.as_array()
            .unwrap()
            .iter()
            .map(|r| r["path"].as_str().unwrap().to_string())
            .collect()
    }

    /// `a` cataloged and then emptied (the directory stays); `b` cataloged, with one of its two
    /// files removed.
    fn emptied_scene() -> Env {
        let env = Env::new();
        env.put("a/one.txt", b"one\n");
        env.put("a/sub/two.txt", b"two two\n");
        env.put("b/keep.txt", b"keep me here\n");
        env.put("b/gone.txt", b"gone gone gone\n");
        env.scan_root("a", &[]);
        env.scan_root("b", &[]);
        env.remove("a/one.txt");
        env.remove("a/sub/two.txt");
        env.remove("b/gone.txt");
        env
    }

    /// Row 1: A bare `scan --prune --yes` keeps the Resources of an emptied root, lists it in
    /// `unavailable` and leaves `roots.json` alone; the other root is pruned as usual.
    #[test]
    fn emptied_root_is_unavailable() {
        let env = emptied_scene();
        let roots_before = env.roots_json();
        let v = env.json(&["--json", "scan", "--prune", "--yes"]);
        assert_eq!(
            v["unavailable"],
            json!([{"root": env.s("a"), "reason": REASON}]),
            "{v}"
        );
        assert_eq!(v["roots"], json!([env.s("b")]));
        assert_eq!(v["schema_version"], 1);
        assert_eq!(paths(&v["pruned"]), [env.s("b/gone.txt")]);
        assert_eq!(v["missing"], json!([]));
        assert_eq!(v["refreshed"], json!([]));
        let ttl = env.resources();
        assert!(ttl.contains("a/one.txt") && ttl.contains("a/sub/two.txt"));
        assert!(!ttl.contains("b/gone.txt"));
        assert_eq!(env.roots_json(), roots_before);
    }

    /// Row 1: In text the root is an `unavailable` line, and is not a `root` line.
    #[test]
    fn emptied_root_is_unavailable_in_text() {
        let env = emptied_scene();
        let out = env.run(&["scan", "--prune", "--yes"]);
        assert_eq!(out.code, Some(0), "{}", out.stderr);
        let lines: Vec<&str> = out.stdout.lines().collect();
        let want = format!("unavailable\t{}\t{REASON}", env.s("a"));
        assert!(lines.contains(&want.as_str()), "{}", out.stdout);
        assert!(!lines.contains(&format!("root\t{}", env.s("a")).as_str()));
    }

    /// Row 1: The prompt counts only the roots scanned and only their Missing Resources.
    #[test]
    fn emptied_root_is_left_out_of_the_prompt() {
        let env = emptied_scene();
        let out = env.exec(1, Some(b"n\n"), &["--json", "scan", "--prune"]);
        assert_eq!(out.code, Some(1), "{}", out.stderr);
        assert!(
            out.stderr
                .starts_with("forget 1 missing resources under 1 scan roots? [y/N] "),
            "{:?}",
            out.stderr
        );
    }

    /// Row 1: `unavailable` stays sorted by root: an emptied root before one that is gone.
    #[test]
    fn emptied_root_is_sorted_among_unavailable() {
        let env = Env::new();
        env.put("a/one.txt", b"one\n");
        env.put("b/two.txt", b"two two\n");
        env.scan_root("a", &[]);
        env.scan_root("b", &[]);
        env.remove("a/one.txt");
        std::fs::remove_dir_all(env.dir("b")).unwrap();
        let v = env.json(&["--json", "scan", "--prune", "--yes"]);
        let listed: Vec<&str> = v["unavailable"]
            .as_array()
            .unwrap()
            .iter()
            .map(|u| u["root"].as_str().unwrap())
            .collect();
        assert_eq!(listed, [env.s("a"), env.s("b")], "{v}");
        assert_eq!(v["roots"], json!([]));
        assert_eq!(v["pruned"], json!([]));
    }

    /// Row 2: A root left with only hidden, ignored, excluded and skipped entries and a
    /// subdirectory is empty.
    #[test]
    fn hidden_only_root_is_unavailable() {
        let env = Env::new();
        env.put("a/one.txt", b"one\n");
        env.scan_root("a", &["--exclude=*.log"]);
        env.remove("a/one.txt");
        env.put("a/.keep", b"hidden\n");
        env.put("a/.haliignore", b"ignored.txt\n");
        env.put("a/ignored.txt", b"ignored\n");
        env.put("a/excluded.log", b"excluded\n");
        std::fs::create_dir(env.dir("a/sub")).unwrap();
        let pipe = CString::new(env.dir("a/pipe").as_os_str().as_bytes()).unwrap();
        // SAFETY: `pipe` is a NUL-terminated path.
        assert_eq!(unsafe { libc::mkfifo(pipe.as_ptr(), 0o600) }, 0);

        let v = env.json(&["--json", "scan", "--prune", "--yes"]);
        assert_eq!(
            v["unavailable"],
            json!([{"root": env.s("a"), "reason": REASON}]),
            "{v}"
        );
        assert_eq!(v["roots"], json!([]));
        assert_eq!(v["pruned"], json!([]));
        assert!(env.resources().contains("a/one.txt"));
    }

    /// Row 2: A root whose walk yields only a skip (its `.haliignore` is a directory, so nothing
    /// is walked) is unavailable, and the skip is still reported (spec §7). Its Resources are
    /// not listed as missing.
    #[test]
    fn unavailable_empty_root_keeps_its_skips() {
        let env = Env::new();
        env.put("a/one.txt", b"one\n");
        env.put("a/sub/two.txt", b"two two\n");
        env.scan_root("a", &[]);
        env.remove("a/one.txt");
        env.remove("a/sub/two.txt");
        std::fs::create_dir(env.dir("a/.haliignore")).unwrap();

        let v = env.json(&["--json", "scan", "--prune", "--yes"]);
        assert_eq!(
            v["unavailable"],
            json!([{"root": env.s("a"), "reason": REASON}]),
            "{v}"
        );
        assert_eq!(v["roots"], json!([]));
        assert_eq!(v["pruned"], json!([]));
        assert_eq!(v["missing"], json!([]));
        assert_eq!(
            v["skipped"],
            json!([{"path": env.s("a/.haliignore"), "reason": "bad_ignore_file"}]),
            "{v}"
        );
        assert_eq!(v["counts"]["skipped"], 1, "{v}");
        let ttl = env.resources();
        assert!(ttl.contains("a/one.txt") && ttl.contains("a/sub/two.txt"));
    }

    /// Row 1: An emptied root nested in a root that is scanned keeps its Resources: the outer
    /// root does not prune them. (Green already: a guard.)
    #[test]
    fn emptied_nested_root_is_not_pruned_by_outer_root() {
        let env = Env::new();
        env.put("o/keep.txt", b"keep me here\n");
        env.put("o/in/x.txt", b"x\n");
        env.scan_root("o", &[]);
        env.scan_root("o/in", &[]);
        env.remove("o/in/x.txt");

        let v = env.json(&["--json", "scan", "--prune", "--yes"]);
        assert_eq!(
            v["unavailable"],
            json!([{"root": env.s("o/in"), "reason": REASON}]),
            "{v}"
        );
        assert_eq!(v["roots"], json!([env.s("o")]));
        assert_eq!(v["pruned"], json!([]), "{v}");
        assert!(env.resources().contains("o/in/x.txt"));
    }

    /// Row 3: An empty root with nothing cataloged under it is scanned as usual. (Green before
    /// #163: a guard.)
    #[test]
    fn empty_root_without_resources_is_scanned() {
        let env = Env::new();
        env.scan_root("a", &[]);
        let v = env.json(&["--json", "scan", "--prune", "--yes"]);
        assert_eq!(v["roots"], json!([env.s("a")]), "{v}");
        assert_eq!(v["unavailable"], json!([]));
    }

    /// Row 4: `scan <root> --prune` on the emptied directory still forgets its Resources. (Green
    /// before #163: a guard.)
    #[test]
    fn explicit_scan_prunes_emptied_root() {
        let env = emptied_scene();
        let root = env.s("a");
        let v = env.json(&["--json", "scan", root.as_str(), "--prune", "--yes"]);
        assert_eq!(
            paths(&v["pruned"]),
            [env.s("a/one.txt"), env.s("a/sub/two.txt")],
            "{v}"
        );
        let ttl = env.resources();
        assert!(!ttl.contains("a/one.txt") && !ttl.contains("a/sub/two.txt"));
    }
}
