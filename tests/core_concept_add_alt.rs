//! Goal tests for `core::concept::add` with alternative labels (#74, spec §9.1).
//!
//! Assumed API:
//!   `concept::add(&Context, &mut Store, label: &str, broader: &[String], alt: &[String])
//!        -> Result<Mutation<Concept>, Error>`

#[cfg(feature = "goal")]
mod goal {
    use hali::core::{Context, Error, FixedClock, SeededIdGen, concept};
    use hali::storage::{File, Store};
    use std::path::{Path, PathBuf};

    fn ctx(language: &str) -> Context {
        Context::new(
            language,
            Box::new(FixedClock::new("2026-10-24T09:30:00Z")),
            Box::new(SeededIdGen::new(1)),
        )
    }

    /// Concepts: `ml` "machine learning", `linked-data` "linked data" (alt "LD",
    /// "linkeddata"), `semantic-web` "semantic web", `a-first` "Zulu".
    fn fixture(name: &str) -> PathBuf {
        Path::new(env!("CARGO_MANIFEST_DIR"))
            .join("tests/fixtures")
            .join(name)
    }

    fn empty_store() -> (Store, tempfile::TempDir) {
        let dir = tempfile::tempdir().unwrap();
        (hali::storage::load(dir.path()).unwrap(), dir)
    }

    fn filled_store() -> Store {
        hali::storage::load(&fixture("store")).unwrap()
    }

    fn turtle(store: &Store) -> String {
        hali::storage::to_turtle(store, File::Vocabulary)
    }

    fn strs(values: &[&str]) -> Vec<String> {
        values.iter().map(|v| v.to_string()).collect()
    }

    /// The add is refused and the store is unchanged.
    fn refused(store: &mut Store, label: &str, broader: &[&str], alt: &[&str]) -> Error {
        let before = turtle(store);
        let err = concept::add(&ctx("en"), store, label, &strs(broader), &strs(alt))
            .expect_err(&format!("{label:?} {broader:?} {alt:?} must be refused"));
        assert_eq!(turtle(store), before, "{label:?} {broader:?} {alt:?}");
        err
    }

    // ---- criterion 1 ----------------------------------------------------------------------

    #[test]
    fn add_writes_alt_labels() {
        for language in ["en", "de"] {
            let (mut store, _dir) = empty_store();
            let c = concept::add(
                &ctx(language),
                &mut store,
                "machine learning",
                &[],
                &strs(&["  statistical \t learning ", "ML"]),
            )
            .unwrap()
            .value;
            // Normalised, and sorted as `concept show` sorts them.
            assert_eq!(c.alt_labels, ["ML", "statistical learning"]);

            let shown = concept::show(&ctx(language), &store, "ML").unwrap();
            assert_eq!(shown.id, "machine-learning");
            assert_eq!(shown.alt_labels, ["ML", "statistical learning"]);

            let ttl = turtle(&store);
            assert!(
                ttl.contains(&format!(
                    "skos:altLabel \"ML\"@{language} , \"statistical learning\"@{language}"
                )),
                "{ttl}"
            );
        }
    }

    #[test]
    fn slug_ignores_alts() {
        let (mut store, _dir) = empty_store();
        let c = concept::add(&ctx("en"), &mut store, "Rust", &[], &strs(&["AAA first"]))
            .unwrap()
            .value;
        assert_eq!(c.id, "rust");
        assert_eq!(c.label, "Rust");
        assert_eq!(c.alt_labels, ["AAA first"]);
    }

    // ---- criterion 2 ----------------------------------------------------------------------

    #[test]
    fn alt_equal_to_pref_or_earlier_alt_is_dropped() {
        let (mut store, _dir) = empty_store();
        let c = concept::add(
            &ctx("en"),
            &mut store,
            "machine learning",
            &[],
            &strs(&["Machine   LEARNING", "ML", " ml ", "Ml"]),
        )
        .unwrap()
        .value;
        // The first spelling is kept.
        assert_eq!(c.alt_labels, ["ML"]);
        let ttl = turtle(&store);
        assert!(!ttl.contains("LEARNING"), "{ttl}");
        assert!(!ttl.contains("\"ml\""), "{ttl}");
        assert!(!ttl.contains("\"Ml\""), "{ttl}");
    }

    // ---- criterion 3 ----------------------------------------------------------------------

