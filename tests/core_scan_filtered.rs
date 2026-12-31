//! Goal tests for #159 in `core`: a new file that the scan filters keep from being registered
//! still keeps a Missing Resource with its content from being pruned (spec §7, §9.1 **Scan:**).

#[cfg(feature = "goal")]
mod goal {
    use hali::core::resource::{self, FileFacts, parse_media_pattern};
    use hali::core::scan::{self, Prune, RootScan, ScanOptions, Scanned, Skipped, Unhashable};
    use hali::core::{Context, FixedClock, Mutation, SeededIdGen};
    use hali::storage::walk::Walked;
    use hali::storage::{File, Store};
    use std::cell::RefCell;
    use std::path::Path;
    use std::time::SystemTime;

    const NOW: &str = "2026-10-24T09:30:00Z";
    const SETUP_NOW: &str = "2026-10-21T08:00:00Z";
    const OLD: &str = "2026-10-20T14:02:11Z";
    const NEW: &str = "2026-10-22T10:00:00Z";
    const BIG: u64 = 1 << 30;
    const TEXT: &[&str] = &["text/*"];

    fn ctx(now: &str, seed: u32) -> Context {
        Context::new(
            "en",
            Box::new(FixedClock::new(now)),
            Box::new(SeededIdGen::new(seed.into())),
        )
    }

    /// A new file on disk: its content is the number `content`, its size `size`.
    #[derive(Clone, Copy)]
    struct New {
        path: &'static str,
        size: u64,
        content: u64,
        media_type: &'static str,
        readable: bool,
    }

    fn file(path: &'static str, size: u64) -> New {
        New {
            path,
            size,
            content: size,
            media_type: "text/plain",
            readable: true,
        }
    }

    fn facts(path: &str, size: u64, content: u64, media_type: &str, modified: &str) -> FileFacts {
        FileFacts {
            path: path.to_string(),
            byte_size: size,
            modified: modified.to_string(),
            sha256: format!("{content:064x}"),
            media_type: media_type.to_string(),
        }
    }

    /// A store cataloging `(path, size)` files whose content number is their size. Returns the
    /// ids in the order given.
    fn catalog(items: &[(&str, u64)]) -> (Store, Vec<String>) {
        let mut store =
            hali::storage::load(Path::new("/nonexistent/hali-core-scan-filtered")).unwrap();
        let files: Vec<FileFacts> = items
            .iter()
            .map(|(p, c)| facts(p, *c, *c, "text/plain", OLD))
            .collect();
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

    /// One Scan root: its path, `max_size`, `--media-type` patterns and the new files its walk
    /// finds.
    type Root<'a> = (&'a str, u64, &'a [&'a str], &'a [New]);

    /// Scans the roots; no cataloged path has a file. The name alone gives `image/png` for
    /// `*.png` and nothing otherwise. Returns the outcome and the paths opened, in call order.
    fn run(
        store: &mut Store,
        roots: &[Root],
        unavailable: &[&str],
        prune: Prune,
    ) -> (Mutation<Scanned>, Vec<String>) {
        let scans: Vec<RootScan> = roots
            .iter()
            .map(|(root, max_size, patterns, new)| RootScan {
                options: ScanOptions {
                    root: root.to_string(),
                    max_size: *max_size,
                    media_types: patterns
                        .iter()
                        .map(|p| parse_media_pattern(p).unwrap())
                        .collect(),
                },
                entries: new
                    .iter()
                    .map(|n| Walked::File {
                        path: n.path.to_string(),
                        byte_size: n.size,
                        mtime: SystemTime::UNIX_EPOCH,
                    })
                    .collect(),
            })
            .collect();
        let unavailable: Vec<String> = unavailable.iter().map(|s| s.to_string()).collect();
        let opened = RefCell::new(Vec::new());
        let m = scan::scan_roots(
            &ctx(NOW, 1),
            store,
            scans,
            &unavailable,
            prune,
            |_: &str| None,
            |p: &str| {
                opened.borrow_mut().push(p.to_string());
                let n = roots
                    .iter()
                    .flat_map(|r| r.3.iter())
                    .find(|n| n.path == p)
                    .ok_or(Unhashable::Missing)?;
                if !n.readable {
                    return Err(Unhashable::Unreadable);
                }
                Ok(facts(n.path, n.size, n.content, n.media_type, NEW))
            },
            |name: &str| name.ends_with(".png").then(|| "image/png".to_string()),
            |_: usize, _: usize| {},
            "tester",
        )
        .unwrap();
        (m, opened.into_inner())
    }

