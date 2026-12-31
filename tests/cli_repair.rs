//! Goal tests for #98 through the real binary: `unrelate` and `forget`, their `--dry-run` forms
//! included, proceed when they add no SHACL violation that was not there before (spec §2.7,
//! §9.1, §9.8). Locked golden snapshots sit in tests/snapshots/ (hand-written from the spec and
//! the issue's contract): `cli_repair__unrelate_dangling_json` (stdout) and
//! `cli_repair__repair_refused_json_envelope` (stderr). The store is tests/fixtures/relations.

#[cfg(feature = "goal")]
mod goal {
    use assert_cmd::Command;
    use serde_json::Value;
    use std::collections::BTreeMap;
    use std::path::{Path, PathBuf};
    use std::time::Duration;
    use tempfile::TempDir;

    const R1: &str = "0192f0c4-0000-7000-8000-000000000701";
    const R2: &str = "0192f0c4-0000-7000-8000-000000000702";
    const R3: &str = "0192f0c4-0000-7000-8000-000000000703";
    const R5: &str = "0192f0c4-0000-7000-8000-000000000705";
    const GONE: &str = "0192f0c4-0000-7000-8000-000000000799";
    const GONE2: &str = "0192f0c4-0000-7000-8000-000000000798";

    struct Env {
        root: TempDir,
    }

    struct Out {
        code: Option<i32>,
        stdout: String,
        stderr: String,
    }

    impl Env {
        /// The `relations` fixture in the data dir, with these triples appended to resources.ttl:
        /// each is a relation from a Resource to a UUID that nothing has.
        fn with_dangling(dangling: &[(&str, &str, &str)]) -> Env {
            let env = Env {
                root: tempfile::tempdir().unwrap(),
            };
            for d in ["cfg", "home", "data"] {
                std::fs::create_dir_all(env.root.path().join(d)).unwrap();
            }
            let fixture = Path::new(env!("CARGO_MANIFEST_DIR")).join("tests/fixtures/relations");
            for entry in std::fs::read_dir(&fixture).unwrap() {
                let entry = entry.unwrap();
                std::fs::copy(entry.path(), env.data().join(entry.file_name())).unwrap();
            }
            let path = env.data().join("resources.ttl");
            let mut text = std::fs::read_to_string(&path).unwrap();
            for (from, predicate, to) in dangling {
                text.push_str(&format!(
                    "<urn:uuid:{from}> {predicate} <urn:uuid:{to}> .\n"
                ));
            }
            std::fs::write(path, text).unwrap();
            env
        }

        fn data(&self) -> PathBuf {
            self.root.path().join("data")
        }

        fn exec(&self, tty: bool, stdin: &str, args: &[&str]) -> Out {
            let mut cmd = Command::cargo_bin("hali").unwrap();
            cmd.env_clear()
                .env("XDG_CONFIG_HOME", self.root.path().join("cfg"))
                .env("HOME", self.root.path().join("home"))
                .env("HALI_DATA_DIR", self.data())
                .env("HALI_TEST_NOW", "2026-10-24T09:30:00Z")
                .env("HALI_TEST_ID_SEED", "1")
                .timeout(Duration::from_secs(30));
            if tty {
                cmd.env("HALI_TEST_TTY", "1");
            }
            let out = cmd
                .write_stdin(stdin.as_bytes().to_vec())
                .args(args)
                .output()
                .unwrap();
            Out {
                code: out.status.code(),
                stdout: String::from_utf8(out.stdout).unwrap(),
                stderr: String::from_utf8(out.stderr).unwrap(),
            }
        }

        /// No terminal: piped stdin holding `y`, which must never be read as an answer.
        fn run(&self, args: &[&str]) -> Out {
            self.exec(false, "y\n", args)
        }

        /// The names and bytes of every file in the data dir.
        fn state(&self) -> BTreeMap<String, Vec<u8>> {
            std::fs::read_dir(self.data())
                .unwrap()
                .map(|e| e.unwrap())
                .filter(|e| e.file_name() != ".lock")
                .map(|e| {
                    (
                        e.file_name().into_string().unwrap(),
                        std::fs::read(e.path()).unwrap(),
                    )
                })
                .collect()
        }

        /// `(focus node, value)` of every violation `validate` reports.
        fn violations(&self) -> Vec<(String, String)> {
            let out = self.run(&["--json", "validate"]);
            let v: Value = serde_json::from_str(&out.stdout)
                .unwrap_or_else(|e| panic!("{e}: {} {}", out.stdout, out.stderr));
            v["results"]
                .as_array()
                .unwrap()
                .iter()
                .map(|r| {
                    let text = |k: &str| r[k].as_str().unwrap().to_string();
                    (text("focus_node"), text("value"))
                })
                .collect()
        }
    }

