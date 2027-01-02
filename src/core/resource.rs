//! Resources (spec §2.1), their catalog records and the user Person (§2.5): `add`, `show`,
//! `edit` and `find`, with tags (§2.3). What hali knows of a file comes in as `FileFacts`;
//! `core` never reads it.

use super::{Context, Error, Mutation, apply, concept, relation, rfc3339, types, validate};
use crate::ontology::{
    HALI, HALI_MEDIA_TYPES, IANA_MEDIA_TYPES, RESOURCE, STANDARD_RELATIONS, dcat, dcterms, foaf,
    prov, skos, spdx,
};
use crate::paths::{file_url, path_from_file_url};
use crate::storage::{File, Store};
use oxigraph::model::vocab::{rdf, xsd};
use oxigraph::model::{
    Literal, NamedNode, NamedNodeRef, NamedOrBlankNode, Quad, Term, TermRef, Variable,
};
use oxigraph::sparql::{QueryResults, SparqlEvaluator};
use serde::Serialize;
use std::collections::{BTreeSet, HashSet};
use std::path::Path;

/// What was observed of a file to catalog.
#[derive(Clone, Debug, PartialEq)]
pub struct FileFacts {
    /// The real path, UTF-8, not percent-encoded.
    pub path: String,
    pub byte_size: u64,
    /// The mtime, `YYYY-MM-DDTHH:MM:SSZ`.
    pub modified: String,
    /// Lowercase hex.
    pub sha256: String,
    /// Lowercase `type/subtype`.
    pub media_type: String,
}

/// A Resource record (spec §9.3), as `--json` prints it.
#[derive(Clone, Debug, PartialEq, Serialize)]
pub struct Record {
    /// The bare UUID.
    pub id: String,
    pub path: String,
    pub title: String,
    pub media_type: String,
    pub editable: bool,
    pub missing: bool,
    pub stale: bool,
    pub types: Vec<String>,
    pub tags: Vec<Tag>,
    pub byte_size: u64,
    pub modified: String,
}

impl Record {
    /// Sets `missing` and `stale` from what `stat` sees at the record's path now: the size and
    /// mtime (seconds since the Unix epoch) of the regular file there, or `None`.
    pub fn observe(&mut self, seen: Option<(u64, i64)>) {
        match seen {
            None => {
                self.missing = true;
                self.stale = false;
            }
            Some((size, mtime)) => {
                self.missing = false;
                self.stale = size != self.byte_size || rfc3339(mtime) != self.modified;
            }
        }
    }
}

/// A Concept a Resource is tagged with.
#[derive(Clone, Debug, PartialEq, Serialize)]
pub struct Tag {
    pub id: String,
    pub label: String,
}

/// The result of adding one file: its record, and whether it was cataloged already.
#[derive(Clone, Debug, PartialEq)]
pub struct Added {
    pub record: Record,
    pub existing: bool,
}

/// The result of adding several files, each list in argument order.
#[derive(Clone, Debug, PartialEq, Serialize)]
pub struct AddedAll {
    pub added: Vec<Record>,
    pub existing: Vec<Record>,
}

/// A Resource as `show` prints it: the record, its relations and its catalog record.
#[derive(Clone, Debug, PartialEq, Serialize)]
pub struct Shown {
    #[serde(flatten)]
    pub record: Record,
    pub relations: Vec<Related>,
    pub catalog_record: Option<CatalogRecord>,
}

/// One relation of a shown Resource: `out` when the shown Resource holds it, `in` when the other
/// Resource does; the relation kind's id; the other Resource's record.
#[derive(Clone, Debug, PartialEq, Serialize)]
pub struct Related {
    pub direction: String,
    pub relation: String,
    pub resource: Record,
}

#[derive(Clone, Debug, PartialEq, Serialize)]
pub struct CatalogRecord {
    pub id: String,
    pub issued: Option<String>,
    pub modified: Option<String>,
    pub attributed_to: Option<Agent>,
}

#[derive(Clone, Debug, PartialEq, Serialize)]
pub struct Agent {
    pub id: String,
    pub name: Option<String>,
}

/// Trims a title, which must be non-empty and free of control characters.
pub fn normalise_title(title: &str) -> Result<String, Error> {
    if title.chars().any(char::is_control) {
        return Err(Error::usage("a title must not contain control characters"));
    }
    let title = title.trim();
    if title.is_empty() {
        return Err(Error::usage("a title must not be empty"));
    }
    Ok(title.to_string())
}

/// Catalogs a file. If its real path is cataloged already, returns that Resource with no
/// changes (no title change, no refresh). Otherwise mints the Resource, its catalog record and,
/// the first time, the user Person named `user_name` and, when `ctx` names an acting agent the
/// store does not know yet, its `prov:SoftwareAgent`, in that order. Refused, with the store
/// unchanged, if the store would not conform to the SHACL shapes.
pub fn add(
    ctx: &Context,
    store: &mut Store,
    facts: &FileFacts,
    title: Option<&str>,
    user_name: &str,
) -> Result<Mutation<Added>, Error> {
    let mut all = add_all(
        ctx,
        store,
        std::slice::from_ref(facts),
        title,
        &[],
        &[],
        user_name,
    )?;
    let (record, existing) = match all.value.added.pop() {
        Some(record) => (record, false),
        None => (
            all.value
                .existing
                .pop()
                .expect("one file is either added or existing"),
            true,
        ),
    };
    Ok(Mutation {
        value: Added { record, existing },
        changes: all.changes,
    })
}

/// The triples that say what a file is: its size, mtime and checksum, with the Resource's link to
/// its own checksum node. Shared by `catalog` and `refresh`.
fn file_quads(
    resource: &NamedNode,
    byte_size: u64,
    modified: &str,
    sha256: &str,
) -> Vec<(NamedNode, NamedNodeRef<'static>, Term)> {
    let checksum = checksum_node(resource);
    vec![
        (
            resource.clone(),
            named(dcat::BYTE_SIZE),
            Literal::new_typed_literal(byte_size.to_string(), xsd::INTEGER).into(),
        ),
        (
            resource.clone(),
            named(dcterms::MODIFIED),
            Literal::new_typed_literal(modified, xsd::DATE_TIME).into(),
        ),
        (
            resource.clone(),
            named(spdx::CHECKSUM),
            checksum.clone().into(),
        ),
        (checksum.clone(), named(spdx::ALGORITHM), iri(spdx::SHA256)),
        (
            checksum,
            named(spdx::CHECKSUM_VALUE),
            Literal::new_typed_literal(sha256, xsd::HEX_BINARY).into(),
        ),
    ]
}

/// Who new catalog records are attributed to (spec §2.5, §9.6): the user Person and, when an AI
/// agent acts (`Context::agent`), its `prov:SoftwareAgent`. Each is `None` until found in the
/// store or minted by `catalog_quads`.
pub(crate) struct Attribution {
    person: Option<NamedNode>,
    agent: Option<NamedNode>,
}

impl Attribution {
    /// The user Person and the acting agent's SoftwareAgent, as the store holds them.
    pub(crate) fn of(ctx: &Context, store: &Store) -> Attribution {
        Attribution {
            person: user(store),
            agent: ctx.agent().and_then(|name| software_agent(store, name)),
        }
    }
}

/// The `prov:SoftwareAgent` whose `foaf:name` is the simple literal `name`, exactly: the first
/// by IRI when several are. The name only ever reaches the store as a literal term.
fn software_agent(store: &Store, name: &str) -> Option<NamedNode> {
    let name: Term = Literal::new_simple_literal(name).into();
    subjects(
        store,
        rdf::TYPE.as_str(),
        iri(prov::SOFTWARE_AGENT).as_ref(),
    )
    .into_iter()
    .find(|agent| has(store, agent, foaf::NAME, name.as_ref()))
}

/// The acting agent's SoftwareAgent, minted (and then held in `agent`) when the store has none:
/// `None` when no agent acts. The flag is whether it was minted now.
fn find_or_mint_agent(ctx: &Context, agent: &mut Option<NamedNode>) -> Option<(NamedNode, bool)> {
    ctx.agent()?;
    Some(match agent {
        Some(agent) => (agent.clone(), false),
        None => {
            let minted = urn(&ctx.next_id());
            *agent = Some(minted.clone());
            (minted, true)
        }
    })
}

