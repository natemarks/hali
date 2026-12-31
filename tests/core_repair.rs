//! Goal tests for #98 in `core`: `unrelate` and `forget` proceed when the change adds no SHACL
//! violation that was not there before (spec §2.7, §9.1). Every other mutation still requires the
//! whole store to conform. The store is tests/fixtures/relations (see tests/core_relation.rs).

#[cfg(feature = "goal")]
mod goal {
    use hali::core::scan::{self, Prune, RootScan, ScanOptions, Unhashable};
    use hali::core::{Context, Error, FixedClock, SeededIdGen, relation, resource, validate};
    use hali::storage::Store;
    use hali::storage::walk::Walked;
    use serde_json::json;
    use std::collections::BTreeSet;
    use std::path::{Path, PathBuf};

    const NOW: &str = "2026-10-24T09:30:00Z";
    const R1: &str = "0192f0c4-0000-7000-8000-000000000701";
    const R2: &str = "0192f0c4-0000-7000-8000-000000000702";
    const R3: &str = "0192f0c4-0000-7000-8000-000000000703";
    const R5: &str = "0192f0c4-0000-7000-8000-000000000705";
    const GONE: &str = "0192f0c4-0000-7000-8000-000000000799";
    const GONE2: &str = "0192f0c4-0000-7000-8000-000000000798";
    const PREFIXES: &str = "@prefix skos: <http://www.w3.org/2004/02/skos/core#> .\n\
        @prefix dcterms: <http://purl.org/dc/terms/> .\n\
        @prefix sh: <http://www.w3.org/ns/shacl#> .\n\
        @prefix hali: <https://w3id.org/hali#> .\n\
        @prefix ex: <http://example.org/shapes#> .\n";
    const BROKEN: &str = "hali:nolabel a skos:Concept ; skos:inScheme hali:topics .\n";

    fn ctx() -> Context {
        Context::new(
            "en",
            Box::new(FixedClock::new(NOW)),
            Box::new(SeededIdGen::new(1)),
        )
    }

    fn fixture_dir() -> PathBuf {
        Path::new(env!("CARGO_MANIFEST_DIR")).join("tests/fixtures/relations")
    }

    /// The named fixture files, each with the Turtle text given for it appended.
    fn load(files: &[&str], extra: &[(&str, &str)]) -> (Store, tempfile::TempDir) {
        let dir = tempfile::tempdir().unwrap();
        for name in files {
            let mut text = std::fs::read_to_string(fixture_dir().join(name)).unwrap();
            for (file, more) in extra {
                if file == name {
                    text.push_str(&format!("\n{PREFIXES}{more}\n"));
                }
            }
            std::fs::write(dir.path().join(name), text).unwrap();
        }
        (hali::storage::load(dir.path()).unwrap(), dir)
    }

    fn load_with(extra: &[(&str, &str)]) -> (Store, tempfile::TempDir) {
        load(
            &["vocabulary.ttl", "resources.ttl", "extensions.ttl"],
            extra,
        )
    }

    /// `from predicate <urn of to>` as a line of Turtle.
    fn triple(from: &str, predicate: &str, to: &str) -> String {
        format!("<urn:uuid:{from}> {predicate} <urn:uuid:{to}> .\n")
    }

    fn all_quads(store: &Store) -> BTreeSet<String> {
        store.iter().map(|q| q.unwrap().to_string()).collect()
    }

    /// `(focus node, value)` of every violation in the store.
    fn violations(store: &Store) -> Vec<(String, Option<String>)> {
        validate::validate(store, 0, 50)
            .unwrap()
            .results
            .into_iter()
            .map(|v| (v.focus_node, v.value))
            .collect()
    }

    fn nt(id: &str) -> String {
        format!("<urn:uuid:{id}>")
    }

    /// A refused repair: `SHACL_VIOLATION` listing exactly one new violation.
    fn refused_with_one_new(err: &Error, focus: &str) {
        assert_eq!(err.rule, "SHACL_VIOLATION", "{err:?}");
        assert_eq!(err.exit_code(), 1);
        assert_eq!(
            err.message,
            "the change would add 1 SHACL violation to the store; nothing was written"
        );
        assert_eq!(err.details["total"], json!(1), "{}", err.details);
        assert_eq!(err.details["truncated"], json!(false));
        let listed = err.details["violations"].as_array().unwrap();
        assert_eq!(listed.len(), 1, "{}", err.details);
        assert_eq!(listed[0]["focus_node"], nt(focus), "{}", err.details);
        assert_eq!(err.suggested_command.as_deref(), Some("hali validate"));
        assert_eq!(
            err.suggested_fix.as_deref(),
            Some("Fix the data or the extensions.ttl shapes the violations point at, then retry.")
        );
    }