    fn nt(id: &str) -> String {
        format!("<urn:uuid:{id}>")
    }

    fn succeeded(out: &Out) {
        assert_eq!(out.code, Some(0), "{}", out.stderr);
        assert_eq!(out.stderr, "");
    }

    fn two_dangling() -> Env {
        Env::with_dangling(&[
            (R5, "dcterms:references", GONE),
            (R5, "dcterms:references", GONE2),
        ])
    }

    /// Row 1.
    #[test]
    fn unrelate_two_dangling_then_validate_conforms() {
        let env = two_dangling();
        assert_eq!(env.violations().len(), 2);
        succeeded(&env.run(&["unrelate", R5, "dcterms:references", GONE]));
        assert_eq!(env.violations(), [(nt(R5), nt(GONE2))]);
        succeeded(&env.run(&["unrelate", R5, "dcterms:references", GONE2]));
        succeeded(&env.run(&["validate"]));
        assert!(env.violations().is_empty());
    }

    /// Row 1: the output of a repair is that of any `unrelate`.
    #[test]
    fn unrelate_dangling_json() {
        let env = two_dangling();
        let out = env.run(&["--json", "unrelate", R5, "dcterms:references", GONE]);
        succeeded(&out);
        // The locked snapshots are named without the `goal__` module segment.
        insta::with_settings!({prepend_module_to_snapshot => false}, {
            insta::assert_snapshot!("cli_repair__unrelate_dangling_json", out.stdout);
        });
        assert_eq!(env.violations(), [(nt(R5), nt(GONE2))]);
    }

    /// Row 2.
    #[test]
    fn forget_yes_proceeds_past_existing_violation() {
        for args in [vec![R5], vec![R2, "--force"]] {
            let env = Env::with_dangling(&[(R1, "dcterms:relation", GONE)]);
            let mut all = vec!["forget", "--yes"];
            all.extend(&args);
            succeeded(&env.run(&all));
            let shown = env.run(&["show", args[0]]);
            assert_eq!(shown.code, Some(1), "still cataloged: {}", shown.stdout);
            assert_eq!(env.violations(), [(nt(R1), nt(GONE))]);
        }
    }

    /// Row 3.
    #[test]
    fn dry_run_repairs_report_and_write_nothing() {
        let env = two_dangling();
        let before = env.state();
        for args in [
            vec!["unrelate", R5, "dcterms:references", GONE],
            vec!["forget", R5],
            vec!["forget", R2, "--force"],
        ] {
            let mut all = vec!["--json", "--dry-run"];
            all.extend(&args);
            let out = env.run(&all);
            succeeded(&out);
            let v: Value = serde_json::from_str(&out.stdout).unwrap();
            assert_eq!(v["dry_run"], true, "{args:?}: {v}");
            assert!(!v["changes"].as_array().unwrap().is_empty(), "{args:?}");
            assert_eq!(env.state(), before, "{args:?} wrote");
        }
    }

    /// Row 4: the confirmation still comes after the SHACL check.
    #[test]
    fn forget_asks_in_nonconforming_store() {
        let env = Env::with_dangling(&[(R1, "dcterms:relation", GONE)]);
        let before = env.state();

        let out = env.run(&["--json", "forget", R5]);
        assert_eq!(out.code, Some(1), "{}", out.stderr);
        let v: Value = serde_json::from_str(&out.stderr).unwrap();
        assert_eq!(v["error"]["rule"], "CONFIRMATION_REQUIRED", "{v}");
        assert_eq!(env.state(), before);

        let question = format!("forget resource {R5} ");
        let out = env.exec(true, "n\n", &["forget", R5]);
        assert_eq!(out.code, Some(1), "{}", out.stderr);
        assert!(out.stderr.starts_with(&question), "{}", out.stderr);
        assert_eq!(env.state(), before);

        let out = env.exec(true, "y\n", &["forget", R5]);
        assert_eq!(out.code, Some(0), "{}", out.stderr);
        assert!(out.stderr.starts_with(&question), "{}", out.stderr);
        assert_ne!(env.state(), before);
    }

    /// Row 5: forgetting r3 would leave `r5 quotes r3`, held in extensions.ttl, pointing at no
    /// Resource. The violation already there (r5's dangling relation) is not listed.
    #[test]
    fn repair_refused_json_envelope() {
        let env = Env::with_dangling(&[(R5, "dcterms:relation", GONE)]);
        let before = env.state();
        let out = env.run(&["--json", "forget", R3, "--force", "--yes"]);
        assert_eq!(out.code, Some(1), "{}", out.stderr);
        assert_eq!(out.stdout, "");
        insta::with_settings!({prepend_module_to_snapshot => false}, {
            insta::assert_snapshot!("cli_repair__repair_refused_json_envelope", out.stderr);
        });
        assert_eq!(env.state(), before);
    }
}
