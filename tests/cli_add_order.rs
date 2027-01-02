//! Goal tests for the error order of `hali add` (#77), through the real binary: unknown `--type`
//! and `--tag` references are reported before any file is opened or hashed, and usage errors
//! still come first. Every run uses temp dirs and a cleared environment.

// The goal tag is on the module, so nothing here is built without it until the goal is settled.
#[cfg(feature = "goal")]
mod goal {
    use assert_cmd::Command;
    use serde_json::Value;
    use std::os::unix::fs::PermissionsExt;
    use std::path::PathBuf;
    use std::time::Duration;
    use tempfile::TempDir;

    struct Env {
        _root: TempDir,
        root: PathBuf,
    }

    struct Out {
        code: Option<i32>,
        stdout: String,
        stderr: String,
    }

    impl Env {
        fn new() -> Env {
            let tmp = tempfile::tempdir().unwrap();
            let root = std::fs::canonicalize(tmp.path()).unwrap();
            for d in ["cfg", "home", "files"] {
                std::fs::create_dir_all(root.join(d)).unwrap();
            }
            Env { _root: tmp, root }
        }

        fn data(&self) -> PathBuf {
            self.root.join("data")
        }

        /// A path under files/, whether or not anything is there.
        fn path(&self, name: &str) -> String {
            self.root
                .join("files")
                .join(name)
                .to_str()
                .unwrap()
                .to_string()
        }

        fn file(&self, name: &str, contents: &str) -> String {
            let path = self.path(name);
            std::fs::write(&path, contents).unwrap();
            path
        }

        fn run(&self, args: &[&str]) -> Out {
            let out = Command::cargo_bin("hali")
                .unwrap()
                .env_clear()
                .env("XDG_CONFIG_HOME", self.root.join("cfg"))
                .env("HOME", self.root.join("home"))
                .env("HALI_DATA_DIR", self.data())
                .args(args)
                .timeout(Duration::from_secs(30))
                .output()
                .unwrap();
            Out {
                code: out.status.code(),
                stdout: String::from_utf8(out.stdout).unwrap(),
                stderr: String::from_utf8(out.stderr).unwrap(),
            }
        }

        /// Catalogs one file, so there is a store that a failed run must leave alone.
        fn seed(&self) -> String {
            let path = self.file("notes.txt", "hello\n");
            let out = self.run(&["--json", "add", &path]);
            assert_eq!(out.code, Some(0), "{}", out.stderr);
            path
        }

        fn store_bytes(&self) -> Vec<u8> {
            std::fs::read(self.data().join("resources.ttl")).unwrap()
        }

        /// `--json <args>` fails with `code` and `rule`, prints nothing on stdout and leaves
        /// the store as it was; returns the error object.
        fn fails(&self, args: &[&str], code: i32, rule: &str) -> Value {
            let before = self.store_bytes();
            let mut all = vec!["--json"];
            all.extend_from_slice(args);
            let out = self.run(&all);
            assert_eq!(out.code, Some(code), "{args:?}: {}", out.stderr);
            assert_eq!(out.stdout, "", "{args:?}");
            let v: Value = serde_json::from_str(&out.stderr)
                .unwrap_or_else(|e| panic!("not JSON ({e}): {:?}", out.stderr));
            assert_eq!(v["error"]["rule"], rule, "{args:?}: {}", out.stderr);
            assert_eq!(self.store_bytes(), before, "{args:?} changed the store");
            v["error"].clone()
        }

        fn unknown_tag(&self, path: &str) {
            let e = self.fails(&["add", path, "--tag", "nope"], 1, "UNKNOWN_CONCEPT");
            assert_eq!(e["details"]["concept"], "nope");
        }
    }

    #[test]
    fn unknown_tag_beats_missing_file() {
        let env = Env::new();
        let good = env.seed();
        let missing = env.path("missing.txt");
        env.unknown_tag(&missing);
        // A bad path later in the list changes nothing.
        let e = env.fails(
            &["add", &good, &missing, "--tag", "nope"],
            1,
            "UNKNOWN_CONCEPT",
        );
        assert_eq!(e["details"]["concept"], "nope");
    }

    #[test]
    fn unknown_type_beats_missing_file() {
        let env = Env::new();
        env.seed();
        let missing = env.path("missing.txt");
        let e = env.fails(&["add", &missing, "--type", "Nope"], 1, "UNKNOWN_TYPE");
        assert_eq!(e["details"]["type"], "Nope");
    }

    #[test]
    fn unknown_type_beats_unknown_tag_and_missing_file() {
        let env = Env::new();
        env.seed();
        let missing = env.path("missing.txt");
        let e = env.fails(
            &[
                "add", &missing, "--tag", "nope", "--type", "First", "--type", "Second",
            ],
            1,
            "UNKNOWN_TYPE",
        );
        assert_eq!(e["details"]["type"], "First");
    }

    #[test]
    fn unknown_tag_beats_unreadable_file() {
        // SAFETY: geteuid has no preconditions.
        if unsafe { libc::geteuid() } == 0 {
            return; // root reads a mode 000 file
        }
        let env = Env::new();
        env.seed();
        let path = env.file("locked.txt", "secret\n");
        std::fs::set_permissions(&path, std::fs::Permissions::from_mode(0o000)).unwrap();
        env.unknown_tag(&path);
    }

    #[test]
    fn unknown_tag_beats_directory() {
        let env = Env::new();
        env.seed();
        let dir = env.path("folder");
        std::fs::create_dir(&dir).unwrap();
        env.unknown_tag(&dir);
    }

    #[test]
    fn unknown_tag_beats_possible_move() {
        let env = Env::new();
        let old = env.seed();
        let moved = env.path("renamed.txt");
        std::fs::rename(&old, &moved).unwrap();
        // The setup is a possible move when every reference is known.
        env.fails(&["add", &moved], 1, "POSSIBLE_MOVE");
        env.unknown_tag(&moved);
    }

    #[test]
    fn usage_errors_beat_unknown_tag() {
        let env = Env::new();
        let good = env.seed();
        let other = env.file("other.txt", "other\n");
        env.fails(
            &["add", &good, &other, "--title", "T", "--tag", "nope"],
            2,
            "USAGE",
        );
        let own = env.data().join("resources.ttl");
        env.fails(&["add", own.to_str().unwrap(), "--tag", "nope"], 2, "USAGE");
    }

    // The argument parser rejects a bad title, so this holds before #77 too; it must stay so.
    #[test]
    fn invalid_title_beats_unknown_tag() {
        let env = Env::new();
        let good = env.seed();
        let missing = env.path("missing.txt");
        let rejected = |path: &str, title: &str| {
            let before = env.store_bytes();
            let out = env.run(&["--json", "add", path, "--title", title, "--tag", "nope"]);
            assert_eq!(out.code, Some(2), "{title:?}: {}", out.stderr);
            assert_eq!(out.stdout, "");
            assert!(out.stderr.contains("a title must not"), "{}", out.stderr);
            assert_eq!(env.store_bytes(), before);
        };
        for title in ["", "   ", "a\nb"] {
            rejected(&good, title);
            rejected(&missing, title);
        }
        // It is reported before the store is read, so a broken store does not hide it.
        std::fs::write(env.data().join("resources.ttl"), "not turtle {{{").unwrap();
        rejected(&good, "");
    }
}