    /// `(resource id, candidates)` of each ambiguous Resource, sorted.
    fn ambiguous(v: &Scanned) -> Vec<(String, Vec<String>)> {
        let mut list: Vec<(String, Vec<String>)> = v
            .ambiguous
            .iter()
            .map(|a| (a.resource.id.clone(), a.candidates.clone()))
            .collect();
        list.sort();
        list
    }

    fn want(items: &[(&str, &[&str])]) -> Vec<(String, Vec<String>)> {
        let mut list: Vec<(String, Vec<String>)> = items
            .iter()
            .map(|(id, c)| (id.to_string(), c.iter().map(|s| s.to_string()).collect()))
            .collect();
        list.sort();
        list
    }

    fn ids_of(records: &[resource::Record]) -> Vec<String> {
        let mut ids: Vec<String> = records.iter().map(|r| r.id.clone()).collect();
        ids.sort();
        ids
    }

    fn too_large(path: &str) -> Skipped {
        Skipped {
            path: path.to_string(),
            reason: "too_large",
        }
    }

    fn turtle(store: &Store) -> String {
        hali::storage::to_turtle(store, File::Resources)
    }

    /// Nothing about the store changed: nothing added, relinked or pruned, byte for byte.
    fn untouched(m: &Mutation<Scanned>, store: &Store, before: &str) {
        let v = &m.value;
        assert!(v.added.is_empty(), "registered: {v:?}");
        assert!(v.relinked.is_empty(), "relinked: {v:?}");
        assert!(v.pruned.is_empty(), "pruned: {v:?}");
        assert_eq!(
            (v.counts.added, v.counts.relinked, v.counts.pruned),
            (0, 0, 0)
        );
        assert!(m.changes.is_empty());
        assert_eq!(turtle(store), before);
    }

    /// Row 1, ruled out by name: the Resource is `ambiguous` with the file, which is not
    /// reported as skipped, and `--prune --force` keeps it.
    #[test]
    fn name_ruled_out_file_protects() {
        let (mut store, ids) = catalog(&[("/r/a.txt", 5)]);
        let before = turtle(&store);
        let new = [file("/r/a.png", 5)];
        let (m, _) = run(&mut store, &[("/r", BIG, TEXT, &new)], &[], Prune::Forced);
        let v = &m.value;
        assert_eq!(ambiguous(v), want(&[(&ids[0], &["/r/a.png"])]), "{v:?}");
        assert_eq!(v.counts.ambiguous, 1);
        assert_eq!(ids_of(&v.missing), ids, "{v:?}");
        assert!(v.skipped.is_empty(), "{v:?}");
        untouched(&m, &store, &before);
    }

    /// Row 1, ruled out by content.
    #[test]
    fn content_ruled_out_file_protects() {
        let (mut store, ids) = catalog(&[("/r/a.txt", 5)]);
        let before = turtle(&store);
        let new = [New {
            media_type: "image/png",
            ..file("/r/a.dat", 5)
        }];
        let (m, opened) = run(&mut store, &[("/r", BIG, TEXT, &new)], &[], Prune::Forced);
        let v = &m.value;
        assert_eq!(ambiguous(v), want(&[(&ids[0], &["/r/a.dat"])]), "{v:?}");
        assert_eq!(ids_of(&v.missing), ids, "{v:?}");
        assert!(v.skipped.is_empty(), "{v:?}");
        assert_eq!(opened, ["/r/a.dat"], "hashed once, not again for the match");
        untouched(&m, &store, &before);
    }

    /// Row 2: the same over `max_size`; the file stays in `skipped`.
    #[test]
    fn too_large_file_protects() {
        for prune in [Prune::On, Prune::Forced] {
            let (mut store, ids) = catalog(&[("/r/a.txt", 5)]);
            let before = turtle(&store);
            let new = [file("/r/b.txt", 5)];
            let (m, _) = run(&mut store, &[("/r", 4, &[], &new)], &[], prune);
            let v = &m.value;
            assert_eq!(
                ambiguous(v),
                want(&[(&ids[0], &["/r/b.txt"])]),
                "{prune:?}: {v:?}"
            );
            assert_eq!(ids_of(&v.missing), ids, "{v:?}");
            assert_eq!(v.skipped, [too_large("/r/b.txt")]);
            assert_eq!(v.counts.skipped, 1);
            untouched(&m, &store, &before);
        }
    }