/// The quads that catalog `facts` as a new Resource typed with `types` and tagged with `tags`:
/// mints the Resource and its catalog record (issued and modified `now`), then, if `attribution`
/// lacks them, the user Person named `user_name` and the acting agent's SoftwareAgent, in that
/// order, which it then holds. The record is attributed to the agent when one acts, else to the
/// Person. `title` is normalised. Reads no store: the caller checks that the path is not
/// cataloged yet.
#[allow(clippy::too_many_arguments)]
pub(crate) fn catalog_quads(
    ctx: &Context,
    facts: &FileFacts,
    title: Option<&str>,
    types: &[NamedNode],
    tags: &[NamedNode],
    attribution: &mut Attribution,
    user_name: &str,
    now: &str,
) -> Result<(NamedNode, Vec<Quad>), Error> {
    let resource = urn(&ctx.next_id());
    let catalog_record = urn(&ctx.next_id());
    let (person, new_person) = match &attribution.person {
        Some(person) => (person.clone(), false),
        None => {
            let minted = urn(&ctx.next_id());
            attribution.person = Some(minted.clone());
            (minted, true)
        }
    };
    let agent = find_or_mint_agent(ctx, &mut attribution.agent);
    let attributed = agent.as_ref().map_or(&person, |(agent, _)| agent).clone();
    let title = title.map_or_else(|| default_title(&facts.path), str::to_string);
    let url = NamedNode::new(file_url(&facts.path))
        .map_err(|_| Error::usage("the path does not make a valid file URL"))?;
    let now = Literal::new_typed_literal(now, xsd::DATE_TIME);

    let mut triples: Vec<(&NamedNode, NamedNodeRef<'_>, Term)> = vec![
        (&resource, named(rdf::TYPE.as_str()), iri(RESOURCE)),
        (
            &resource,
            named(dcterms::TITLE),
            Literal::new_simple_literal(title).into(),
        ),
        (&resource, named(dcat::DOWNLOAD_URL), url.into()),
        (
            &catalog_record,
            named(rdf::TYPE.as_str()),
            iri(dcat::CATALOG_RECORD),
        ),
        (
            &catalog_record,
            named(foaf::PRIMARY_TOPIC),
            resource.clone().into(),
        ),
        (&catalog_record, named(dcterms::ISSUED), now.clone().into()),
        (&catalog_record, named(dcterms::MODIFIED), now.into()),
        (
            &catalog_record,
            named(prov::WAS_ATTRIBUTED_TO),
            attributed.into(),
        ),
    ];
    for class in types {
        triples.push((&resource, named(rdf::TYPE.as_str()), class.clone().into()));
    }
    for tag in tags {
        triples.push((&resource, named(dcterms::SUBJECT), tag.clone().into()));
    }
    if new_person {
        triples.push((&person, named(rdf::TYPE.as_str()), iri(prov::PERSON)));
        triples.push((
            &person,
            named(foaf::NAME),
            Literal::new_simple_literal(user_name).into(),
        ));
    }
    if let (Some((agent, true)), Some(name)) = (&agent, ctx.agent()) {
        triples.push((agent, named(rdf::TYPE.as_str()), iri(prov::SOFTWARE_AGENT)));
        triples.push((
            agent,
            named(foaf::NAME),
            Literal::new_simple_literal(name).into(),
        ));
        triples.push((
            agent,
            named(prov::ACTED_ON_BEHALF_OF),
            person.clone().into(),
        ));
    }
    let format;
    if is_iana(&facts.media_type) {
        let media = media_iri(IANA_MEDIA_TYPES, &facts.media_type)?;
        triples.push((&resource, named(dcat::MEDIA_TYPE), media.into()));
    } else {
        format = media_iri(HALI_MEDIA_TYPES, &facts.media_type)?;
        triples.push((&resource, named(dcterms::FORMAT), format.clone().into()));
        triples.push((&format, named(rdf::TYPE.as_str()), iri(dcterms::MEDIA_TYPE)));
    }

    let graph = File::Resources.graph();
    let mut quads: Vec<Quad> = triples
        .into_iter()
        .map(|(s, p, o)| Quad::new(s.clone(), p, o, graph.clone()))
        .collect();
    quads.extend(
        file_quads(&resource, facts.byte_size, &facts.modified, &facts.sha256)
            .into_iter()
            .map(|(s, p, o)| Quad::new(s, p, o, graph.clone())),
    );
    Ok((resource, quads))
}

/// Checks the references `add_all` takes (Types, then tags), so that a caller can report an
/// unknown one before it reads any file.
pub fn check_add_refs(
    ctx: &Context,
    store: &Store,
    types: &[String],
    tags: &[String],
) -> Result<(), Error> {
    resolve_types(ctx, store, types)?;
    resolve_tags(ctx, store, tags)?;
    Ok(())
}

/// Catalogs several files, typing the newly cataloged ones with the Types `types` references and
/// tagging them with the Concepts `tags` references, in one mutation with one SHACL check: every
/// reference is resolved first (Types, then tags), and on an error the store is untouched. A
/// path given twice counts once; a cataloged one is returned as existing, unchanged. The changes
/// are sorted, without duplicates.
pub fn add_all(
    ctx: &Context,
    store: &mut Store,
    files: &[FileFacts],
    title: Option<&str>,
    types: &[String],
    tags: &[String],
    user_name: &str,
) -> Result<Mutation<AddedAll>, Error> {
    let types = resolve_types(ctx, store, types)?;
    let tags = resolve_tags(ctx, store, tags)?;
    let title = title.map(normalise_title).transpose()?;
    let mut seen = BTreeSet::new();
    let mut attribution = Attribution::of(ctx, store);
    let mut now = None;
    let mut added = Vec::new();
    let mut existing = Vec::new();
    let mut quads = Vec::new();
    for facts in files {
        if !seen.insert(facts.path.as_str()) {
            continue;
        }
        if let Some(found) = by_path(store, &facts.path) {
            existing.push(found);
            continue;
        }
        let now: &String = now.get_or_insert_with(|| ctx.now());
        let (resource, more) = catalog_quads(
            ctx,
            facts,
            title.as_deref(),
            &types,
            &tags,
            &mut attribution,
            user_name,
            now,
        )?;
        quads.extend(more);
        added.push(resource);
    }
    let changes = if quads.is_empty() {
        Vec::new()
    } else {
        validate::guard(store, &quads, &[])?;
        apply(store, &quads, &[])
    };
    Ok(Mutation {
        value: AddedAll {
            added: added.iter().map(|r| record(ctx, store, r)).collect(),
            existing: existing.iter().map(|r| record(ctx, store, r)).collect(),
        },
        changes,
    })
}

/// What `new` is asked to create (spec §9.1 **New:**).
#[derive(Clone, Debug, PartialEq)]
pub struct NewFile {
    /// As given: `new_resource` normalises it.
    pub title: String,
    /// Type references, as `add --type`.
    pub types: Vec<String>,
    /// Concept references, as `add --tag`.
    pub tags: Vec<String>,
    /// The real path of `files.dir`, UTF-8.
    pub dir_real: String,
    /// Names the user Person when it is minted.
    pub user_name: String,
}

/// What `new` cataloged, and the file the caller is to create for it.
#[derive(Clone, Debug, PartialEq)]
pub struct Created {
    pub record: Record,
    /// `<dir_real>/<name>.md`.
    pub path: String,
    /// Exactly `# <title>\n`.
    pub content: String,
    /// `now`, in seconds since the Unix epoch: the mtime the file is to get.
    pub mtime: i64,
}

/// The most bytes of a slug in a new file's name.
const MAX_SLUG: usize = 128;