    /// Row 1: two dangling relations are cleared one at a time, and the store then conforms.
    #[test]
    fn unrelate_clears_two_dangling_in_turn() {
        let dangling =
            triple(R5, "dcterms:references", GONE) + &triple(R5, "dcterms:references", GONE2);
        let (mut store, _dir) = load_with(&[("resources.ttl", &dangling)]);
        assert_eq!(violations(&store).len(), 2);

        relation::unrelate(&ctx(), &mut store, R5, "dcterms:references", GONE).unwrap();
        assert_eq!(violations(&store), [(nt(R5), Some(nt(GONE2)))]);

        relation::unrelate(&ctx(), &mut store, R5, "dcterms:references", GONE2).unwrap();
        assert!(validate::validate(&store, 0, 50).unwrap().conforms);
    }

    /// Row 2: `forget`, with and without `force`, proceeds past a violation that is already
    /// there and leaves it as it was.
    #[test]
    fn forget_proceeds_past_existing_violation() {
        let dangling = triple(R1, "dcterms:relation", GONE);
        for (id, force) in [(R5, false), (R2, true)] {
            let (mut store, _dir) = load_with(&[("resources.ttl", &dangling)]);
            let m = resource::forget(&ctx(), &mut store, id, force)
                .unwrap_or_else(|e| panic!("forget {id} (force {force}): {e:?}"));
            assert_eq!(m.value.id, id);
            assert!(!m.changes.is_empty());
            assert!(resource::forget(&ctx(), &mut store, id, force).is_err());
            assert_eq!(violations(&store), [(nt(R1), Some(nt(GONE)))]);
        }
    }

    /// Row 5: `r5 quotes r3` is in extensions.ttl, so forgetting r3 adds a violation. r5 already
    /// has one of the same shape and constraint with another value: a violation is identified by
    /// its whole result, so the new one is still new, and only it is listed.
    #[test]
    fn forget_adding_violation_refused_lists_only_new() {
        let dangling = triple(R5, "dcterms:relation", GONE);
        let (mut store, _dir) = load_with(&[("resources.ttl", &dangling)]);
        let before = all_quads(&store);
        let err = resource::forget(&ctx(), &mut store, R3, true).unwrap_err();
        refused_with_one_new(&err, R5);
        assert_eq!(err.details["violations"][0]["value"], nt(R3));
        assert_eq!(
            all_quads(&store),
            before,
            "a refused call changed the store"
        );
    }

    /// Row 5: an extension shape needs r3 to annotate something, so `unrelate` of its only such
    /// relation adds a violation, beside the dangling relation that is already there.
    #[test]
    fn unrelate_adding_violation_refused_lists_only_new() {
        let shape = format!(
            "ex:Annotates a sh:NodeShape ; sh:targetNode <urn:uuid:{R3}> ; \
             sh:property ex:AnnotatesProperty .\n\
             ex:AnnotatesProperty a sh:PropertyShape ; sh:path hali:annotates ; sh:minCount 1 .\n"
        );
        let dangling = triple(R1, "dcterms:relation", GONE);
        let (mut store, _dir) =
            load_with(&[("resources.ttl", &dangling), ("extensions.ttl", &shape)]);
        assert_eq!(violations(&store), [(nt(R1), Some(nt(GONE)))]);
        let before = all_quads(&store);
        let err = relation::unrelate(&ctx(), &mut store, R3, "annotates", R1).unwrap_err();
        refused_with_one_new(&err, R3);
        assert_eq!(
            all_quads(&store),
            before,
            "a refused call changed the store"
        );
    }

