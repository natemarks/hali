//! Goal tests for #164 in `core`: a bare scan never relinks a Resource of an unavailable root
//! (spec §7, §9.1 **Bare scan:**).

#[cfg(feature = "goal")]
mod goal {
    use hali::core::resource::{self, FileFacts};
    use hali::core::scan::{self, Prune, RootScan, ScanOptions, Scanned, Unhashable};
    use hali::core::{Context, FixedClock, Mutation, SeededIdGen};
    use hali::storage::walk::Walked;
    use hali::storage::{File, Store};
    use std::path::Path;
    use std::time::SystemTime;

    const NOW: &str = "2026-10-24T09:30:00Z";
    const SETUP_NOW: &str = "2026-10-21T08:00:00Z";
    const OLD: &str = "2026-10-20T14:02:11Z";
    const NEW: &str = "2026-10-22T10:00:00Z";

    fn ctx(now: &str, seed: u32) -> Context {
        Context::new(
            "en",
            Box::new(FixedClock::new(now)),
            Box::new(SeededIdGen::new(seed.into())),
        )
    }

    fn facts(path: &str, content: u64, modified: &str) -> FileFacts {
        FileFacts {
            path: path.to_string(),
            byte_size: content,
            modified: modified.to_string(),
            sha256: format!("{content:064x}"),
            media_type: "text/plain".to_string(),
        }
    }

    /// A store cataloging `(path, content)` files; the content number is also the byte size.
    /// Returns the ids in the order given.
    fn catalog(items: &[(&str, u64)]) -> (Store, Vec<String>) {
        let mut store =
            hali::storage::load(Path::new("/nonexistent/hali-core-scan-unavailable")).unwrap();
        let files: Vec<FileFacts> = items.iter().map(|(p, c)| facts(p, *c, OLD)).collect();
        let ids = resource::add_all(
            &ctx(SETUP_NOW, 100),
            &mut store,
            &files,
            None,
            &[],
            &[],
            "tester",
        )
        .unwrap()
        .value
        .added
        .into_iter()
        .map(|r| r.id)
        .collect();
        (store, ids)
    }

    /// Scans `root`, which holds only the new files `(path, content)`, while `unavailable`
    /// roots are not walked. No cataloged path has a file. `--prune --force`, the most
    /// destructive setting.
    fn run(
        store: &mut Store,
        root: &str,
        new: &[(&str, u64)],
        unavailable: &[&str],
    ) -> Mutation<Scanned> {
        let entries: Vec<Walked> = new
            .iter()
            .map(|(path, size)| Walked::File {
                path: path.to_string(),
                byte_size: *size,
                mtime: SystemTime::UNIX_EPOCH,
            })
            .collect();
        let unavailable: Vec<String> = unavailable.iter().map(|s| s.to_string()).collect();
        scan::scan_roots(
            &ctx(NOW, 1),
            store,
            vec![RootScan {
                options: ScanOptions {
                    root: root.to_string(),
                    max_size: 1 << 30,
                    media_types: Vec::new(),
                },
                entries,
            }],
            &unavailable,
            Prune::Forced,
            |_: &str| None,
            |p: &str| {
                new.iter()
                    .find(|(q, _)| *q == p)
                    .map(|(q, c)| facts(q, *c, NEW))
                    .ok_or(Unhashable::Missing)
            },
            |_: &str| None,
            |_: usize, _: usize| {},
            "tester",
        )
        .unwrap()
    }

    /// `(resource id, candidates)` of each ambiguous Resource, sorted.
    fn ambiguous(v: &Scanned) -> Vec<(&str, Vec<&str>)> {
        let mut list: Vec<(&str, Vec<&str>)> = v
            .ambiguous
            .iter()
            .map(|a| {
                (
                    a.resource.id.as_str(),
                    a.candidates.iter().map(String::as_str).collect(),
                )
            })
            .collect();
        list.sort();
        list
    }