/// The base name of a new file for `title`: its `slug`, in which anything lowercasing made that
/// is not alphanumeric (the combining dot of `İ`) is a separator too, cut to at most `MAX_SLUG`
/// bytes at a character boundary with no trailing `-`, or `untitled` when nothing is left. Only
/// letters, digits and `-`, so it can never leave the directory.
fn file_slug(title: &str) -> String {
    let mut slug = super::slug(title)
        .split(|c: char| !c.is_alphanumeric())
        .filter(|w| !w.is_empty())
        .collect::<Vec<_>>()
        .join("-");
    if slug.len() > MAX_SLUG {
        let mut cut = MAX_SLUG;
        while !slug.is_char_boundary(cut) {
            cut -= 1;
        }
        slug.truncate(cut);
        slug.truncate(slug.trim_end_matches('-').len());
    }
    if slug.is_empty() {
        "untitled".to_string()
    } else {
        slug
    }
}

/// Catalogs a new markdown file for `hali new` (spec §9.1 **New:**, §9.6), without touching the
/// filesystem: normalises the title, resolves the Types then the tags, and picks the first free
/// name `<slug>.md`, `<slug>-2.md`, `-3`, … in `dir_real` (taken when `taken` says something is
/// at that path, or any Resource records it). Writes what `add` writes for a `text/markdown`
/// file holding `# <title>\n`, plus `dcterms:created` and the Resource's `prov:wasAttributedTo`
/// the same Agent as its catalog record. Refused, with the store unchanged, if the store would
/// not conform to the SHACL shapes.
pub fn new_resource(
    ctx: &Context,
    store: &mut Store,
    new: &NewFile,
    taken: impl Fn(&str) -> bool,
) -> Result<Mutation<Created>, Error> {
    use sha2::{Digest, Sha256};
    let title = normalise_title(&new.title)?;
    let types = resolve_types(ctx, store, &new.types)?;
    let tags = resolve_tags(ctx, store, &new.tags)?;

    let dir = new.dir_real.trim_end_matches('/');
    let slug = file_slug(&title);
    let free = |path: &str| !taken(path) && by_path(store, path).is_none();
    let mut path = format!("{dir}/{slug}.md");
    let mut n = 2u64;
    while !free(&path) {
        path = format!("{dir}/{slug}-{n}.md");
        n += 1;
    }

    let content = format!("# {title}\n");
    let sha256: String = Sha256::digest(content.as_bytes())
        .iter()
        .map(|b| format!("{b:02x}"))
        .collect();
    let now = ctx.now();
    let mtime = super::epoch_secs(&now).expect("the clock gives RFC 3339 UTC");
    let facts = FileFacts {
        path: path.clone(),
        byte_size: content.len() as u64,
        modified: now.clone(),
        sha256,
        media_type: "text/markdown".to_string(),
    };
    let mut attribution = Attribution::of(ctx, store);
    let (resource, mut quads) = catalog_quads(
        ctx,
        &facts,
        Some(&title),
        &types,
        &tags,
        &mut attribution,
        &new.user_name,
        &now,
    )?;
    let who = attribution
        .agent
        .or(attribution.person)
        .expect("catalog_quads holds the Person");
    let graph = File::Resources.graph();
    quads.push(Quad::new(
        resource.clone(),
        named(dcterms::CREATED),
        Literal::new_typed_literal(now.as_str(), xsd::DATE_TIME),
        graph.clone(),
    ));
    quads.push(Quad::new(
        resource.clone(),
        named(prov::WAS_ATTRIBUTED_TO),
        who,
        graph,
    ));
    validate::guard(store, &quads, &[])?;
    let changes = apply(store, &quads, &[]);
    Ok(Mutation {
        value: Created {
            record: record(ctx, store, &resource),
            path,
            content,
            mtime,
        },
        changes,
    })
}

/// Refuses an `add` that looks like a move (spec §6): the first file, in argument order, whose
/// path no Resource records, that is not empty and that has the byte size and SHA-256 of a
/// Missing Resource (`stat` finds no regular file at its recorded path) is `POSSIBLE_MOVE`, naming
/// every such Resource. Only Resources with that content are `stat`ed.
pub fn check_moves(
    store: &Store,
    files: &[FileFacts],
    stat: impl Fn(&str) -> Option<(u64, i64)>,
) -> Result<(), Error> {
    for facts in files {
        if facts.byte_size == 0 || by_path(store, &facts.path).is_some() {
            continue;
        }
        let mut missing: Vec<String> = with_content(store, facts.byte_size, &facts.sha256)
            .iter()
            .filter(|r| stat(&recorded_path(store, r)).is_none())
            .map(id_of)
            .collect();
        if !missing.is_empty() {
            missing.sort();
            return Err(Error::possible_move(&facts.path, &missing));
        }
    }
    Ok(())
}

/// The Resources that record this byte size and SHA-256.
pub(crate) fn with_content(store: &Store, byte_size: u64, sha256: &str) -> Vec<NamedNode> {
    let value = Literal::new_typed_literal(sha256, xsd::HEX_BINARY);
    subjects(store, spdx::CHECKSUM_VALUE, value.as_ref().into())
        .iter()
        .flat_map(|node| subjects(store, spdx::CHECKSUM, node.as_ref().into()))
        .filter(|r| is_resource(store, r) && recorded_size(store, r) == byte_size)
        .collect::<BTreeSet<NamedNode>>()
        .into_iter()
        .collect()
}

/// The byte size a Resource records; 0 when it records none.
pub(crate) fn recorded_size(store: &Store, resource: &NamedNode) -> u64 {
    first_literal(store, resource, dcat::BYTE_SIZE)
        .and_then(|s| s.parse().ok())
        .unwrap_or(0)
}

/// The SHA-256 a Resource records: the value of its first checksum node that has one.
pub(crate) fn recorded_sha256(store: &Store, resource: &NamedNode) -> Option<String> {
    objects(store, resource, spdx::CHECKSUM)
        .into_iter()
        .find_map(|t| match t {
            Term::NamedNode(node) => first_literal(store, &node, spdx::CHECKSUM_VALUE),
            _ => None,
        })
}

/// Every cataloged Resource, by IRI (so in id order).
pub(crate) fn all_resources(store: &Store) -> Vec<NamedNode> {
    subjects(store, rdf::TYPE.as_str(), iri(RESOURCE).as_ref())
}

/// The id of the Resource a reference names (spec §9.2): a full hyphenated UUID, bare or as a
/// `urn:uuid:` and in any case, else a path, which `path_of` turns into the real path (or the
/// absolute path, if nothing exists there). Prefixes are not accepted.
pub fn resolve_ref(
    store: &Store,
    reference: &str,
    path_of: impl FnOnce(&str) -> Option<String>,
) -> Result<String, Error> {
    let unknown = || Error::unknown_resource(reference);
    let found = match parse_uuid(reference) {
        Some(id) => Some(urn(&id)).filter(|r| is_resource(store, r)),
        None => path_of(reference).and_then(|path| by_path(store, &path)),
    };
    found.map(|r| id_of(&r)).ok_or_else(unknown)
}

/// As `resolve_ref`, but a full UUID names a Resource even when it is no longer cataloged (the
/// target of a relation `unrelate` removes).
pub fn resolve_ref_or_uuid(
    store: &Store,
    reference: &str,
    path_of: impl FnOnce(&str) -> Option<String>,
) -> Result<String, Error> {
    resolve_ref(store, reference, path_of).or_else(|err| parse_uuid(reference).ok_or(err))
}

/// One Resource with its catalog record.
pub fn show(ctx: &Context, store: &Store, id: &str) -> Result<Shown, Error> {
    let resource = known(store, id)?;
    let catalog_record = catalog_record_of(store, &resource).map(|c| {
        let attributed_to = first_iri(store, &c, prov::WAS_ATTRIBUTED_TO).map(|p| Agent {
            id: id_of(&p),
            name: first_literal(store, &p, foaf::NAME),
        });
        CatalogRecord {
            id: id_of(&c),
            issued: first_literal(store, &c, dcterms::ISSUED),
            modified: first_literal(store, &c, dcterms::MODIFIED),
            attributed_to,
        }
    });
    Ok(Shown {
        record: record(ctx, store, &resource),
        relations: relations(ctx, store, &resource),
        catalog_record,
    })
}

