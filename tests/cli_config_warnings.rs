//! Goal tests for the unknown-config-key warnings through the real binary (#190).
//!
//! Every run sets HALI_DATA_DIR / XDG_CONFIG_HOME / HOME to temp dirs and clears the rest of
//! the environment, so the real store and config are never read.

#[cfg(feature = "goal")]
mod goal {
    use assert_cmd::cargo::cargo_bin;
    use serde_json::Value;
    use std::path::PathBuf;
    use std::process::{Command, Stdio};
    use tempfile::TempDir;

    const TYPO: &str = "[open]\neditors = [\"text/html\"]\n";
    const KNOWN: &str = r#"
[user]
name = "Nate"
[vocabulary]
language = "en"
[files]
dir = "~/Documents/hali"
[open]
editor = ["text/html"]
system = ["text/csv"]
[scan]
exclude = ["*.tmp"]
include_hidden = false
max_size = "1GiB"
"#;

    struct Env {
        root: TempDir,
        cfg: PathBuf,
    }

    struct Out {
        code: Option<i32>,
        stdout: String,
        stderr: String,
    }

    impl Env {
        fn new(config: &str) -> Env {
            Env::with_cfg_dir("cfg", config)
        }

        fn with_cfg_dir(name: &str, config: &str) -> Env {
            let root = tempfile::tempdir().unwrap();
            let cfg = root.path().join(name);
            std::fs::create_dir_all(cfg.join("hali")).unwrap();
            std::fs::create_dir_all(root.path().join("home")).unwrap();
            let env = Env { root, cfg };
            env.write_config(config);
            env
        }

        fn write_config(&self, text: &str) {
            std::fs::write(self.cfg.join("hali/config.toml"), text).unwrap();
        }

        fn command(&self, args: &[&str]) -> Command {
            let mut command = Command::new(cargo_bin("hali"));
            command
                .env_clear()
                .env("XDG_CONFIG_HOME", &self.cfg)
                .env("HOME", self.root.path().join("home"))
                .env("HALI_DATA_DIR", self.root.path().join("data"))
                .current_dir(self.root.path())
                .stdin(Stdio::null())
                .args(args);
            command
        }

        fn run(&self, args: &[&str]) -> Out {
            let out = self.command(args).output().unwrap();
            Out {
                code: out.status.code(),
                stdout: String::from_utf8(out.stdout).unwrap(),
                stderr: String::from_utf8(out.stderr).unwrap(),
            }
        }

        /// Stdout and stderr through one file, so the order of the two streams shows.
        fn merged(&self, args: &[&str]) -> String {
            let path = self.root.path().join("merged");
            let file = std::fs::File::create(&path).unwrap();
            self.command(args)
                .stdout(Stdio::from(file.try_clone().unwrap()))
                .stderr(Stdio::from(file))
                .status()
                .unwrap();
            std::fs::read_to_string(path).unwrap()
        }

        /// The warning line for the unknown key shown as `key`.
        fn warning(&self, key: &str) -> String {
            format!(
                "warning: config file {}: unknown key `{key}` is ignored\n",
                self.cfg.join("hali/config.toml").display()
            )
        }

        fn file(&self, name: &str) -> String {
            let dir = self.root.path().join("files");
            std::fs::create_dir_all(&dir).unwrap();
            let path = dir.join(name);
            std::fs::write(&path, "some notes\n").unwrap();
            path.to_str().unwrap().to_string()
        }
    }

    // ---- criterion 1 ----------------------------------------------------------------------

    #[test]
    fn open_typo_warns_in_text_mode() {
        let env = Env::new(TYPO);
        let out = env.run(&["find"]);
        assert_eq!(out.code, Some(0), "{}", out.stderr);
        assert_eq!(out.stderr, env.warning("[open] editors"));
    }

    #[test]
    fn every_config_reading_branch_warns() {
        let env = Env::new(TYPO);
        let file = env.file("notes.txt");
        let dir = env.root.path().join("files");
        let dir = dir.to_str().unwrap();
        let runs: [&[&str]; 5] = [
            &["add", &file],
            &["scan", dir],
            &["relink"],
            &["query", "SELECT * WHERE { ?s ?p ?o } LIMIT 1"],
            &["find"],
        ];
        for args in runs {
            let out = env.run(args);
            assert_eq!(out.code, Some(0), "{args:?}: {}", out.stderr);
            assert_eq!(out.stderr, env.warning("[open] editors"), "{args:?}");
        }
    }

    // ---- criterion 2 ----------------------------------------------------------------------

    #[test]
    fn one_sorted_line_per_key() {
        let env = Env::new("zeta = 1\n[scan.extra]\na = 1\n[open]\neditors = []\n");
        let out = env.run(&["find"]);
        assert_eq!(out.code, Some(0), "{}", out.stderr);
        assert_eq!(
            out.stderr,
            [
                env.warning("[open] editors"),
                env.warning("[scan] extra"),
                env.warning("zeta"),
            ]
            .concat()
        );
    }