    /// Row 5: two missing values of one `sh:hasValue` give results that are equal in every
    /// member. One is already there, so removing the second value adds one result, and the
    /// comparison has to count results, not only look for an equal one.
    #[test]
    fn unrelate_adding_a_repeat_of_an_existing_result_is_refused() {
        let shape = format!(
            "ex:Values a sh:NodeShape ; sh:targetNode <urn:uuid:{R3}> ; \
             sh:property ex:ValuesProperty .\n\
             ex:ValuesProperty a sh:PropertyShape ; sh:path hali:annotates ; \
             sh:hasValue <urn:uuid:{R1}> , <urn:uuid:{R2}> .\n"
        );
        let (mut store, _dir) = load_with(&[("extensions.ttl", &shape)]);
        assert_eq!(
            violations(&store),
            [(nt(R3), None)],
            "control: r2 is missing"
        );
        let before = all_quads(&store);
        let err = relation::unrelate(&ctx(), &mut store, R3, "annotates", R1).unwrap_err();
        refused_with_one_new(&err, R3);
        assert_eq!(
            all_quads(&store),
            before,
            "a refused call changed the store"
        );
    }

    /// Row 8: a shape with two `sh:message`s in one language gives the same result every time
    /// the store is validated, so a repair beside it is never taken to add a violation. Each
    /// attempt loads the store again, and many attempts make a message picked at random show.
    #[test]
    fn unrelate_beside_a_shape_with_two_messages_always_succeeds() {
        let shape = format!(
            "ex:Needs a sh:NodeShape ; sh:targetNode <urn:uuid:{R5}> ; \
             sh:property ex:NeedsProperty .\n\
             ex:NeedsProperty a sh:PropertyShape ; sh:path hali:annotates ; sh:minCount 1 ; \
             sh:message \"first\"@en , \"second\"@en .\n"
        );
        let dangling = triple(R1, "dcterms:relation", GONE);
        for attempt in 0..40 {
            let (mut store, _dir) =
                load_with(&[("resources.ttl", &dangling), ("extensions.ttl", &shape)]);
            assert_eq!(violations(&store).len(), 2, "control");
            relation::unrelate(&ctx(), &mut store, R1, "dcterms:relation", GONE)
                .unwrap_or_else(|e| panic!("attempt {attempt}: {e:?}"));
            assert_eq!(violations(&store), [(nt(R5), None)]);
        }
    }

    /// Row 6 (guard): `relate` still requires the whole store to conform.
    #[test]
    fn relate_still_requires_conformance() {
        let dangling = triple(R1, "dcterms:relation", GONE);
        let (mut store, _dir) = load_with(&[("resources.ttl", &dangling)]);
        let before = all_quads(&store);
        let err = relation::relate(&ctx(), &mut store, R2, "annotates", R3).unwrap_err();
        assert_eq!(err.rule, "SHACL_VIOLATION", "{err:?}");
        assert_eq!(
            err.message,
            "the change would leave 1 SHACL violation in the store; nothing was written"
        );
        assert_eq!(all_quads(&store), before);
    }

    /// Scans `/fixtures/relations`, where no file is, with `--prune --force`.
    fn prune_all(store: &mut Store) -> Result<usize, Error> {
        scan::scan_roots(
            &ctx(),
            store,
            vec![RootScan {
                options: ScanOptions {
                    root: "/fixtures/relations".to_string(),
                    max_size: 1 << 30,
                    media_types: Vec::new(),
                },
                entries: Vec::<Walked>::new(),
            }],
            &[],
            Prune::Forced,
            |_: &str| None,
            |_: &str| Err(Unhashable::Missing),
            |_: &str| None,
            |_: usize, _: usize| {},
            "tester",
        )
        .map(|m| m.value.counts.pruned)
    }

    /// Row 6 (guard): `scan --prune` only removes, but still requires the whole store to conform.
    #[test]
    fn scan_prune_still_requires_conformance() {
        let files = ["vocabulary.ttl", "resources.ttl"];
        let (mut store, _dir) = load(&files, &[]);
        assert_eq!(prune_all(&mut store).unwrap(), 5, "control: it can prune");

        let (mut store, _dir) = load(&files, &[("vocabulary.ttl", BROKEN)]);
        let before = all_quads(&store);
        let err = prune_all(&mut store).unwrap_err();
        assert_eq!(err.rule, "SHACL_VIOLATION", "{err:?}");
        assert_eq!(all_quads(&store), before);
    }
}