    #[test]
    fn alt_taken_by_pref_or_alt_is_label_taken() {
        for (alt, label, holder) in [
            ("  Machine   LEARNING ", "Machine LEARNING", "ml"),
            ("ld", "ld", "linked-data"),
        ] {
            let mut store = filled_store();
            let err = refused(&mut store, "deep learning", &[], &["fine", alt]);
            assert_eq!(err.rule, "LABEL_TAKEN");
            assert_eq!(
                err.message,
                format!("label \"{label}\"@en is already used by Concept {holder}")
            );
            assert_eq!(err.details["label"], label);
            assert_eq!(err.details["language"], "en");
            assert_eq!(err.details["concept"], holder);
            assert_eq!(err.suggested_command.as_deref(), Some("hali concept list"));
        }
    }

    #[test]
    fn alt_taken_only_in_configured_language() {
        let mut store = filled_store();
        let c = concept::add(
            &ctx("de"),
            &mut store,
            "Maschinelles Lernen",
            &[],
            &strs(&["machine learning", "LD"]),
        )
        .unwrap()
        .value;
        assert_eq!(c.alt_labels, ["LD", "machine learning"]);
    }

    // ---- criterion 4 ----------------------------------------------------------------------

    #[test]
    fn invalid_alt_is_usage_error() {
        for bad in ["", "   ", "!!!", "a\u{7}b", "a\nb"] {
            let (mut store, _dir) = empty_store();
            let as_label = refused(&mut store, bad, &[], &[]);
            let as_alt = refused(&mut store, "machine learning", &[], &["ML", bad]);
            assert_eq!(as_alt.rule, "USAGE", "{bad:?}");
            assert_eq!(as_alt.exit_code(), 2, "{bad:?}");
            assert_eq!(as_alt.message, as_label.message, "{bad:?}");
        }
    }

    // ---- criterion 5 ----------------------------------------------------------------------

    #[test]
    fn error_order() {
        const EMPTY: &str = "a label must not be empty";
        const NO_ALNUM: &str = "a label needs at least one letter or digit";
        let mut store = filled_store();

        // (1) the label, then the aliases in argument order, before anything else.
        let err = refused(&mut store, "!!!", &["nope"], &[""]);
        assert_eq!(err.message, NO_ALNUM);
        let err = refused(
            &mut store,
            "machine learning",
            &["nope"],
            &["ld", "!!!", ""],
        );
        assert_eq!(err.message, NO_ALNUM);
        let err = refused(
            &mut store,
            "machine learning",
            &["nope"],
            &["ld", "", "!!!"],
        );
        assert_eq!(err.message, EMPTY);

        // (2) the first unknown --broader, before any LABEL_TAKEN.
        let err = refused(&mut store, "machine learning", &["nope1", "nope2"], &["ld"]);
        assert_eq!(err.rule, "UNKNOWN_CONCEPT");
        assert_eq!(err.details["concept"], "nope1");

        // (3) LABEL_TAKEN for the label.
        let err = refused(&mut store, "machine learning", &[], &["ld"]);
        assert_eq!(err.rule, "LABEL_TAKEN");
        assert_eq!(err.details["concept"], "ml");

        // (4) LABEL_TAKEN for the first alias another Concept holds.
        let err = refused(
            &mut store,
            "deep learning",
            &[],
            &["new one", "semantic web", "ld"],
        );
        assert_eq!(err.rule, "LABEL_TAKEN");
        assert_eq!(err.details["label"], "semantic web");
        assert_eq!(err.details["concept"], "semantic-web");

        // (5) SHACL last: a shape that every new Concept here violates.
        let dir = tempfile::tempdir().unwrap();
        std::fs::copy(
            fixture("shacl/extension-shape").join("vocabulary.ttl"),
            dir.path().join("vocabulary.ttl"),
        )
        .unwrap();
        let shape =
            std::fs::read_to_string(fixture("shacl/extension-shape").join("extensions.ttl"))
                .unwrap()
                .replace("sh:minCount 1", "sh:minCount 5");
        std::fs::write(dir.path().join("extensions.ttl"), shape).unwrap();
        let mut store = hali::storage::load(dir.path()).unwrap();
        let err = refused(&mut store, "deep learning", &[], &["ML"]);
        assert_eq!(err.rule, "LABEL_TAKEN");
        let err = refused(&mut store, "deep learning", &[], &["DL"]);
        assert_eq!(err.rule, "SHACL_VIOLATION");
    }
}