/// Every distinct relation in any graph between `resource` and a cataloged Resource, by a
/// relation kind: out before in, then by relation id, then by Resource id. A self-relation is
/// listed once, as `out`.
fn relations(ctx: &Context, store: &Store, resource: &NamedNode) -> Vec<Related> {
    let kinds = relation::kinds(store);
    let mut found: BTreeSet<(u8, String, String, NamedNode)> = BTreeSet::new();
    let outbound = store.quads_for_pattern(Some(resource.as_ref().into()), None, None, None);
    for q in outbound {
        let q = q.expect("reading the in-memory store");
        if let Term::NamedNode(other) = q.object
            && kinds.contains(&q.predicate)
            && is_resource(store, &other)
        {
            found.insert((0, relation::id_of(&q.predicate), id_of(&other), other));
        }
    }
    let inbound = store.quads_for_pattern(None, None, Some(resource.as_ref().into()), None);
    for q in inbound {
        let q = q.expect("reading the in-memory store");
        if let NamedOrBlankNode::NamedNode(other) = q.subject
            && other != *resource
            && kinds.contains(&q.predicate)
            && is_resource(store, &other)
        {
            found.insert((1, relation::id_of(&q.predicate), id_of(&other), other));
        }
    }
    found
        .into_iter()
        .map(|(direction, relation, _, other)| Related {
            direction: if direction == 0 { "out" } else { "in" }.to_string(),
            relation,
            resource: record(ctx, store, &other),
        })
        .collect()
}

/// Adds to a mutation of `resource` the replacement of its catalog record's `dcterms:modified`
/// by now, in resources.ttl.
pub(crate) fn touch(
    ctx: &Context,
    store: &Store,
    resource: &NamedNode,
    added: &mut Vec<Quad>,
    removed: &mut Vec<Quad>,
) {
    touch_at(store, resource, &ctx.now(), added, removed);
}

/// As `touch`, at `now`.
pub(crate) fn touch_at(
    store: &Store,
    resource: &NamedNode,
    now: &str,
    added: &mut Vec<Quad>,
    removed: &mut Vec<Quad>,
) {
    let graph = File::Resources.graph();
    if let Some(c) = catalog_record_of(store, resource) {
        removed.extend(
            store
                .quads_for_pattern(
                    Some(c.as_ref().into()),
                    Some(named(dcterms::MODIFIED)),
                    None,
                    Some(graph.as_ref().into()),
                )
                .map(|q| q.expect("reading the in-memory store")),
        );
        added.push(Quad::new(
            c,
            named(dcterms::MODIFIED),
            Literal::new_typed_literal(now, xsd::DATE_TIME),
            graph,
        ));
    }
}

/// What `edit` changes: a new title, Type references to assert or retract, and Concept
/// references to tag with or to untag.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct Edit {
    pub title: Option<String>,
    pub add_types: Vec<String>,
    pub remove_types: Vec<String>,
    pub add_tags: Vec<String>,
    pub remove_tags: Vec<String>,
}

/// Edits a Resource in one mutation: replaces its title, adds and removes Types and tags, and,
/// if that changes anything, sets its catalog record's `dcterms:modified` to now. The same
/// title, a present Type or tag added or an absent one removed changes nothing; `hali:Resource`
/// is never removed. A usage error if nothing is asked for, or one Type or Concept is both added
/// and removed. Refused, with the store unchanged, on an unknown reference or if the store would
/// not conform to the SHACL shapes.
pub fn edit(
    ctx: &Context,
    store: &mut Store,
    id: &str,
    edit: &Edit,
) -> Result<Mutation<Record>, Error> {
    if edit.title.is_none()
        && edit.add_types.is_empty()
        && edit.remove_types.is_empty()
        && edit.add_tags.is_empty()
        && edit.remove_tags.is_empty()
    {
        return Err(Error::usage(
            "edit needs --title, --add-type, --remove-type, --add-tag or --remove-tag",
        ));
    }
    let resource = known(store, id)?;
    let title = edit.title.as_deref().map(normalise_title).transpose()?;
    let add_types = resolve_types(ctx, store, &edit.add_types)?;
    let remove_types = resolve_types(ctx, store, &edit.remove_types)?;
    let add_tags = resolve_tags(ctx, store, &edit.add_tags)?;
    let remove_tags = resolve_tags(ctx, store, &edit.remove_tags)?;
    if add_types.iter().any(|t| remove_types.contains(t)) {
        return Err(Error::usage("a Type cannot be both added and removed"));
    }
    if add_tags.iter().any(|t| remove_tags.contains(t)) {
        return Err(Error::usage("a Concept cannot be both added and removed"));
    }
    let graph = File::Resources.graph();
    let quads_of = |s: &NamedNode, p: &str| -> Vec<Quad> {
        store
            .quads_for_pattern(
                Some(s.as_ref().into()),
                Some(named(p)),
                None,
                Some(graph.as_ref().into()),
            )
            .map(|q| q.expect("reading the in-memory store"))
            .collect()
    };

    let held = |quad: &Quad| store.contains(quad).expect("reading the in-memory store");
    let subject = |tag: &NamedNode| {
        Quad::new(
            resource.clone(),
            named(dcterms::SUBJECT),
            tag.clone(),
            graph.clone(),
        )
    };

    let type_quad =
        |class: &NamedNode| Quad::new(resource.clone(), rdf::TYPE, class.clone(), graph.clone());

    let mut removed: Vec<Quad> = remove_types.iter().map(type_quad).filter(held).collect();
    removed.extend(remove_tags.iter().map(subject).filter(held));
    let mut added: Vec<Quad> = add_types
        .iter()
        .map(type_quad)
        .filter(|q| !held(q))
        .collect();
    added.extend(add_tags.iter().map(subject).filter(|q| !held(q)));
    if let Some(title) = title {
        let titles = quads_of(&resource, dcterms::TITLE);
        let same = matches!(titles.as_slice(),
            [q] if matches!(&q.object, Term::Literal(l) if l.value() == title && l.datatype() == xsd::STRING));
        if !same {
            removed.extend(titles);
            added.push(Quad::new(
                resource.clone(),
                named(dcterms::TITLE),
                Literal::new_simple_literal(title),
                graph.clone(),
            ));
        }
    }
    if added.is_empty() && removed.is_empty() {
        return Ok(Mutation {
            value: record(ctx, store, &resource),
            changes: Vec::new(),
        });
    }

    touch(ctx, store, &resource, &mut added, &mut removed);
    validate::guard(store, &added, &removed)?;
    let changes = apply(store, &added, &removed);
    Ok(Mutation {
        value: record(ctx, store, &resource),
        changes,
    })
}

/// Forgets a Resource in one mutation, in resources.ttl only: removes the Resource, its checksum
/// node (`<id>#sha256`), every catalog record and every triple that points at it, and the `a dcterms:MediaType`
/// triple of its non-IANA format if no other Resource uses that format. The user Person and
/// the Concepts stay. The value is the record as it was. Needs no clock and no id, and never
/// looks at the file. Unless `force`, refused with `FORGET_BLOCKED_BY_RELATIONS` while another
/// Resource relates to it, in any graph. Refused, with the store unchanged, if it would add a
/// SHACL violation; those the store already has do not block it.
pub fn forget(
    ctx: &Context,
    store: &mut Store,
    id: &str,
    force: bool,
) -> Result<Mutation<Record>, Error> {
    let resource = known(store, id)?;
    let was = record(ctx, store, &resource);
    if !force {
        let inbound = inbound(store, &resource);
        if !inbound.is_empty() {
            let from: HashSet<&NamedNode> = inbound.iter().map(|(s, _)| s).collect();
            return Err(Error::forget_blocked_by_relations(
                &was.id,
                inbound.len(),
                from.len(),
            ));
        }
    }
    let removed = forget_quads(store, &resource, &HashSet::from([resource.clone()]));

    validate::guard_repair(store, &[], &removed)?;
    let changes = apply(store, &[], &removed);
    Ok(Mutation {
        value: was,
        changes,
    })
}

/// The relations other Resources hold to `resource`, in any graph: (subject, relation kind).
pub(crate) fn inbound(store: &Store, resource: &NamedNode) -> HashSet<(NamedNode, NamedNode)> {
    let kinds = relation::kinds(store);
    store
        .quads_for_pattern(None, None, Some(resource.as_ref().into()), None)
        .filter_map(|q| {
            let q = q.expect("reading the in-memory store");
            match q.subject {
                NamedOrBlankNode::NamedNode(s)
                    if s != *resource && kinds.contains(&q.predicate) && is_resource(store, &s) =>
                {
                    Some((s, q.predicate))
                }
                _ => None,
            }
        })
        .collect()
}

