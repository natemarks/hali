//! SHACL validation through rudof's `shacl` crate (spec §2.7). This is the only code that talks
//! to rudof.
//!
//! hali never hands Turtle text to rudof's parsers: the triples are copied from the store. The
//! shapes graph is the core graph plus the extensions graph; the data graph is every graph.

use super::SHAPES_TTL;
use crate::storage::{CORE_GRAPH, EXTENSIONS_GRAPH, Store};
use oxigraph::model::{
    NamedNode, NamedNodeRef, NamedOrBlankNode, NamedOrBlankNodeRef, Quad, QuadRef, Term,
};
use oxttl::TurtleParser;
use rudof_rdf::rdf_core::term::Object;
use rudof_rdf::rdf_impl::OxigraphInMemory;
use serde::Serialize;
use shacl::ir::IRSchema;
use shacl::rdf::ShaclParser;
use shacl::types::Severity;
use shacl::validator::processor::{GraphValidation, ShaclProcessor};
use shacl::validator::report::ValidationResult;
use shacl::validator::store::Graph;
use shacl::validator::{ShaclConfig, ShaclValidationMode};
use std::collections::{BTreeMap, BTreeSet, HashMap, HashSet};

const SH: &str = "http://www.w3.org/ns/shacl#";

/// `sh:` predicates refused in `extensions.ttl`: they carry or shape SPARQL text, and rudof's
/// SPARQL evaluator has an HTTP `SERVICE` handler hali cannot switch off.
const REFUSED: [&str; 7] = [
    "select",
    "ask",
    "sparql",
    "prefixes",
    "declare",
    "prefix",
    "namespace",
];

/// One SHACL validation result, as `--json` prints it.
#[derive(Clone, Debug, PartialEq, Serialize)]
pub struct Violation {
    /// The focus node, in N-Triples form.
    pub focus_node: String,
    /// The source shape's IRI; `None` for a blank-node shape.
    pub shape: Option<String>,
    /// The predicate IRI, a SPARQL-like path for complex paths, `None` for node-level results.
    pub path: Option<String>,
    /// The constraint component IRI.
    pub constraint: String,
    /// The `sh:` local name of the severity, e.g. `Violation`.
    pub severity: String,
    /// The value node, in N-Triples form.
    pub value: Option<String>,
    pub message: String,
}

/// The shapes cannot be used: they hold SHACL-SPARQL from `extensions.ttl`, or do not compile.
#[derive(Debug)]
pub struct ShapesInvalid;

/// Validates the store, plus `extra` quads not (yet) in it and minus the `removed` quads, against
/// the shapes in the store. The results are unordered.
pub fn validate(
    store: &Store,
    extra: &[Quad],
    removed: &[Quad],
) -> Result<Vec<Violation>, ShapesInvalid> {
    refuse(store)?;
    quietly(|| run(store, extra, removed))
}

/// Runs the rudof calls with the panic hook silenced, turning a panic into `ShapesInvalid`. The
/// default hook would print the panic message, which can echo stored text, to stderr.
fn quietly<T>(f: impl FnOnce() -> Result<T, ShapesInvalid>) -> Result<T, ShapesInvalid> {
    let hook = std::panic::take_hook();
    std::panic::set_hook(Box::new(|_| {}));
    let result = std::panic::catch_unwind(std::panic::AssertUnwindSafe(f));
    std::panic::set_hook(hook);
    result.unwrap_or(Err(ShapesInvalid))
}

fn run(store: &Store, extra: &[Quad], removed: &[Quad]) -> Result<Vec<Violation>, ShapesInvalid> {
    let mut data = OxigraphInMemory::new();
    let mut classes = Classes::default();
    for quad in store.iter() {
        let quad = quad.expect("reading the in-memory store");
        if !removed.contains(&quad) {
            classes.note(quad.as_ref());
            add(&mut data, quad.as_ref());
        }
    }
    for quad in extra {
        classes.note(quad.as_ref());
        add(&mut data, quad.as_ref());
    }
    let schema = shapes(store, &classes)?;
    let graph = Graph::try_from(data).expect("building the in-memory SHACL data graph");
    let report = GraphValidation::new(graph)
        .validate(
            &schema,
            &ShaclValidationMode::Native,
            &ShaclConfig::default(),
        )
        .map_err(|_| ShapesInvalid)?;
    Ok(report
        .results()
        .iter()
        .map(|r| violation(store, r))
        .collect())
}

