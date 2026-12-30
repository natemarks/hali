//! Goal tests for `hali concept add --alt` through the real binary (#74, spec §9.1). The
//! golden snapshots (`cli_concept_add_alt__*.snap` and
//! `cli_dry_run__concept_add_dry_run_json_alt.snap` in tests/snapshots) are hand-written from
//! the spec and the issue's contract.
//!
//! Every run sets HALI_DATA_DIR / XDG_CONFIG_HOME / HOME to temp dirs and clears the rest of
//! the environment, so the real store and config are never read.

#[cfg(feature = "goal")]
mod goal {
    use assert_cmd::Command;
    use serde_json::Value;
    use std::path::{Path, PathBuf};
    use tempfile::TempDir;

    struct Env {
        _root: TempDir,
        data: PathBuf,
        cfg: PathBuf,
        home: PathBuf,
    }

    struct Out {
        code: Option<i32>,
        stdout: String,
        stderr: String,
    }

    impl Env {
        fn new() -> Env {
            let root = tempfile::tempdir().unwrap();
            let data = root.path().join("data");
            let cfg = root.path().join("cfg");
            let home = root.path().join("home");
            std::fs::create_dir_all(&cfg).unwrap();
            std::fs::create_dir_all(&home).unwrap();
            Env {
                _root: root,
                data,
                cfg,
                home,
            }
        }

        /// Copies tests/fixtures/store into the data dir.
        fn with_store() -> Env {
            let env = Env::new();
            std::fs::create_dir_all(&env.data).unwrap();
            let fixture = Path::new(env!("CARGO_MANIFEST_DIR")).join("tests/fixtures/store");
            for name in ["vocabulary.ttl", "resources.ttl", "extensions.ttl"] {
                std::fs::copy(fixture.join(name), env.data.join(name)).unwrap();
            }
            env
        }

        fn run(&self, args: &[&str]) -> Out {
            let out = Command::cargo_bin("hali")
                .unwrap()
                .env_clear()
                .env("XDG_CONFIG_HOME", &self.cfg)
                .env("HOME", &self.home)
                .env("HALI_DATA_DIR", &self.data)
                .args(args)
                .output()
                .unwrap();
            Out {
                code: out.status.code(),
                stdout: String::from_utf8(out.stdout).unwrap(),
                stderr: String::from_utf8(out.stderr).unwrap(),
            }
        }

        fn ok(&self, args: &[&str]) -> Out {
            let out = self.run(args);
            assert_eq!(out.code, Some(0), "{args:?}: {}", out.stderr);
            out
        }

        fn json(&self, args: &[&str]) -> Value {
            serde_json::from_str(&self.ok(args).stdout).unwrap()
        }

        fn vocabulary(&self) -> String {
            std::fs::read_to_string(self.data.join("vocabulary.ttl")).unwrap()
        }
    }

    // ---- criterion 1 ----------------------------------------------------------------------

    #[test]
    fn alt_labels_resolve_in_show_and_find() {
        let env = Env::new();
        env.ok(&[
            "concept",
            "add",
            "machine learning",
            "--alt",
            "ML",
            "--alt",
            "statistical learning",
        ]);
        for reference in ["ML", "statistical learning"] {
            let v = env.json(&["concept", "show", reference, "--json"]);
            assert_eq!(v["concept"]["id"], "machine-learning", "{reference}");
            assert_eq!(
                v["concept"]["alt_labels"],
                serde_json::json!(["ML", "statistical learning"])
            );
        }

        let notes = env.home.join("notes.txt");
        std::fs::write(&notes, "some notes\n").unwrap();
        env.ok(&["add", notes.to_str().unwrap(), "--tag", "machine learning"]);
        for reference in ["ML", "statistical learning"] {
            let v = env.json(&["find", "--tag", reference, "--json"]);
            let results = v["results"].as_array().unwrap();
            assert_eq!(results.len(), 1, "{reference}: {v}");
            assert_eq!(results[0]["title"], "notes", "{reference}");
        }
    }

    #[test]
    fn concept_add_alt_json() {
        let env = Env::new();
        let out = env.ok(&[
            "concept",
            "add",
            "machine learning",
            "--alt",
            "statistical learning",
            "--alt",
            "ML",
            "--json",
        ]);
        assert_eq!(out.stderr, "");
        // The locked snapshot is named without the `goal__` module segment.
        insta::with_settings!({prepend_module_to_snapshot => false}, {
            insta::assert_snapshot!("cli_concept_add_alt__concept_add_alt_json", out.stdout);
        });
    }

    // ---- criterion 2 ----------------------------------------------------------------------

    #[test]
    fn duplicate_alt_is_silent() {
        let env = Env::new();
        let out = env.ok(&[
            "concept",
            "add",
            "machine learning",
            "--alt",
            "Machine  Learning",
            "--alt",
            "ML",
            "--alt",
            " ml ",
        ]);
        assert_eq!(
            out.stdout,
            "added concept machine-learning \"machine learning\"\n"
        );
        assert_eq!(out.stderr, "");
        let v = env.json(&["concept", "show", "machine-learning", "--json"]);
        assert_eq!(v["concept"]["alt_labels"], serde_json::json!(["ML"]));
    }

    // ---- criterion 3 ----------------------------------------------------------------------

    #[test]
    fn alt_label_taken_json_envelope() {
        let env = Env::with_store();
        let before = env.vocabulary();
        let out = env.run(&[
            "concept",
            "add",
            "deep learning",
            "--alt",
            "  LD ",
            "--json",
        ]);
        assert_eq!(out.code, Some(1), "{}", out.stderr);
        assert_eq!(out.stdout, "");
        assert_eq!(env.vocabulary(), before);
        // The locked snapshot is named without the `goal__` module segment.
        insta::with_settings!({prepend_module_to_snapshot => false}, {
            insta::assert_snapshot!("cli_concept_add_alt__alt_label_taken_json_envelope", out.stderr);
        });
    }