/// The quads, in resources.ttl only, that forgetting `resource` removes: the Resource, its own
/// checksum node, every catalog record, every triple that points at it, and the `a
/// dcterms:MediaType` triple of its non-IANA format when no Resource outside `leaving` (the
/// Resources forgotten in the same mutation, `resource` among them) uses that format. Sorted,
/// without duplicates.
pub(crate) fn forget_quads(
    store: &Store,
    resource: &NamedNode,
    leaving: &HashSet<NamedNode>,
) -> Vec<Quad> {
    let graph = File::Resources.graph();
    let quads_of = |s: Option<&NamedNode>, o: Option<TermRef<'_>>| -> Vec<Quad> {
        store
            .quads_for_pattern(
                s.map(|s| s.as_ref().into()),
                None,
                o,
                Some(graph.as_ref().into()),
            )
            .map(|q| q.expect("reading the in-memory store"))
            .collect()
    };

    let mut removed = quads_of(Some(resource), None);
    // Only the Resource's own checksum node goes; a link to any other node is just a triple of
    // the Resource.
    let own_node = checksum_node(resource);
    if has(store, resource, spdx::CHECKSUM, own_node.as_ref().into()) {
        removed.extend(quads_of(Some(&own_node), None));
    }
    for c in catalog_records_of(store, resource) {
        removed.extend(quads_of(Some(&c), None));
    }
    removed.extend(quads_of(None, Some(resource.as_ref().into())));
    let format = first_iri(store, resource, dcterms::FORMAT)
        .filter(|f| f.as_str().starts_with(HALI_MEDIA_TYPES));
    if let Some(format) = format {
        let shared = subjects(store, dcterms::FORMAT, format.as_ref().into())
            .into_iter()
            .any(|r| !leaving.contains(&r) && is_resource(store, &r));
        if !shared {
            removed.extend(
                store
                    .quads_for_pattern(
                        Some(format.as_ref().into()),
                        Some(rdf::TYPE),
                        Some(iri(dcterms::MEDIA_TYPE).as_ref()),
                        Some(graph.as_ref().into()),
                    )
                    .map(|q| q.expect("reading the in-memory store")),
            );
        }
    }
    removed.sort_by_cached_key(ToString::to_string);
    removed.dedup();
    removed
}

/// Which Resources `refresh` considers.
#[derive(Clone, Debug, PartialEq)]
pub enum Target {
    /// Every cataloged Resource, in id order.
    All,
    /// These bare ids, in argument order.
    Ids(Vec<String>),
}

/// What was read of a file by hashing it.
#[derive(Clone, Debug, PartialEq)]
pub struct Hashed {
    pub byte_size: u64,
    /// The mtime, `YYYY-MM-DDTHH:MM:SSZ`.
    pub modified: String,
    /// Lowercase hex.
    pub sha256: String,
}

/// What hashing found at a Resource's path.
#[derive(Clone, Debug, PartialEq)]
pub enum Seen {
    /// No regular file there any more.
    Missing,
    Hashed(Hashed),
}

/// The outcome of `refresh`; `missing` and `stale` of the records are left for the caller.
#[derive(Clone, Debug, PartialEq, Serialize)]
pub struct Refreshed {
    pub refreshed: Vec<Record>,
    pub missing: Vec<Record>,
    pub unchanged: usize,
}

/// The quads to add and to remove so that `resource` records `hashed`: its size, mtime and
/// checksum value, and a single checksum link to its own node. The algorithm triple is kept.
/// Both are empty when the store already says so.
pub(crate) fn refresh_one(
    store: &Store,
    resource: &NamedNode,
    hashed: &Hashed,
) -> (Vec<Quad>, Vec<Quad>) {
    let graph = File::Resources.graph();
    let mut added = Vec::new();
    let mut removed = Vec::new();
    for (s, p, o) in file_quads(resource, hashed.byte_size, &hashed.modified, &hashed.sha256) {
        if p.as_str() == spdx::ALGORITHM {
            continue;
        }
        let want = Quad::new(s.clone(), p, o, graph.clone());
        let held: Vec<Quad> = store
            .quads_for_pattern(
                Some(s.as_ref().into()),
                Some(p),
                None,
                Some(graph.as_ref().into()),
            )
            .map(|q| q.expect("reading the in-memory store"))
            .collect();
        if held.len() == 1 && held[0] == want {
            continue;
        }
        removed.extend(held);
        added.push(want);
    }
    (added, removed)
}

/// Re-records what the files of Resources are now (spec §9.1 **Refresh**). `stat` gives the size
/// and mtime (seconds) of the regular file at a recorded path; `hash` reads it. Every Resource is
/// resolved before any file is read. Named Resources are always hashed; `All` hashes only the
/// Stale ones. A Resource with no regular file is listed as missing and left alone. The changes
/// of all Resources are one mutation with one SHACL check; on an error the store is untouched.
pub fn refresh(
    ctx: &Context,
    store: &mut Store,
    target: &Target,
    stat: impl Fn(&str) -> Option<(u64, i64)>,
    mut hash: impl FnMut(&str) -> Result<Seen, Error>,
) -> Result<Mutation<Refreshed>, Error> {
    let mut ids: Vec<String> = Vec::new();
    let named_only = match target {
        Target::All => {
            ids = subjects(store, rdf::TYPE.as_str(), iri(RESOURCE).as_ref())
                .iter()
                .map(id_of)
                .collect();
            ids.sort();
            false
        }
        Target::Ids(given) => {
            let mut seen = HashSet::new();
            for id in given {
                known(store, id)?;
                if seen.insert(id.clone()) {
                    ids.push(id.clone());
                }
            }
            true
        }
    };

    let mut added = Vec::new();
    let mut removed = Vec::new();
    let mut refreshed = Vec::new();
    let mut missing = Vec::new();
    let mut unchanged = 0;
    for id in &ids {
        let resource = urn(id);
        let before = record(ctx, store, &resource);
        let seen = stat(&before.path);
        let Some(stats) = seen else {
            missing.push(resource);
            continue;
        };
        let mut observed = before.clone();
        observed.observe(Some(stats));
        if !named_only && !observed.stale {
            unchanged += 1;
            continue;
        }
        match hash(&before.path)? {
            Seen::Missing => missing.push(resource),
            Seen::Hashed(hashed) => {
                let (mut add, mut remove) = refresh_one(store, &resource, &hashed);
                if add.is_empty() && remove.is_empty() {
                    unchanged += 1;
                } else {
                    touch(ctx, store, &resource, &mut add, &mut remove);
                    added.extend(add);
                    removed.extend(remove);
                    refreshed.push(resource);
                }
            }
        }
    }

    let changes = if added.is_empty() && removed.is_empty() {
        Vec::new()
    } else {
        validate::guard(store, &added, &removed)?;
        apply(store, &added, &removed)
    };
    Ok(Mutation {
        value: Refreshed {
            refreshed: refreshed.iter().map(|r| record(ctx, store, r)).collect(),
            missing: missing.iter().map(|r| record(ctx, store, r)).collect(),
            unchanged,
        },
        changes,
    })
}

/// The order `find` lists Resources in; ties always break on ascending id.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Sort {
    /// The file's recorded mtime, newest first.
    Modified,
    /// The catalog record's `issued`, newest first; a Resource without one goes last.
    Added,
    /// The title, case-insensitive, ascending.
    Title,
}

/// A media type to match: `type/subtype` or `type/*`, lowercase.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct MediaPattern {
    type_: String,
    /// `None` matches any subtype.
    subtype: Option<String>,
}