/// Refuses an extensions graph that holds a `REFUSED` predicate, says anything about a named
/// subject of the embedded core shapes (it could switch them off or reuse their SPARQL), or names
/// one as an object (it could run their SPARQL on its own focus nodes), so that only hali's own
/// query text, with hali's own focus nodes, reaches rudof's SPARQL evaluator. It also refuses a
/// triple term as an object: rudof prints such a term on stdout before panicking.
fn refuse(store: &Store) -> Result<(), ShapesInvalid> {
    let extensions = NamedNodeRef::new_unchecked(EXTENSIONS_GRAPH);
    let mut core_shapes = Vec::new();
    for triple in TurtleParser::new().for_slice(SHAPES_TTL) {
        let subject = triple
            .expect("the embedded shapes are valid Turtle")
            .subject;
        if let NamedOrBlankNode::NamedNode(subject) = subject {
            let found = store
                .quads_for_pattern(
                    Some(subject.as_ref().into()),
                    None,
                    None,
                    Some(extensions.into()),
                )
                .next()
                .is_some();
            if found {
                return Err(ShapesInvalid);
            }
            core_shapes.push(subject);
        }
    }
    for quad in store.quads_for_pattern(None, None, None, Some(extensions.into())) {
        match quad.expect("reading the in-memory store").object {
            Term::Triple(_) => return Err(ShapesInvalid),
            Term::NamedNode(object) if core_shapes.contains(&object) => {
                return Err(ShapesInvalid);
            }
            _ => {}
        }
    }
    for predicate in REFUSED {
        let predicate = format!("{SH}{predicate}");
        let found = store
            .quads_for_pattern(
                None,
                Some(NamedNodeRef::new_unchecked(&predicate)),
                None,
                Some(extensions.into()),
            )
            .next()
            .is_some();
        if found {
            return Err(ShapesInvalid);
        }
    }
    Ok(())
}

/// Parses and compiles the shapes graph.
///
/// rudof binds a SPARQL constraint's focus node with `VALUES ?this { … }`, where a blank node is
/// invalid SPARQL. So each `sh:targetClass C` of a core shape with `sh:sparql` is handed to rudof
/// as one `sh:targetNode` per IRI instance of `C` in the data: blank nodes are never its focus
/// nodes. (`refuse` keeps `sh:sparql` out of the extensions, so only core shapes have it.)
///
/// Only `sh:targetClass` is rewritten, because it is the only target the core `sh:sparql` shapes
/// use. A future core `sh:sparql` shape with `sh:targetSubjectsOf`, `sh:targetObjectsOf` or an
/// implicit class target (a shape that is itself an `rdfs:Class`) would hit the same rudof 0.3.35
/// bug on a blank focus node, and needs the same rewrite.
///
/// rudof keeps one `sh:message` per subject and language, whichever it reads last, in no fixed
/// order. So it is handed only the smallest of each, which keeps a result the same between runs.
///
/// Blank-node instances are deliberately left unchecked by the SPARQL shapes. A blank-node
/// `hali:Resource` is still reported, by `hali:ResourceShape`'s `sh:nodeKind sh:IRI` (SHACL Core,
/// which rudof evaluates without SPARQL).
fn shapes(store: &Store, classes: &Classes) -> Result<IRSchema, ShapesInvalid> {
    let target_class = format!("{SH}targetClass");
    let target_node = format!("{SH}targetNode");
    let target_node = NamedNodeRef::new_unchecked(&target_node);
    let sparql = format!("{SH}sparql");
    let core = NamedNodeRef::new_unchecked(CORE_GRAPH);
    let message = format!("{SH}message");
    let mut messages = BTreeMap::new();
    let mut rdf = OxigraphInMemory::new();
    for graph in [CORE_GRAPH, EXTENSIONS_GRAPH] {
        let graph = NamedNodeRef::new_unchecked(graph);
        for quad in store.quads_for_pattern(None, None, None, Some(graph.into())) {
            let quad = quad.expect("reading the in-memory store");
            let sparql_target = graph == core
                && quad.predicate.as_str() == target_class
                && store
                    .quads_for_pattern(
                        Some(quad.subject.as_ref()),
                        Some(NamedNodeRef::new_unchecked(&sparql)),
                        None,
                        Some(core.into()),
                    )
                    .next()
                    .is_some();
            if sparql_target {
                for node in classes.named_instances(quad.object.clone()) {
                    rdf.add_triple_ref(quad.subject.as_ref(), target_node, node.as_ref())
                        .expect("adding to an in-memory graph cannot fail");
                }
                continue;
            }
            match &quad.object {
                Term::Literal(l) if quad.predicate.as_str() == message => {
                    let language = l.language().map(str::to_ascii_lowercase);
                    let smallest = messages
                        .entry((quad.subject.to_string(), language))
                        .or_insert_with(|| quad.clone());
                    if l.value() < literal_value(&smallest.object) {
                        *smallest = quad;
                    }
                }
                _ => add(&mut rdf, quad.as_ref()),
            }
        }
    }
    for quad in messages.values() {
        add(&mut rdf, quad.as_ref());
    }
    let ast = ShaclParser::new(rdf).parse().map_err(|_| ShapesInvalid)?;
    IRSchema::compile(&ast).map_err(|_| ShapesInvalid)
}

