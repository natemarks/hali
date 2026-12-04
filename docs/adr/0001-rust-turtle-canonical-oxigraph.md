---
status: accepted
---

# Rust, with Turtle files as the canonical store, loaded into an in-memory Oxigraph store

hali is a user-wide CLI that Neovim and AI agents run as short-lived processes on every query, over fewer than 10k files. The project is explicitly standards-first (RDF, RDFS, OWL 2, SKOS, SPARQL 1.1, SHACL), with learning ontologies valued above performance, and Python was ruled out for packaging reasons. So hali is written in Rust; Turtle files are the canonical store; each invocation loads them into an in-memory Oxigraph store (`default-features = false`, no RocksDB); inference is done with SPARQL property paths rather than a reasoner; and SHACL validation uses rudof's `shacl` crate.

## Considered Options

- **Go + SQLite.** The best fit if standards were optional: one static binary, under 1 ms startup, about 13 ms for 10k rows. Rejected because Go has no maintained embedded RDF store or SPARQL engine, so the ontology would become a bespoke relational schema with Turtle only as an export, which defeats the learning goal.
- **Rust + an on-disk Oxigraph (RocksDB) store as canonical.** Faster opens (about 45 ms). Rejected for v1:
  - it adds a C++ build;
  - only one read-write opener is allowed, and a second fails at once;
  - read-only access during writes is undefined behaviour;
  - the on-disk format needs migrations;
  - it needs a separate export for git.

  It remains the fallback behind the `storage` seam.
- **TBox in files, ABox in RocksDB.** Pays every RocksDB cost for the bulk of the data and adds a second persistence mechanism.
- **Java/Jena.** The best ontology tooling, but JVM startup (0.5 s or more) is too slow for a picker that calls the CLI on every open.
- **Neo4j or other property-graph stores.** Not RDF and not a standard.

## Consequences

- **Load time:** about 150 ms per invocation at 100k triples, a proxy estimate measured with pyoxigraph. `make bench` must measure it natively before `v0.1.0` and the numbers are recorded below. The first native run was far above this estimate (p95 about 700 ms at 10k Resources). v0.1.0 ships with **no latency target** (maintainer decision, 2026-12-03): the in-memory store stays, and a faster design (an on-disk store, or an index or cache beside the Turtle files) is deferred behind the `storage` seam until real use shows it hurts.
- **Canonical data:** human-readable, diffable Turtle that opens in Protégé and other RDF tools. The stored files are the git export, so there is no separate export path.
- **Dependencies:** they are 0.x crates with a fast release cadence (oxigraph, rudof), so every dependency is pinned exactly and upgraded deliberately.
- **SHACL dependency:** rudof's `shacl` needs its `sparql` feature for `sh:sparql` constraints, and its `rudof_rdf` turns on oxigraph's `http-client` and `rdf-12` features, pulling an HTTP stack (tokio, reqwest, rustls) into the build: about 340 crates instead of 132. Accepted in #7; `hali query` must disable SPARQL `SERVICE` calls itself. rudof's SPARQL evaluator can reach the network if a query uses `SERVICE`, so hali lets no user text reach it: only the embedded shapes' query runs, and `extensions.ttl` may not hold SHACL-SPARQL, modify the core shapes, name a core shape as an object, or hold an RDF 1.2 triple term as an object (spec §16). quick-xml (SPARQL XML) is reachable through `rudof_rdf` and through `sparql_service` (pulled in by shacl's `sparql` feature); both depend on oxrdfio and sparesults. A panic in rudof is caught as `SHAPES_INVALID`, but a stack overflow (very deep or cyclic shapes) still aborts the process.
- **Queries:** with no inference, queries must spell out transitive paths (`skos:broader*`, `rdfs:subClassOf*`).

## Benchmark results

`make bench` (spec §14.5): `hali find --json`, a release binary, synthetic stores built through the `core` API, 30 fresh processes per size on a warm page cache, nearest-rank percentiles. Recorded for the `v0.1.0` checklist (spec §13.3).

| Resources | p50 | p95 |
|---|---|---|
| 1,000 | 67.3 ms | 68.1 ms |
| 10,000 | 681.5 ms | 697.4 ms |

- **Commit:** `3957585` (`main`, 2026-12-04).
- **Machine:** Intel Core i5-6600K at 3.5 GHz (4 cores), 15 GiB RAM, ext4, Linux 7.0.0, rustc 1.99.1.
- **Earlier runs** on the same machine (2026-11, #207): 1,000 Resources p95 71.4 ms; 10,000 Resources p95 707.5 ms, then 700.0, 696.2 and 695.3 ms in three more runs. The figures are stable to about 2%.
- **Reading:** the time grows about linearly with the store (10x the Resources, about 10x the time), as expected from an in-memory store that loads every file on each invocation. This is far above the 150 ms proxy estimate above, which was measured with pyoxigraph on 100k triples, not on this load path.
- **Decision:** `v0.1.0` has no latency target (spec §3.2, §14.5), so the in-memory store stays and no storage change is made. The `storage` seam is where a faster design (an on-disk Oxigraph store, or an index or cache beside the Turtle files) would go. It starts from a profile of where the time goes, since nothing here says which phase dominates.

Decided in [Choose language and storage stack](https://github.com/natemarks/mcp-local-notes/issues/56).