/// Parses `type/subtype` or `type/*`, case-insensitively.
pub fn parse_media_pattern(pattern: &str) -> Result<MediaPattern, Error> {
    let bad = || {
        Error::usage(&format!(
            "invalid media type pattern {pattern:?}: use type/subtype or type/*"
        ))
    };
    let token = |s: &str| {
        !s.is_empty()
            && s.chars()
                .all(|c| c.is_ascii_alphanumeric() || "!#$&^_.+-".contains(c))
    };
    let (type_, subtype) = pattern.split_once('/').ok_or_else(bad)?;
    if !token(type_) {
        return Err(bad());
    }
    let subtype = if subtype == "*" {
        None
    } else if token(subtype) {
        Some(subtype.to_ascii_lowercase())
    } else {
        return Err(bad());
    };
    Ok(MediaPattern {
        type_: type_.to_ascii_lowercase(),
        subtype,
    })
}

impl std::fmt::Display for MediaPattern {
    /// `type/subtype` or `type/*`, lowercase.
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        write!(
            f,
            "{}/{}",
            self.type_,
            self.subtype.as_deref().unwrap_or("*")
        )
    }
}

/// Types never editable unless `open.editor` says so (spec §5.2), matched exactly.
const NEVER_EDITABLE: [&str; 5] = [
    "text/html",
    "image/svg+xml",
    "application/postscript",
    "application/rtf",
    "application/x-desktop",
];

/// The editable rule (spec §5.2): `open.system`, then `open.editor`, then the built-in
/// exceptions, then `is_text`. Entries match exactly or by `type/*`, case-insensitively.
pub fn editable(
    media_type: &str,
    open: &super::config::OpenConfig,
    is_text: impl Fn(&str) -> bool,
) -> bool {
    if media_type.is_empty() {
        return false;
    }
    let media_type = media_type.to_ascii_lowercase();
    if open.system.iter().any(|p| p.matches(&media_type)) {
        return false;
    }
    if open.editor.iter().any(|p| p.matches(&media_type)) {
        return true;
    }
    if NEVER_EDITABLE.contains(&media_type.as_str()) {
        return false;
    }
    is_text(&media_type)
}

impl MediaPattern {
    pub(crate) fn matches(&self, media_type: &str) -> bool {
        match media_type.split_once('/') {
            Some((t, s)) => t == self.type_ && self.subtype.as_deref().is_none_or(|w| w == s),
            None => false,
        }
    }
}

/// What `find` lists: filters (ANDed), sort and page.
#[derive(Clone, Debug, PartialEq)]
pub struct Query {
    /// A case-insensitive substring of the title.
    pub title: Option<String>,
    pub media_type: Option<MediaPattern>,
    /// Only Resources whose file is gone.
    pub missing: bool,
    /// Only Resources whose file changed.
    pub stale: bool,
    /// Concept references: only Resources tagged with each, or with a narrower Concept.
    pub tags: Vec<String>,
    /// Only the asserted tags count, not narrower Concepts.
    pub exact: bool,
    /// Type references: only Resources typed with each, or with a subclass of it.
    pub types: Vec<String>,
    /// A Resource id: only Resources related to it, in either direction.
    pub related_to: Option<String>,
    /// A relation reference, with `related_to`: only relations of this kind or a sub-property
    /// of it (default: any standard relation, with its sub-properties).
    pub via: Option<String>,
    pub sort: Sort,
    pub offset: usize,
    pub limit: usize,
}

impl Default for Query {
    fn default() -> Query {
        Query {
            title: None,
            media_type: None,
            missing: false,
            stale: false,
            tags: Vec::new(),
            exact: false,
            types: Vec::new(),
            related_to: None,
            via: None,
            sort: Sort::Modified,
            offset: 0,
            limit: 50,
        }
    }
}

/// One page of `find`; `total` counts the Resources matching the filters.
#[derive(Clone, Debug, PartialEq)]
pub struct Found {
    pub results: Vec<Record>,
    pub total: usize,
    pub truncated: bool,
    pub next_offset: Option<usize>,
}

/// The Resources whose `dcterms:subject` reaches `?c` through `skos:broader*`. `?c` is bound
/// with `substitute_variable`; the query text is fixed.
const TAGGED_NARROWER: &str = "SELECT DISTINCT ?r ?c WHERE { \
    ?r <http://purl.org/dc/terms/subject>/<http://www.w3.org/2004/02/skos/core#broader>* ?c }";

/// The Resources whose `dcterms:subject` is `?c`.
const TAGGED_EXACT: &str =
    "SELECT DISTINCT ?r ?c WHERE { ?r <http://purl.org/dc/terms/subject> ?c }";

/// The subjects whose `rdf:type` reaches `?c` through `rdfs:subClassOf*`. `?c` is bound with
/// `substitute_variable`; the query text is fixed.
const TYPED: &str = "SELECT DISTINCT ?r ?c WHERE { \
    ?r <http://www.w3.org/1999/02/22-rdf-syntax-ns#type>/<http://www.w3.org/2000/01/rdf-schema#subClassOf>* ?c }";

/// The Resources tagged with `concept` (or, unless `exact`, a narrower Concept), with the
/// `skos:broader` triples of every graph.
fn tagged(store: &Store, concept: &NamedNode, exact: bool) -> BTreeSet<NamedNode> {
    matching(
        store,
        if exact { TAGGED_EXACT } else { TAGGED_NARROWER },
        concept,
    )
}

/// The subjects typed with `class` or a subclass of it, with the triples of every graph.
fn typed(store: &Store, class: &NamedNode) -> BTreeSet<NamedNode> {
    matching(store, TYPED, class)
}

/// The named `?r` of a fixed query with `?c` bound to `bound`, over the union of the graphs.
fn matching(store: &Store, text: &str, bound: &NamedNode) -> BTreeSet<NamedNode> {
    let mut query = SparqlEvaluator::new()
        .without_default_http_service_handler()
        .parse_query(text)
        .expect("the fixed query parses")
        .substitute_variable(Variable::new_unchecked("c"), bound.clone());
    query.dataset_mut().set_default_graph_as_union();
    let QueryResults::Solutions(solutions) = query
        .on_store(store)
        .execute()
        .expect("evaluating a fixed query on the in-memory store")
    else {
        unreachable!("a SELECT query gives solutions");
    };
    solutions
        .filter_map(|s| {
            match s
                .expect("evaluating a fixed query on the in-memory store")
                .get("r")
            {
                Some(Term::NamedNode(r)) => Some(r.clone()),
                _ => None,
            }
        })
        .collect()
}