/// The lexical form of a literal; "" for any other term.
fn literal_value(term: &Term) -> &str {
    match term {
        Term::Literal(l) => l.value(),
        _ => "",
    }
}

/// The data graph's `rdf:type` and `rdfs:subClassOf` triples, by object.
#[derive(Default)]
struct Classes {
    instances: HashMap<Term, Vec<NamedOrBlankNode>>,
    subclasses: HashMap<Term, Vec<NamedOrBlankNode>>,
}

impl Classes {
    fn note(&mut self, quad: QuadRef<'_>) {
        let map = match quad.predicate.as_str() {
            "http://www.w3.org/1999/02/22-rdf-syntax-ns#type" => &mut self.instances,
            "http://www.w3.org/2000/01/rdf-schema#subClassOf" => &mut self.subclasses,
            _ => return,
        };
        map.entry(quad.object.into_owned())
            .or_default()
            .push(quad.subject.into_owned());
    }

    /// The SHACL instances of `class` (`rdf:type/rdfs:subClassOf*`) that are IRIs.
    fn named_instances(&self, class: Term) -> BTreeSet<NamedNode> {
        let mut found = BTreeSet::new();
        let mut seen = HashSet::from([class.clone()]);
        let mut pending = vec![class];
        while let Some(class) = pending.pop() {
            for node in self.instances.get(&class).into_iter().flatten() {
                if let NamedOrBlankNode::NamedNode(node) = node {
                    found.insert(node.clone());
                }
            }
            for sub in self.subclasses.get(&class).into_iter().flatten() {
                let sub = Term::from(sub.clone());
                if seen.insert(sub.clone()) {
                    pending.push(sub);
                }
            }
        }
        found
    }
}

fn add(rdf: &mut OxigraphInMemory, quad: QuadRef<'_>) {
    rdf.add_triple_ref(quad.subject, quad.predicate, quad.object)
        .expect("adding to an in-memory graph cannot fail");
}

fn violation(store: &Store, result: &ValidationResult) -> Violation {
    let shape = match result.source() {
        Some(Object::Iri(iri)) => Some(iri.to_string()),
        _ => None,
    };
    let constraint = result.constraint_component().to_string();
    let message = english(result)
        .or_else(|| shape.as_deref().and_then(|s| shape_message(store, s)))
        .unwrap_or_else(|| {
            let local = constraint.rsplit(['#', '/']).next().unwrap_or(&constraint);
            let local = local.strip_suffix("ConstraintComponent").unwrap_or(local);
            format!("{local} constraint not satisfied")
        });
    Violation {
        focus_node: nt(result.focus_node()),
        shape,
        path: result.path().map(ToString::to_string),
        constraint,
        severity: match result.severity() {
            Severity::Generic(iri) => {
                let iri = iri.to_string();
                iri.rsplit(['#', '/']).next().unwrap_or(&iri).to_string()
            }
            known => known.to_string(),
        },
        value: result.value().map(nt),
        message,
    }
}

/// The result's `@en` message. rudof's own engine text is untagged, so it is never picked.
fn english(result: &ValidationResult) -> Option<String> {
    result
        .message()
        .iter()
        .find(|(lang, _)| {
            lang.as_ref()
                .is_some_and(|l| l.as_str().eq_ignore_ascii_case("en"))
        })
        .map(|(_, message)| message.clone())
}

/// A shape's `sh:message` in the shapes graph: `@en`, else untagged.
fn shape_message(store: &Store, shape: &str) -> Option<String> {
    let predicate = format!("{SH}message");
    let mut untagged = None;
    for graph in [CORE_GRAPH, EXTENSIONS_GRAPH] {
        let quads = store.quads_for_pattern(
            Some(NamedOrBlankNodeRef::from(NamedNodeRef::new_unchecked(
                shape,
            ))),
            Some(NamedNodeRef::new_unchecked(&predicate)),
            None,
            Some(NamedNodeRef::new_unchecked(graph).into()),
        );
        for quad in quads {
            if let Term::Literal(l) = quad.expect("reading the in-memory store").object {
                match l.language() {
                    Some(lang) if lang.eq_ignore_ascii_case("en") => {
                        return Some(l.value().to_string());
                    }
                    None => untagged = untagged.or_else(|| Some(l.value().to_string())),
                    Some(_) => {}
                }
            }
        }
    }
    untagged
}

/// A term in N-Triples form.
fn nt(object: &Object) -> String {
    oxigraph::model::Term::from(object.clone()).to_string()
}