    fn turtle(store: &Store) -> String {
        hali::storage::to_turtle(store, File::Resources)
    }

    /// Rows 1 and 2: the Resource keeps its path and is `ambiguous` with the copy, which is not
    /// registered. It is under no scanned root, so it is not listed as missing.
    #[test]
    fn unavailable_resource_is_ambiguous_not_relinked() {
        let (mut store, ids) = catalog(&[("/u/a.txt", 5)]);
        let before = turtle(&store);
        let m = run(&mut store, "/r", &[("/r/copy.txt", 5)], &["/u"]);
        let v = &m.value;
        assert!(v.relinked.is_empty(), "{:?}", v.relinked);
        assert_eq!(
            ambiguous(v),
            [(ids[0].as_str(), vec!["/r/copy.txt"])],
            "{v:?}"
        );
        assert!(v.added.is_empty(), "the copy is not registered: {v:?}");
        assert!(v.missing.is_empty() && v.pruned.is_empty(), "{v:?}");
        assert_eq!((v.counts.ambiguous, v.counts.relinked), (1, 0));
        assert!(m.changes.is_empty());
        assert_eq!(turtle(&store), before);
    }

    /// Row 3 (guard): a move between available roots still relinks, with an unrelated
    /// unavailable root in the run.
    #[test]
    fn cross_root_move_relinks_beside_an_unavailable_root() {
        let (mut store, ids) = catalog(&[("/a/x.txt", 5), ("/u/keep.txt", 7)]);
        let m = run(&mut store, "/b", &[("/b/x.txt", 5)], &["/u"]);
        let v = &m.value;
        assert_eq!(v.relinked.len(), 1, "{v:?}");
        assert_eq!(v.relinked[0].from, "/a/x.txt");
        assert_eq!(v.relinked[0].resource.path, "/b/x.txt");
        assert_eq!(v.relinked[0].resource.id, ids[0]);
        assert!(v.ambiguous.is_empty() && v.added.is_empty(), "{v:?}");
    }

    /// Row 5: the same holds for an unavailable root inside a scanned root; the Resource is then
    /// also listed as missing, and is not pruned.
    #[test]
    fn nested_unavailable_resource_is_ambiguous() {
        let (mut store, ids) = catalog(&[("/r/sub/c.txt", 5)]);
        let before = turtle(&store);
        let m = run(&mut store, "/r", &[("/r/copy.txt", 5)], &["/r/sub"]);
        let v = &m.value;
        assert!(v.relinked.is_empty(), "{:?}", v.relinked);
        assert_eq!(
            ambiguous(v),
            [(ids[0].as_str(), vec!["/r/copy.txt"])],
            "{v:?}"
        );
        assert!(v.added.is_empty() && v.pruned.is_empty(), "{v:?}");
        let missing: Vec<&str> = v.missing.iter().map(|r| r.id.as_str()).collect();
        assert_eq!(missing, [ids[0].as_str()]);
        assert!(m.changes.is_empty());
        assert_eq!(turtle(&store), before);
    }

    /// Row 6 (guard): the unavailable root's Resource still counts in one-to-one matching, so a
    /// Missing Resource on a scanned root with the same content does not take the one copy.
    #[test]
    fn unavailable_resource_still_claims_its_content() {
        let (mut store, ids) = catalog(&[("/u/a.txt", 5), ("/r/b.txt", 5)]);
        let m = run(&mut store, "/r", &[("/r/copy.txt", 5)], &["/u"]);
        let v = &m.value;
        let mut want = vec![
            (ids[0].as_str(), vec!["/r/copy.txt"]),
            (ids[1].as_str(), vec!["/r/copy.txt"]),
        ];
        want.sort();
        assert_eq!(ambiguous(v), want, "{v:?}");
        assert!(v.relinked.is_empty() && v.added.is_empty() && v.pruned.is_empty());
        assert!(m.changes.is_empty());
    }
}