/// Lists Resources (spec §6). `stat` gives the size and mtime of the regular file at a path, or
/// `None`; it is called for every candidate when `missing` or `stale` filters, else only for the
/// returned page. Nothing is hashed. An unknown `related_to` Resource is `UNKNOWN_RESOURCE`,
/// then an unknown Concept reference in `tags` is `UNKNOWN_CONCEPT`, then an unknown Type
/// reference in `types` is `UNKNOWN_TYPE`, then an unknown `via` is `UNKNOWN_RELATION`.
pub fn find(
    ctx: &Context,
    store: &Store,
    query: &Query,
    stat: impl Fn(&str) -> Option<(u64, i64)>,
) -> Result<Found, Error> {
    let related_to = query
        .related_to
        .as_deref()
        .map(|id| known(store, id))
        .transpose()?;
    let tags = resolve_tags(ctx, store, &query.tags)?;
    let types = resolve_types(ctx, store, &query.types)?;
    let via: Vec<NamedNode> = match &query.via {
        Some(reference) => vec![relation::resolve_iri(ctx, store, reference)?],
        None => STANDARD_RELATIONS
            .iter()
            .map(|iri| NamedNode::new_unchecked(*iri))
            .collect(),
    };
    let related = related_to.map(|r| {
        via.iter()
            .flat_map(|v| relation::related(store, &r, v))
            .collect::<BTreeSet<NamedNode>>()
    });
    let mut matched: Option<BTreeSet<NamedNode>> = None;
    let sets = related
        .into_iter()
        .chain(tags.iter().map(|tag| tagged(store, tag, query.exact)))
        .chain(types.iter().map(|class| typed(store, class)));
    for these in sets {
        matched = Some(match matched {
            None => these,
            Some(before) => before.intersection(&these).cloned().collect(),
        });
    }
    let title = query.title.as_ref().map(|t| t.to_lowercase());
    let filtered_by_state = query.missing || query.stale;
    // (record, issued)
    let mut candidates: Vec<(Record, Option<String>)> =
        subjects(store, rdf::TYPE.as_str(), iri(RESOURCE).as_ref())
            .iter()
            .filter(|r| matched.as_ref().is_none_or(|t| t.contains(*r)))
            .map(|r| (record(ctx, store, r), r))
            .filter(|(rec, _)| {
                title
                    .as_ref()
                    .is_none_or(|t| rec.title.to_lowercase().contains(t))
                    && query
                        .media_type
                        .as_ref()
                        .is_none_or(|m| m.matches(&rec.media_type))
            })
            .map(|(rec, r)| {
                let issued = (query.sort == Sort::Added)
                    .then(|| catalog_record_of(store, r))
                    .flatten()
                    .and_then(|c| first_literal(store, &c, dcterms::ISSUED));
                (rec, issued)
            })
            .collect();
    if filtered_by_state {
        for (rec, _) in &mut candidates {
            rec.observe(stat(&rec.path));
        }
        candidates
            .retain(|(rec, _)| (!query.missing || rec.missing) && (!query.stale || rec.stale));
    }

    match query.sort {
        Sort::Modified => candidates.sort_by(|a, b| {
            b.0.modified
                .cmp(&a.0.modified)
                .then_with(|| a.0.id.cmp(&b.0.id))
        }),
        Sort::Added => candidates.sort_by(|a, b| {
            // `None` sorts before `Some`, so reversing puts it last.
            b.1.cmp(&a.1).then_with(|| a.0.id.cmp(&b.0.id))
        }),
        Sort::Title => candidates.sort_by(|a, b| {
            a.0.title
                .to_lowercase()
                .cmp(&b.0.title.to_lowercase())
                .then_with(|| a.0.id.cmp(&b.0.id))
        }),
    }

    let total = candidates.len();
    let mut results: Vec<Record> = candidates
        .into_iter()
        .skip(query.offset)
        .take(query.limit)
        .map(|(rec, _)| rec)
        .collect();
    if !filtered_by_state {
        for rec in &mut results {
            rec.observe(stat(&rec.path));
        }
    }
    let end = query.offset.saturating_add(results.len());
    let truncated = end < total;
    Ok(Found {
        results,
        total,
        truncated,
        next_offset: truncated.then_some(end),
    })
}

/// The Concepts that `references` name, in order and without repeats; the first unknown one is
/// `UNKNOWN_CONCEPT`.
fn resolve_tags(
    ctx: &Context,
    store: &Store,
    references: &[String],
) -> Result<Vec<NamedNode>, Error> {
    let mut out: Vec<NamedNode> = Vec::new();
    for reference in references {
        let concept = concept::resolve_iri(ctx, store, reference)?;
        if !out.contains(&concept) {
            out.push(concept);
        }
    }
    Ok(out)
}

/// The Types that `references` name, in order and without repeats; the first unknown one is
/// `UNKNOWN_TYPE`.
fn resolve_types(
    ctx: &Context,
    store: &Store,
    references: &[String],
) -> Result<Vec<NamedNode>, Error> {
    let mut out: Vec<NamedNode> = Vec::new();
    for reference in references {
        let class = types::resolve_iri(ctx, store, reference)?;
        if !out.contains(&class) {
            out.push(class);
        }
    }
    Ok(out)
}

/// The record's field names, in record order.
const FIELDS: [&str; 11] = [
    "id",
    "path",
    "title",
    "media_type",
    "editable",
    "missing",
    "stale",
    "types",
    "tags",
    "byte_size",
    "modified",
];

/// Parses a comma-separated `--fields` list into names in record order, without duplicates.
pub fn parse_fields(list: &str) -> Result<Vec<String>, Error> {
    let mut wanted = BTreeSet::new();
    for name in list.split(',') {
        match FIELDS.iter().position(|f| *f == name) {
            Some(i) => {
                wanted.insert(i);
            }
            None => {
                return Err(Error::usage(&format!(
                    "unknown field {name:?}; valid fields: {}",
                    FIELDS.join(", ")
                )));
            }
        }
    }
    Ok(wanted.into_iter().map(|i| FIELDS[i].to_string()).collect())
}

/// The record as a JSON object holding only `fields`, in record order.
pub fn narrow(record: &Record, fields: &[String]) -> serde_json::Value {
    let serde_json::Value::Object(full) = serde_json::to_value(record).expect("records serialize")
    else {
        unreachable!("a record is an object");
    };
    let mut out = serde_json::Map::new();
    for name in FIELDS {
        if fields.iter().any(|f| f == name) {
            out.insert(name.to_string(), full[name].clone());
        }
    }
    serde_json::Value::Object(out)
}

/// The default title: the file name without its (last) extension, control characters replaced
/// by U+FFFD; the whole file name if that leaves nothing.
fn default_title(path: &str) -> String {
    let path = Path::new(path);
    let stem = path.file_stem().and_then(|s| s.to_str()).unwrap_or("");
    let name = if stem.is_empty() {
        path.file_name().and_then(|s| s.to_str()).unwrap_or("")
    } else {
        stem
    };
    name.chars()
        .map(|c| if c.is_control() { '\u{fffd}' } else { c })
        .collect()
}

/// Whether a media type is an IANA one: neither its type nor its subtype starts with `x-`.
fn is_iana(media_type: &str) -> bool {
    !media_type.split('/').any(|part| part.starts_with("x-"))
}

fn media_iri(base: &str, media_type: &str) -> Result<NamedNode, Error> {
    NamedNode::new(format!("{base}{media_type}"))
        .map_err(|_| Error::usage("the media type does not make a valid IRI"))
}

/// A full hyphenated UUID, bare or after `urn:uuid:`, in any case, as a lowercase bare UUID.
pub(crate) fn parse_uuid(reference: &str) -> Option<String> {
    let bare = match reference.get(..9) {
        Some(prefix) if prefix.eq_ignore_ascii_case("urn:uuid:") => &reference[9..],
        _ => reference,
    };
    let well_formed = bare.len() == 36
        && bare.bytes().enumerate().all(|(i, b)| match i {
            8 | 13 | 18 | 23 => b == b'-',
            _ => b.is_ascii_hexdigit(),
        });
    well_formed.then(|| bare.to_ascii_lowercase())
}

/// The Resource with this bare id, or `UNKNOWN_RESOURCE`.
pub(crate) fn known(store: &Store, id: &str) -> Result<NamedNode, Error> {
    Some(urn(id))
        .filter(|r| is_resource(store, r))
        .ok_or_else(|| Error::unknown_resource(id))
}

fn is_resource(store: &Store, resource: &NamedNode) -> bool {
    has(store, resource, rdf::TYPE.as_str(), iri(RESOURCE).as_ref())
}

/// The Resource whose `dcat:downloadURL` is the URL of `path`.
pub(crate) fn by_path(store: &Store, path: &str) -> Option<NamedNode> {
    let url = NamedNode::new(file_url(path)).ok()?;
    subjects(store, dcat::DOWNLOAD_URL, url.as_ref().into())
        .into_iter()
        .find(|r| is_resource(store, r))
}

/// The user Person, if one is minted: the first `prov:Person`, by IRI.
pub(crate) fn user(store: &Store) -> Option<NamedNode> {
    subjects(store, rdf::TYPE.as_str(), iri(prov::PERSON).as_ref())
        .into_iter()
        .next()
}

/// The checksum node `add` mints for a Resource.
fn checksum_node(resource: &NamedNode) -> NamedNode {
    NamedNode::new_unchecked(format!("{}#sha256", resource.as_str()))
}

fn catalog_records_of(store: &Store, resource: &NamedNode) -> Vec<NamedNode> {
    subjects(store, foaf::PRIMARY_TOPIC, TermRef::from(resource.as_ref()))
        .into_iter()
        .filter(|c| {
            has(
                store,
                c,
                rdf::TYPE.as_str(),
                iri(dcat::CATALOG_RECORD).as_ref(),
            )
        })
        .collect()
}

fn catalog_record_of(store: &Store, resource: &NamedNode) -> Option<NamedNode> {
    catalog_records_of(store, resource).into_iter().next()
}