    /// Row 3 (guard): a filtered file of the same size with other content protects nothing.
    #[test]
    fn same_size_other_content_is_pruned() {
        let other = |path| New {
            content: 99,
            ..file(path, 5)
        };
        let cases: [(u64, &[&str], New); 3] = [
            (4, &[], other("/r/b.txt")),
            (BIG, TEXT, other("/r/b.png")),
            (
                BIG,
                TEXT,
                New {
                    media_type: "image/png",
                    ..other("/r/b.dat")
                },
            ),
        ];
        for (max_size, patterns, new) in cases {
            let (mut store, ids) = catalog(&[("/r/a.txt", 5)]);
            let new = [new];
            let (m, _) = run(
                &mut store,
                &[("/r", max_size, patterns, &new)],
                &[],
                Prune::On,
            );
            let v = &m.value;
            assert_eq!(ids_of(&v.pruned), ids, "{}: {v:?}", new[0].path);
            assert!(v.ambiguous.is_empty() && v.added.is_empty(), "{v:?}");
        }
    }

    /// Row 4: filtered files with a Missing Resource's content are never registered, and never
    /// relinked, not even a single one; the candidates are in byte order and at most 10.
    #[test]
    fn filtered_match_is_never_registered() {
        const PATHS: [&str; 12] = [
            "/r/l.txt", "/r/k.txt", "/r/j.txt", "/r/i.txt", "/r/h.txt", "/r/g.txt", "/r/f.txt",
            "/r/e.txt", "/r/d.txt", "/r/c.txt", "/r/b.txt", "/r/a.txt",
        ];
        for count in [1, 12] {
            let (mut store, ids) = catalog(&[("/r/old.txt", 5)]);
            let before = turtle(&store);
            let new: Vec<New> = PATHS[12 - count..].iter().map(|p| file(p, 5)).collect();
            let (m, _) = run(&mut store, &[("/r", 4, &[], &new)], &[], Prune::Forced);
            let v = &m.value;
            let mut listed: Vec<&str> = new.iter().map(|n| n.path).collect();
            listed.sort();
            listed.truncate(10);
            assert_eq!(ambiguous(v), want(&[(&ids[0], &listed)]), "{v:?}");
            assert_eq!(v.missing[0].path, "/r/old.txt");
            assert_eq!(v.counts.skipped, count);
            untouched(&m, &store, &before);
        }
    }

    /// Row 5: a filtered file is opened only when a Missing Resource has its byte size, at most
    /// once, however many roots walk it and Resources have that size; one that cannot be read is
    /// no match and is not reported.
    #[test]
    fn filtered_opened_only_on_size_match() {
        // Two Missing Resources of 5 bytes, one of 9 and an empty one. With `max_size` 6 the
        // `*.png` files are ruled out by name and the files of 7 and 9 bytes are `too_large`.
        let (mut store, ids) = catalog(&[
            ("/r/a.txt", 5),
            ("/r/b.txt", 5),
            ("/r/c.txt", 9),
            ("/r/empty.txt", 0),
        ]);
        let sub = [
            file("/r/sub/big.txt", 9),
            file("/r/sub/pic.png", 5),
            file("/r/sub/other-size.txt", 7),
            file("/r/sub/other-size.png", 3),
            file("/r/sub/empty.png", 0),
            New {
                readable: false,
                ..file("/r/sub/locked.txt", 9)
            },
            New {
                readable: false,
                ..file("/r/sub/locked.png", 5)
            },
        ];
        let (m, mut opened) = run(
            &mut store,
            &[("/r", 6, TEXT, &sub), ("/r/sub", 6, TEXT, &sub)],
            &[],
            Prune::Forced,
        );
        let v = &m.value;
        opened.sort();
        assert_eq!(
            opened,
            [
                "/r/sub/big.txt",
                "/r/sub/locked.png",
                "/r/sub/locked.txt",
                "/r/sub/pic.png"
            ],
            "{v:?}"
        );
        assert_eq!(
            ambiguous(v),
            want(&[
                (&ids[0], &["/r/sub/pic.png"]),
                (&ids[1], &["/r/sub/pic.png"]),
                (&ids[2], &["/r/sub/big.txt"]),
            ]),
            "{v:?}"
        );
        assert!(
            v.skipped.iter().all(|s| s.reason == "too_large"),
            "{:?}",
            v.skipped
        );
        assert_eq!(ids_of(&v.pruned), [ids[3].clone()], "{v:?}");

        // With nothing Missing of its size, nothing is opened.
        let (mut store, _) = catalog(&[("/r/a.txt", 5)]);
        let new = [file("/r/big.txt", 7), file("/r/pic.png", 1)];
        let (_, opened) = run(&mut store, &[("/r", 2, TEXT, &new)], &[], Prune::Forced);
        assert!(opened.is_empty(), "{opened:?}");
    }