    // ---- criterion 4 ----------------------------------------------------------------------

    #[test]
    fn invalid_alt_is_usage_error() {
        for (bad, message) in [
            ("", "a label must not be empty"),
            ("   ", "a label must not be empty"),
            ("!!!", "a label needs at least one letter or digit"),
            ("a\u{7}b", "a label must not contain control characters"),
        ] {
            let env = Env::new();
            let out = env.run(&["concept", "add", "machine learning", "--alt", bad]);
            assert_eq!(out.code, Some(2), "{bad:?}: {}", out.stderr);
            assert_eq!(out.stdout, "", "{bad:?}");
            assert!(out.stderr.contains("--alt <LABEL>"), "{}", out.stderr);
            assert!(out.stderr.contains(message), "{bad:?}: {}", out.stderr);
            assert!(!env.data.exists(), "{bad:?}: nothing is written");
        }
    }

    // ---- criterion 5 ----------------------------------------------------------------------

    #[test]
    fn error_order() {
        let env = Env::with_store();
        let before = env.vocabulary();
        let add = |args: &[&str]| {
            let mut all = vec!["--json", "concept", "add"];
            all.extend(args);
            let out = env.run(&all);
            assert_eq!(out.stdout, "", "{args:?}");
            assert_eq!(env.vocabulary(), before, "{args:?}");
            out
        };

        // (1) usage errors: the label, then the aliases in argument order.
        let out = add(&["!!!", "--broader", "nope", "--alt", ""]);
        assert_eq!(out.code, Some(2), "{}", out.stderr);
        assert!(out.stderr.contains("for '<LABEL>'"), "{}", out.stderr);
        let out = add(&[
            "machine learning",
            "--broader",
            "nope",
            "--alt",
            "!!!",
            "--alt",
            "",
        ]);
        assert_eq!(out.code, Some(2), "{}", out.stderr);
        assert!(out.stderr.contains("'!!!'"), "{}", out.stderr);
        assert!(out.stderr.contains("--alt <LABEL>"), "{}", out.stderr);

        let error = |args: &[&str]| -> Value {
            let out = add(args);
            assert_eq!(out.code, Some(1), "{args:?}: {}", out.stderr);
            serde_json::from_str::<Value>(&out.stderr).unwrap()["error"].clone()
        };

        // (2) unknown --broader, (3) the label, (4) the first taken alias.
        let e = error(&["machine learning", "--alt", "ld", "--broader", "nope"]);
        assert_eq!(e["rule"], "UNKNOWN_CONCEPT");
        let e = error(&["machine learning", "--alt", "ld"]);
        assert_eq!(e["rule"], "LABEL_TAKEN");
        assert_eq!(e["details"]["concept"], "ml");
        let e = error(&["deep learning", "--alt", "semantic web", "--alt", "ld"]);
        assert_eq!(e["rule"], "LABEL_TAKEN");
        assert_eq!(e["details"]["concept"], "semantic-web");
    }

    // ---- criterion 6 ----------------------------------------------------------------------

    #[test]
    fn concept_add_alt_dry_run_json() {
        let env = Env::new();
        let out = env.ok(&[
            "--dry-run",
            "concept",
            "add",
            "machine learning",
            "--alt",
            "statistical learning",
            "--alt",
            "ML",
            "--json",
        ]);
        assert_eq!(out.stderr, "");
        assert!(!env.data.exists(), "a dry run writes nothing");
        // The locked snapshot is named without the `goal__` module segment.
        insta::with_settings!({prepend_module_to_snapshot => false}, {
            insta::assert_snapshot!("cli_dry_run__concept_add_dry_run_json_alt", out.stdout);
        });
    }

    #[test]
    fn concept_add_alt_dry_run_text() {
        let env = Env::new();
        let out = env.ok(&[
            "--dry-run",
            "concept",
            "add",
            "machine learning",
            "--alt",
            "ML",
        ]);
        assert_eq!(
            out.stdout,
            "would add concept machine-learning \"machine learning\"\n\
             + <https://w3id.org/hali#machine-learning> <http://www.w3.org/1999/02/22-rdf-syntax-ns#type> <http://www.w3.org/2004/02/skos/core#Concept> .\n\
             + <https://w3id.org/hali#machine-learning> <http://www.w3.org/2004/02/skos/core#altLabel> \"ML\"@en .\n\
             + <https://w3id.org/hali#machine-learning> <http://www.w3.org/2004/02/skos/core#inScheme> <https://w3id.org/hali#topics> .\n\
             + <https://w3id.org/hali#machine-learning> <http://www.w3.org/2004/02/skos/core#prefLabel> \"machine learning\"@en .\n\
             + <https://w3id.org/hali#topics> <http://www.w3.org/1999/02/22-rdf-syntax-ns#type> <http://www.w3.org/2004/02/skos/core#ConceptScheme> .\n"
        );
        assert_eq!(out.stderr, "note: dry run; nothing was written\n");
        assert!(!env.data.exists(), "a dry run writes nothing");
    }

    // ---- criterion 7 ----------------------------------------------------------------------

    #[test]
    fn help_lists_alt() {
        let env = Env::new();
        let out = env.ok(&["concept", "add", "--help"]);
        assert!(out.stdout.contains("--alt <LABEL>"), "{}", out.stdout);
        assert!(
            out.stdout
                .lines()
                .any(|l| l.starts_with("  hali ") && l.contains(" --alt ")),
            "no help example uses --alt:\n{}",
            out.stdout
        );
    }
}