/// The record of a Resource, as the store has it; `missing` and `stale` are left false.
pub(crate) fn record(ctx: &Context, store: &Store, resource: &NamedNode) -> Record {
    let path = recorded_path(store, resource);
    let media_type = first_iri(store, resource, dcat::MEDIA_TYPE)
        .and_then(|m| {
            m.as_str()
                .strip_prefix(IANA_MEDIA_TYPES)
                .map(str::to_string)
        })
        .or_else(|| {
            first_iri(store, resource, dcterms::FORMAT).and_then(|m| {
                m.as_str()
                    .strip_prefix(HALI_MEDIA_TYPES)
                    .map(str::to_string)
            })
        })
        .unwrap_or_default();
    let types: BTreeSet<String> = objects(store, resource, rdf::TYPE.as_str())
        .into_iter()
        .filter_map(|t| match t {
            Term::NamedNode(n) if n.as_str() != RESOURCE => Some(id_of(&n)),
            _ => None,
        })
        .collect();
    let mut tags: Vec<Tag> = objects(store, resource, dcterms::SUBJECT)
        .into_iter()
        .filter_map(|t| match t {
            Term::NamedNode(c) => Some(Tag {
                id: id_of(&c),
                label: pref_label(store, &c, ctx.language()).unwrap_or_default(),
            }),
            _ => None,
        })
        .collect();
    tags.sort_by(|a, b| (&a.label, &a.id).cmp(&(&b.label, &b.id)));
    Record {
        id: id_of(resource),
        path,
        title: first_literal(store, resource, dcterms::TITLE).unwrap_or_default(),
        editable: editable(&media_type, ctx.open(), crate::media_type::is_text),
        media_type,
        missing: false,
        stale: false,
        types: types.into_iter().collect(),
        tags,
        byte_size: first_literal(store, resource, dcat::BYTE_SIZE)
            .and_then(|s| s.parse().ok())
            .unwrap_or(0),
        modified: first_literal(store, resource, dcterms::MODIFIED).unwrap_or_default(),
    }
}

/// The path a Resource records: its `dcat:downloadURL` decoded, or the URL as is when it is not
/// a `file:` URL hali can decode; empty when it has none.
pub(crate) fn recorded_path(store: &Store, resource: &NamedNode) -> String {
    first_iri(store, resource, dcat::DOWNLOAD_URL)
        .map(|u| path_from_file_url(u.as_str()).unwrap_or_else(|| u.as_str().to_string()))
        .unwrap_or_default()
}

/// A Concept's prefLabel in `language`, from any graph.
fn pref_label(store: &Store, concept: &NamedNode, language: &str) -> Option<String> {
    store
        .quads_for_pattern(
            Some(concept.as_ref().into()),
            Some(named(skos::PREF_LABEL)),
            None,
            None,
        )
        .filter_map(|q| match q.expect("reading the in-memory store").object {
            Term::Literal(l) if l.language() == Some(language) => Some(l.value().to_string()),
            _ => None,
        })
        .min()
}

/// The objects of a subject's predicate in resources.ttl, sorted.
fn objects(store: &Store, subject: &NamedNode, predicate: &str) -> Vec<Term> {
    let graph = File::Resources.graph();
    let mut out: Vec<Term> = store
        .quads_for_pattern(
            Some(subject.as_ref().into()),
            Some(named(predicate)),
            None,
            Some(graph.as_ref().into()),
        )
        .map(|q| q.expect("reading the in-memory store").object)
        .collect();
    out.sort_by_cached_key(ToString::to_string);
    out
}

fn first_iri(store: &Store, subject: &NamedNode, predicate: &str) -> Option<NamedNode> {
    objects(store, subject, predicate)
        .into_iter()
        .find_map(|t| match t {
            Term::NamedNode(n) => Some(n),
            _ => None,
        })
}

fn first_literal(store: &Store, subject: &NamedNode, predicate: &str) -> Option<String> {
    objects(store, subject, predicate)
        .into_iter()
        .find_map(|t| match t {
            Term::Literal(l) => Some(l.value().to_string()),
            _ => None,
        })
}

/// The named subjects with `predicate object` in resources.ttl, sorted by IRI.
pub(crate) fn subjects(store: &Store, predicate: &str, object: TermRef<'_>) -> Vec<NamedNode> {
    let graph = File::Resources.graph();
    let found: BTreeSet<String> = store
        .quads_for_pattern(
            None,
            Some(named(predicate)),
            Some(object),
            Some(graph.as_ref().into()),
        )
        .filter_map(|q| match q.expect("reading the in-memory store").subject {
            NamedOrBlankNode::NamedNode(n) => Some(n.into_string()),
            _ => None,
        })
        .collect();
    found.into_iter().map(NamedNode::new_unchecked).collect()
}

fn has(store: &Store, subject: &NamedNode, predicate: &str, object: TermRef<'_>) -> bool {
    let graph = File::Resources.graph();
    store
        .quads_for_pattern(
            Some(subject.as_ref().into()),
            Some(named(predicate)),
            Some(object),
            Some(graph.as_ref().into()),
        )
        .next()
        .is_some()
}

pub(crate) fn urn(id: &str) -> NamedNode {
    NamedNode::new_unchecked(format!("urn:uuid:{id}"))
}

/// An id as `--json` prints it: a `urn:uuid:` without the prefix, a `hali:` term by its local
/// name, anything else as the whole IRI.
pub(crate) fn id_of(node: &NamedNode) -> String {
    let iri = node.as_str();
    iri.strip_prefix("urn:uuid:")
        .or_else(|| iri.strip_prefix(HALI))
        .unwrap_or(iri)
        .to_string()
}

fn named(iri: &str) -> NamedNodeRef<'_> {
    NamedNodeRef::new_unchecked(iri)
}

/// How many Resources are cataloged: the named subjects with `rdf:type hali:Resource` in
/// resources.ttl.
pub(crate) fn cataloged_count(store: &Store) -> usize {
    subjects(store, rdf::TYPE.as_str(), iri(RESOURCE).as_ref()).len()
}

pub(crate) fn iri(iri: &str) -> Term {
    NamedNode::new_unchecked(iri).into()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn uuids_parse_in_full_only() {
        let id = "018bcfe5-6801-710a-adec-89025cc1beeb";
        assert_eq!(parse_uuid(id).as_deref(), Some(id));
        assert_eq!(
            parse_uuid(&format!("URN:UUID:{}", id.to_uppercase())).as_deref(),
            Some(id)
        );
        for bad in [
            "018bcfe5",
            "018bcfe5-6801",
            &id[..35],
            "018bcfe56801710aadec89025cc1beeb",
        ] {
            assert_eq!(parse_uuid(bad), None, "{bad}");
        }
    }

    #[test]
    fn default_titles() {
        assert_eq!(default_title("/a/archive.tar.gz"), "archive.tar");
        assert_eq!(default_title("/a/.bashrc"), ".bashrc");
        assert_eq!(default_title("/a/a\u{1}b.txt"), "a\u{fffd}b");
    }

    #[test]
    fn titles_are_trimmed_and_checked() {
        assert_eq!(normalise_title("  Field Notes ").unwrap(), "Field Notes");
        for bad in ["", "   ", "a\u{7}b", "tab\there"] {
            assert_eq!(normalise_title(bad).unwrap_err().exit_code(), 2, "{bad:?}");
        }
    }

    #[test]
    fn x_types_are_not_iana() {
        assert!(is_iana("text/plain"));
        assert!(!is_iana("application/x-shellscript"));
        assert!(!is_iana("x-epoc/x-sisx-app"));
    }

    #[test]
    fn observe_sets_missing_and_stale() {
        let mut r = Record {
            id: String::new(),
            path: String::new(),
            title: String::new(),
            media_type: String::new(),
            editable: false,
            missing: false,
            stale: false,
            types: Vec::new(),
            tags: Vec::new(),
            byte_size: 6,
            modified: "2026-10-20T14:02:11Z".to_string(),
        };
        r.observe(Some((6, 1_792_504_931)));
        assert!(!r.missing && !r.stale);
        r.observe(Some((7, 1_792_504_931)));
        assert!(r.stale);
        r.observe(Some((6, 1_792_504_932)));
        assert!(r.stale);
        r.observe(None);
        assert!(r.missing && !r.stale);
    }
}
