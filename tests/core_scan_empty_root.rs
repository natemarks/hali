//! Tests for #163 in `core`: which scanned roots are empty while Resources are cataloged under
//! them (spec §7, §9.1 **Bare scan:**).
//!
//! The API: `hali::core::scan::empty_roots(&Store, &[RootScan])` gives the roots (their
//! `options.root`) whose entries hold no `Walked::File` and that have a cataloged Resource under
//! them. The order is not fixed.

#[cfg(feature = "goal")]
mod goal {
    use hali::core::resource::{self, FileFacts};
    use hali::core::scan::{self, RootScan, ScanOptions};
    use hali::core::{Context, FixedClock, SeededIdGen};
    use hali::storage::Store;
    use hali::storage::walk::{SkipReason, Walked};
    use std::path::Path;
    use std::time::SystemTime;

    /// A store cataloging one text file at each path.
    fn store_with(paths: &[&str]) -> Store {
        let mut store =
            hali::storage::load(Path::new("/nonexistent/hali-core-scan-empty-root")).unwrap();
        let ctx = Context::new(
            "en",
            Box::new(FixedClock::new("2026-10-21T08:00:00Z")),
            Box::new(SeededIdGen::new(100)),
        );
        let files: Vec<FileFacts> = paths
            .iter()
            .enumerate()
            .map(|(i, path)| FileFacts {
                path: path.to_string(),
                byte_size: 5,
                modified: "2026-10-20T14:02:11Z".to_string(),
                sha256: format!("{i:064x}"),
                media_type: "text/plain".to_string(),
            })
            .collect();
        resource::add_all(&ctx, &mut store, &files, None, &[], &[], "tester").unwrap();
        store
    }

    fn root(root: &str, entries: Vec<Walked>) -> RootScan {
        RootScan {
            options: ScanOptions {
                root: root.to_string(),
                max_size: 1 << 30,
                media_types: Vec::new(),
            },
            entries,
        }
    }

    fn file(path: &str) -> Walked {
        Walked::File {
            path: path.to_string(),
            byte_size: 5,
            mtime: SystemTime::UNIX_EPOCH,
        }
    }

    fn skipped(path: &str, reason: SkipReason) -> Walked {
        Walked::Skipped {
            path: path.to_string(),
            reason,
        }
    }

    fn empty(store: &Store, roots: &[RootScan]) -> Vec<String> {
        let mut found: Vec<String> = scan::empty_roots(store, roots)
            .into_iter()
            .map(|r| r.to_string())
            .collect();
        found.sort();
        found
    }

    /// Row 1: Of an emptied root and one that still holds a file, only the first is empty.
    #[test]
    fn empty_root_with_resources_is_unavailable() {
        let store = store_with(&["/a/sub/one.txt", "/b/two.txt"]);
        let roots = [root("/a", vec![]), root("/b", vec![file("/b/new.txt")])];
        assert_eq!(empty(&store, &roots), ["/a"]);
    }

    /// Row 2: Skipped entries are not files, whatever the reason. (Hidden, ignored and excluded
    /// files and subdirectories are never walked entries.)
    #[test]
    fn only_skipped_or_unwalked_entries_is_empty() {
        let store = store_with(&["/a/one.txt"]);
        let roots = [root(
            "/a",
            vec![
                skipped("/a/pipe", SkipReason::NotRegular),
                skipped("/a/locked", SkipReason::Unreadable),
                skipped("/a/link", SkipReason::OutsideRoot),
                skipped("/a/.haliignore", SkipReason::BadIgnoreFile),
                skipped("/a/odd", SkipReason::NonUtf8),
            ],
        )];
        assert_eq!(empty(&store, &roots), ["/a"]);
    }

    /// Row 3: An empty root with no cataloged Resource under it is not listed; Resources of a
    /// sibling whose name starts the same are not under it.
    #[test]
    fn empty_root_without_resources_is_scanned() {
        let store = store_with(&["/ab/one.txt", "/b/two.txt"]);
        assert_eq!(empty(&store, &[root("/a", vec![])]), Vec::<String>::new());
    }
}