    // ---- criterion 3 (guard) --------------------------------------------------------------

    #[test]
    fn known_keys_print_nothing() {
        let env = Env::new(KNOWN);
        for args in [&["find"][..], &["find", "--json"]] {
            let out = env.run(args);
            assert_eq!(out.code, Some(0), "{args:?}: {}", out.stderr);
            assert_eq!(out.stderr, "", "{args:?}");
        }
    }

    // ---- criterion 4 ----------------------------------------------------------------------

    #[test]
    fn stdout_and_exit_unchanged() {
        let env = Env::new("");
        let added = env.run(&["add", &env.file("notes.txt")]);
        assert_eq!(added.code, Some(0), "{}", added.stderr);

        let runs: [&[&str]; 4] = [
            &["find"],
            &["find", "--json"],
            &["show", "/nonexistent"],
            &["show", "/nonexistent", "--json"],
        ];
        for args in runs {
            env.write_config("");
            let before = env.run(args);
            env.write_config(TYPO);
            let after = env.run(args);
            assert_eq!(after.code, before.code, "{args:?}");
            assert_eq!(after.stdout, before.stdout, "{args:?}");
        }

        env.write_config(TYPO);
        let warning = env.warning("[open] editors");

        // Text mode: the warning comes first, on success and on error.
        for args in [&["find"][..], &["show", "/nonexistent"]] {
            let merged = env.merged(args);
            let rest = merged
                .strip_prefix(&warning)
                .unwrap_or_else(|| panic!("{args:?}: {merged:?}"));
            assert!(!rest.contains("warning:"), "{args:?}: {merged:?}");
        }

        // `--json`: on success the warning comes after stdout.
        let out = env.run(&["find", "--json"]);
        assert_eq!(out.stderr, warning);
        assert_eq!(
            env.merged(&["find", "--json"]),
            format!("{}{warning}", out.stdout)
        );
    }

    // ---- criterion 5 (guard) --------------------------------------------------------------

    #[test]
    fn json_error_stderr_stays_one_envelope() {
        let env = Env::new(TYPO);
        let out = env.run(&["show", "/nonexistent", "--json"]);
        assert_eq!(out.code, Some(1), "{}", out.stderr);
        assert_eq!(out.stdout, "");
        let envelope: Value =
            serde_json::from_str(&out.stderr).unwrap_or_else(|e| panic!("{e}: {:?}", out.stderr));
        assert_eq!(envelope["error"]["rule"], "UNKNOWN_RESOURCE");
    }

    // ---- criterion 6 ----------------------------------------------------------------------

    #[test]
    fn key_and_path_are_escaped() {
        let env = Env::with_cfg_dir("c\u{1b}[31mX", "[open]\n\"k\\u001b[31m\\n\" = 1\n");
        let out = env.run(&["find"]);
        assert_eq!(out.code, Some(0), "{}", out.stderr);
        let expected = format!(
            "warning: config file {}/c\\u{{1b}}[31mX/hali/config.toml: unknown key \
             `[open] k\\u{{1b}}[31m\\u{{a}}` is ignored\n",
            env.root.path().display()
        );
        assert_eq!(out.stderr, expected);
    }

    // ---- criterion 7 (guard) --------------------------------------------------------------

    #[test]
    fn invalid_config_has_no_warnings() {
        let env = Env::new("[open]\neditors = []\neditor = 3\n");
        let text = env.run(&["find"]);
        assert_eq!(text.code, Some(3), "{}", text.stderr);
        assert!(text.stderr.starts_with("error: "), "{:?}", text.stderr);
        assert!(!text.stderr.contains("warning:"), "{:?}", text.stderr);

        let json = env.run(&["find", "--json"]);
        assert_eq!(json.code, Some(3), "{}", json.stderr);
        let envelope: Value =
            serde_json::from_str(&json.stderr).unwrap_or_else(|e| panic!("{e}: {:?}", json.stderr));
        assert_eq!(envelope["error"]["rule"], "CONFIG_INVALID");
    }

    // ---- criterion 8 (guard) --------------------------------------------------------------

    #[test]
    fn schema_and_help_do_not_warn() {
        let env = Env::new(TYPO);
        let runs: [&[&str]; 9] = [
            &["schema"],
            &["generate", "man"],
            &["generate", "completions", "bash"],
            &["help"],
            &["help", "agents"],
            &["skill", "install", "--print"],
            &["--help"],
            &["find", "--help"],
            &["--version"],
        ];
        for args in runs {
            let out = env.run(args);
            assert_eq!(out.code, Some(0), "{args:?}: {}", out.stderr);
            assert_eq!(out.stderr, "", "{args:?}");
        }
    }
}