    /// Row 6 (guard): a file that passes the filters still relinks, beside filtered copies.
    #[test]
    fn real_candidate_wins() {
        let (mut store, ids) = catalog(&[("/r/a.txt", 5)]);
        let new = [file("/r/b.txt", 5), file("/r/c.png", 5)];
        let (m, _) = run(&mut store, &[("/r", BIG, TEXT, &new)], &[], Prune::Forced);
        let v = &m.value;
        assert_eq!(v.relinked.len(), 1, "{v:?}");
        assert_eq!(v.relinked[0].resource.id, ids[0]);
        assert_eq!(v.relinked[0].resource.path, "/r/b.txt");
        assert!(
            v.ambiguous.is_empty() && v.pruned.is_empty() && v.added.is_empty(),
            "{v:?}"
        );
    }

    /// Row 8: each root of a bare scan filters with its own settings, a file filtered in one
    /// root protects a Resource of another, and a path that one of its roots would register is
    /// an ordinary candidate.
    #[test]
    fn bare_scan_uses_each_roots_filters() {
        let (mut store, ids) = catalog(&[("/a/x.txt", 5), ("/b/y.txt", 7), ("/a/z.txt", 9)]);
        let before = turtle(&store);
        // Under /a, `max_size` is large and only text is registered; /b takes any type to 6.
        let a = [file("/a/x.png", 5)];
        let b = [file("/b/y.png", 7), file("/b/z.txt", 9)];
        let (m, _) = run(
            &mut store,
            &[("/a", BIG, TEXT, &a), ("/b", 6, &[], &b)],
            &[],
            Prune::Forced,
        );
        let v = &m.value;
        assert_eq!(
            ambiguous(v),
            want(&[
                (&ids[0], &["/a/x.png"]),
                (&ids[1], &["/b/y.png"]),
                (&ids[2], &["/b/z.txt"]),
            ]),
            "{v:?}"
        );
        assert_eq!(v.skipped, [too_large("/b/y.png"), too_large("/b/z.txt")]);
        untouched(&m, &store, &before);

        // Nested roots: /r rules the file out, /r/sub takes it, so it is a move.
        let (mut store, ids) = catalog(&[("/r/old.txt", 5)]);
        let new = [file("/r/sub/new.txt", 5)];
        let (m, _) = run(
            &mut store,
            &[("/r", 4, &[], &new), ("/r/sub", BIG, &[], &new)],
            &[],
            Prune::Forced,
        );
        let v = &m.value;
        assert_eq!(v.relinked.len(), 1, "{v:?}");
        assert_eq!(v.relinked[0].resource.id, ids[0]);
        assert!(v.ambiguous.is_empty() && v.skipped.is_empty(), "{v:?}");
    }

    /// Row 9 (guard): a Resource under an unavailable root, or under no scanned root, is not
    /// matched against filtered files.
    #[test]
    fn outside_roots_untouched() {
        let (mut store, ids) = catalog(&[("/r/sub/a.txt", 5), ("/u/b.txt", 5), ("/z/c.txt", 5)]);
        let before = turtle(&store);
        let new = [file("/r/big.txt", 5)];
        let (m, opened) = run(
            &mut store,
            &[("/r", 4, &[], &new)],
            &["/r/sub", "/u"],
            Prune::Forced,
        );
        let v = &m.value;
        assert!(v.ambiguous.is_empty(), "{v:?}");
        assert!(opened.is_empty(), "{opened:?}");
        assert_eq!(ids_of(&v.missing), [ids[0].clone()], "{v:?}");
        untouched(&m, &store, &before);
    }
}
