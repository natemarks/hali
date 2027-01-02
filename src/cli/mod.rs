//! The CLI adapter: clap definitions, wiring of the seams, text/JSON rendering, exit codes.

use crate::core::resource::{self, FileFacts, Record};
use crate::core::{
    self, Change, Clock, Context, Error, IdGen, Op, concept, describe, relation, schema, types,
    validate,
};
use crate::{media_type, ontology, paths, storage};
use clap::{CommandFactory, Parser, Subcommand};
mod examples;
mod generate;
use serde::Serialize;
use std::ffi::OsString;
use std::io::{BufRead, IsTerminal, Read, Write};

/// The most bytes read from the confirmation prompt, newline included.
const MAX_ANSWER: u64 = 64;
use std::collections::HashMap;
use std::path::Path;
use std::process::ExitCode;

/// The JSON contract version (spec §9.3).
const SCHEMA_VERSION: u32 = 1;

#[derive(Parser)]
#[command(
    name = "hali",
    bin_name = "hali",
    version,
    about,
    disable_help_subcommand = true,
    before_help = examples::HALI
)]
struct Cli {
    /// Print JSON instead of text
    #[arg(long, global = true)]
    json: bool,
    /// Show the triple changes a mutating command would make, and write nothing
    #[arg(long, global = true)]
    dry_run: bool,
    /// Confirm a destructive command without asking
    #[arg(long, global = true)]
    yes: bool,
    /// Attribute new catalog records to this AI agent (overrides HALI_AGENT)
    #[arg(long, global = true, value_name = "NAME", value_parser = agent_flag)]
    agent: Option<String>,
    #[command(subcommand)]
    command: Command,
}

#[derive(Subcommand)]
enum Command {
    /// Catalog files in place; re-adding a cataloged file returns its Resource
    #[command(before_help = examples::ADD)]
    Add {
        /// Files to catalog (symlinks are resolved to the real path)
        #[arg(required = true, value_name = "PATH")]
        paths: Vec<OsString>,
        /// The title, for one path only (default: the file name without extension)
        #[arg(long, value_parser = parse_title)]
        title: Option<String>,
        /// Type new Resources with this Type (a name or a label; repeatable)
        #[arg(long = "type", value_name = "TYPE")]
        types: Vec<String>,
        /// Tag new Resources with this Concept (a slug or a label; repeatable)
        #[arg(long = "tag", value_name = "CONCEPT")]
        tags: Vec<String>,
        /// Catalog a file as a new Resource even when it has the content of a Missing Resource
        #[arg(long)]
        new: bool,
    },
    /// Create a markdown file holding `# <title>` in files.dir and catalog it; never opens it
    #[command(before_help = examples::NEW)]
    New {
        /// The title; the file is named after it (`<slug>.md`, `-2`, `-3`, … when taken)
        title: String,
        /// Type the new Resource with this Type (a name or a label; repeatable)
        #[arg(long = "type", value_name = "TYPE")]
        types: Vec<String>,
        /// Tag the new Resource with this Concept (a slug or a label; repeatable)
        #[arg(long = "tag", value_name = "CONCEPT")]
        tags: Vec<String>,
        /// Print only the path of the file (wins over --json)
        #[arg(long)]
        path_only: bool,
    },
    /// Manage the Concepts of the topics scheme
    #[command(subcommand)]
    #[command(before_help = examples::CONCEPT)]
    Concept(ConceptCommand),
    /// Edit a Resource: its title, its Types and its tags
    #[command(group(
        clap::ArgGroup::new("change")
            .required(true)
            .multiple(true)
            .args(["title", "add_types", "remove_types", "add_tags", "remove_tags"])
    ))]
    #[command(before_help = examples::EDIT)]
    Edit {
        /// A path or a full UUID
        #[arg(value_name = "REF")]
        reference: String,
        /// The new title
        #[arg(long, value_parser = parse_title)]
        title: Option<String>,
        /// Type the Resource with this Type (a name or a label; repeatable)
        #[arg(long = "add-type", value_name = "TYPE")]
        add_types: Vec<String>,
        /// Remove this Type from the Resource (a name or a label; repeatable)
        #[arg(long = "remove-type", value_name = "TYPE")]
        remove_types: Vec<String>,
        /// Tag the Resource with this Concept (a slug or a label; repeatable)
        #[arg(long = "add-tag", value_name = "CONCEPT")]
        add_tags: Vec<String>,
        /// Untag the Resource from this Concept (a slug or a label; repeatable)
        #[arg(long = "remove-tag", value_name = "CONCEPT")]
        remove_tags: Vec<String>,
    },
    /// Remove a Resource and its catalog record from the ontology; the file is left alone
    #[command(before_help = examples::FORGET)]
    Forget {
        /// A path or a full UUID
        #[arg(value_name = "REF")]
        reference: String,
        /// Forget it even when other Resources relate to it, removing those relations too
        #[arg(long)]
        force: bool,
    },
    /// Re-record the hash, size and mtime of Resources from their files
    #[command(group(
        clap::ArgGroup::new("which")
            .required(true)
            .multiple(false)
            .args(["refs", "all"])
    ))]
    #[command(before_help = examples::REFRESH)]
    Refresh {
        /// Paths or full UUIDs; always re-hashed
        #[arg(value_name = "REF")]
        refs: Vec<String>,
        /// Every Resource; hashes only the Stale ones
        #[arg(long)]
        all: bool,
    },
    /// Register the files under a directory, refresh changed ones and report vanished ones
    #[command(before_help = examples::SCAN)]
    Scan {
        /// The Scan root: a directory (symlinks are resolved to the real path); without it,
        /// every remembered root with its own settings
        #[arg(value_name = "ROOT")]
        root: Option<OsString>,
        /// List the remembered Scan roots and their settings
        #[arg(long)]
        list: bool,
        /// Stop remembering this Scan root; its Resources stay cataloged
        #[arg(long, value_name = "ROOT")]
        forget_root: Option<OsString>,
        /// Walk hidden files and directories too
        #[arg(long)]
        include_hidden: bool,
        /// Ignore .gitignore, .ignore, .haliignore, .git/info/exclude and the global gitignore
        #[arg(long)]
        no_ignore: bool,
        /// Skip what matches this gitignore glob, relative to the root (repeatable)
        #[arg(long = "exclude", value_name = "GLOB")]
        excludes: Vec<String>,
        /// Register no new file larger than this: bytes, or with B, KiB, MiB, GiB or TiB (default: 1GiB)
        #[arg(long, value_name = "SIZE", value_parser = parse_max_size)]
        max_size: Option<u64>,
        /// Register only new files of this media type: `type/subtype` or `type/*` (repeatable)
        #[arg(long = "media-type", value_name = "TYPE", value_parser = parse_media_pattern)]
        media_types: Vec<resource::MediaPattern>,
        /// Forget the Missing Resources under the root (asks first; files are never touched)
        #[arg(long)]
        prune: bool,
        /// With --prune: forget them even when other Resources relate to them, removing those relations too
        #[arg(long)]
        force: bool,
    },
    /// Relate Resource A to Resource B by a relation kind; only this direction is stored
    #[command(before_help = examples::RELATE)]
    Relate {
        /// A path or a full UUID
        #[arg(value_name = "A")]
        from: String,
        /// A relation kind
        #[arg(value_name = "RELATION")]
        relation: String,
        /// A path or a full UUID
        #[arg(value_name = "B")]
        to: String,
    },
    /// Repair Missing Resources: search roots for their files, or record where one moved
    #[command(before_help = examples::RELINK)]
    Relink {
        /// With PATH: a path or a full UUID of the Resource that moved
        #[arg(value_name = "REF")]
        reference: Option<String>,
        /// With REF: the file the Resource is now (symlinks are resolved to the real path)
        #[arg(value_name = "PATH")]
        path: Option<OsString>,
        /// Search this directory instead of the default root (repeatable)
        #[arg(long = "root", value_name = "DIR")]
        roots: Vec<OsString>,
        /// With REF and PATH: relink even when the content differs, and record the new content
        #[arg(long)]
        force: bool,
    },
    /// Print the core ontology version, the store path, the counts and the vocabulary
    #[command(before_help = examples::DESCRIBE)]
    Describe {
        /// Only the version, the store path and the counts
        #[arg(long)]
        brief: bool,
    },
    /// Run a read-only SPARQL query (SELECT, ASK, CONSTRUCT, DESCRIBE) over all named graphs
    #[command(before_help = examples::QUERY)]
    Query {
        /// The SPARQL query text; the §3.4 prefixes are predeclared
        #[arg(value_name = "SPARQL")]
        query: String,
    },
    /// Manage the relation kinds: the standard relations and their sub-properties
    #[command(subcommand)]
    #[command(before_help = examples::RELATION)]
    Relation(RelationCommand),
    /// Remove the relation of Resource A to Resource B by exactly this relation kind
    #[command(before_help = examples::UNRELATE)]
    Unrelate {
        /// A path or a full UUID
        #[arg(value_name = "A")]
        from: String,
        /// A relation kind
        #[arg(value_name = "RELATION")]
        relation: String,
        /// A path or a full UUID (also of a Resource no longer cataloged)
        #[arg(value_name = "B")]
        to: String,
    },
    /// Print the JSON Schema of a command's --json output, or of the error envelope
    #[command(before_help = examples::SCHEMA)]
    Schema {
        /// A command path as separate words (`concept add`) or `error`; omit to list the names
        name: Vec<String>,
    },
    /// List Resources, with filters, a sort and paging
    #[command(before_help = examples::FIND)]
    Find {
        /// Only titles containing this text, case-insensitively
        #[arg(long)]
        title: Option<String>,
        /// Only this media type: `type/subtype` or `type/*`
        #[arg(long, value_parser = parse_media_pattern)]
        media_type: Option<resource::MediaPattern>,
        /// Only Resources whose file is gone
        #[arg(long)]
        missing: bool,
        /// Only Resources whose file changed since it was cataloged
        #[arg(long)]
        stale: bool,
        /// Only Resources tagged with this Concept or a narrower one (repeatable: all must match)
        #[arg(long = "tag", value_name = "CONCEPT")]
        tags: Vec<String>,
        /// With --tag, match only the Concept itself, not narrower ones
        #[arg(long)]
        exact: bool,
        /// Only Resources of this Type or a subtype of it (repeatable: all must match)
        #[arg(long = "type", value_name = "TYPE")]
        types: Vec<String>,
        /// Only Resources related to this one, in either direction (a path or a full UUID)
        #[arg(long, value_name = "REF")]
        related_to: Option<String>,
        /// With --related-to, only this relation kind or a sub-property of it
        #[arg(long, value_name = "RELATION", requires = "related_to")]
        via: Option<String>,
        /// The order: modified and added are newest first
        #[arg(long, value_enum, default_value_t = SortArg::Modified)]
        sort: SortArg,
        /// Maximum number of results
        #[arg(long, default_value_t = 50, allow_hyphen_values = true, value_parser = parse_limit)]
        limit: usize,
        /// Results to skip
        #[arg(long, default_value_t = 0, allow_hyphen_values = true)]
        offset: usize,
        /// Print only these comma-separated fields of each result, in --json
        #[arg(long, value_parser = parse_fields)]
        fields: Option<FieldList>,
        /// Print only the file paths, one per line
        #[arg(long)]
        path_only: bool,
    },
    /// Manage the Types: the classes under hali:Resource
    #[command(subcommand)]
    #[command(before_help = examples::TYPE)]
    Type(TypeCommand),
    /// Show one Resource with its catalog record
    #[command(before_help = examples::SHOW)]
    Show {
        /// A path or a full UUID
        #[arg(value_name = "REF")]
        reference: String,
        /// Print only the file's path
        #[arg(long)]
        path_only: bool,
    },
    /// Check the store against the SHACL shapes; writes nothing
    #[command(before_help = examples::VALIDATE)]
    Validate {
        /// Maximum number of results
        #[arg(long, default_value_t = 50, allow_hyphen_values = true, value_parser = parse_limit)]
        limit: usize,
        /// Results to skip
        #[arg(long, default_value_t = 0, allow_hyphen_values = true)]
        offset: usize,
    },
    /// Install the agent skill for Claude Code (and, with --agents, Codex and opencode)
    #[command(subcommand)]
    #[command(before_help = examples::SKILL)]
    Skill(SkillCommand),
    /// Print the help of hali or of a command; `hali help agents` prints the agent usage guide
    Help {
        #[command(subcommand)]
        topic: Option<HelpTopic>,
    },
    /// Print the man page or shell completions
    #[command(hide = true, subcommand_required = true, arg_required_else_help = true)]
    #[command(subcommand)]
    Generate(generate::Generate),
}

#[derive(Subcommand)]
enum SkillCommand {
    /// Write the skill (SKILL.md and references/usage.md) to ~/.claude/skills/hali/
    #[command(before_help = examples::SKILL_INSTALL)]
    Install {
        /// Also write it to ~/.agents/skills/hali/ (Codex; opencode reads both)
        #[arg(long, conflicts_with = "print")]
        agents: bool,
        /// Print SKILL.md to stdout instead, and write nothing
        #[arg(long)]
        print: bool,
    },
}

/// What `hali help` prints: the agent usage guide, or the help of the command named.
#[derive(Subcommand)]
enum HelpTopic {
    /// Print the agent usage guide (docs/agent-usage.md)
    Agents {
        /// Print only the block for another repository's AGENTS.md or CLAUDE.md
        #[arg(long)]
        snippet: bool,
    },
    /// A command path: its help, as `hali <command>… --help` prints it
    #[command(external_subcommand)]
    Command(Vec<OsString>),
}

/// Field names in record order; a newtype so clap reads it as one value, not a list.
#[derive(Clone)]
struct FieldList(Vec<String>);

#[derive(Clone, Copy, clap::ValueEnum)]
enum SortArg {
    Modified,
    Added,
    Title,
}

#[derive(Subcommand)]
enum ConceptCommand {
    /// Add a Concept
    #[command(before_help = examples::CONCEPT_ADD)]
    Add {
        /// Its preferred label
        #[arg(value_parser = parse_label)]
        label: String,
        /// A broader Concept (a slug or a label; repeatable)
        #[arg(long, value_name = "CONCEPT")]
        broader: Vec<String>,
        /// An alternative label (repeatable)
        #[arg(long, value_name = "LABEL", value_parser = parse_label)]
        alt: Vec<String>,
    },
    /// Show a Concept with its narrower Concepts and the number of Resources tagged with it
    #[command(before_help = examples::CONCEPT_SHOW)]
    Show {
        /// A slug or a label
        #[arg(value_name = "CONCEPT")]
        reference: String,
    },
    /// Rename a Concept: the old preferred label becomes an alternative label
    #[command(before_help = examples::CONCEPT_RENAME)]
    Rename {
        /// A slug or a label
        #[arg(value_name = "CONCEPT")]
        reference: String,
        /// The new preferred label
        #[arg(value_parser = parse_label)]
        label: String,
    },
    /// Edit a Concept's alternative labels and broader Concepts
    #[command(group(
        clap::ArgGroup::new("change")
            .required(true)
            .multiple(true)
            .args(["add_alt", "remove_alt", "add_broader", "remove_broader"])
    ))]
    #[command(before_help = examples::CONCEPT_EDIT)]
    Edit {
        /// A slug or a label
        #[arg(value_name = "CONCEPT")]
        reference: String,
        /// Add this alternative label (repeatable)
        #[arg(long = "add-alt", value_name = "LABEL", value_parser = parse_label)]
        add_alt: Vec<String>,
        /// Remove this alternative label (repeatable)
        #[arg(long = "remove-alt", value_name = "LABEL", value_parser = parse_label)]
        remove_alt: Vec<String>,
        /// Add a broader Concept (a slug or a label; repeatable)
        #[arg(long = "add-broader", value_name = "CONCEPT")]
        add_broader: Vec<String>,
        /// Remove a broader Concept (a slug or a label; repeatable)
        #[arg(long = "remove-broader", value_name = "CONCEPT")]
        remove_broader: Vec<String>,
    },
    /// Remove a Concept that nothing is tagged with and no other Concept is under
    #[command(before_help = examples::CONCEPT_REMOVE)]
    Remove {
        /// A slug or a label
        #[arg(value_name = "CONCEPT")]
        reference: String,
    },
    /// List Concepts, sorted by label
    #[command(before_help = examples::CONCEPT_LIST)]
    List {
        /// Maximum number of results
        #[arg(long, default_value_t = 50, allow_hyphen_values = true, value_parser = parse_limit)]
        limit: usize,
        /// Results to skip
        #[arg(long, default_value_t = 0, allow_hyphen_values = true)]
        offset: usize,
    },
}

#[derive(Subcommand)]
enum TypeCommand {
    /// Add a Type
    #[command(before_help = examples::TYPE_ADD)]
    Add {
        /// Its name: the IRI local name and the label
        #[arg(value_parser = parse_type_name)]
        name: String,
        /// The parent Type (a name or a label; default: hali:Resource)
        #[arg(long, value_name = "TYPE")]
        parent: Option<String>,
    },
    /// List Types, sorted by label
    #[command(before_help = examples::TYPE_LIST)]
    List {
        /// Maximum number of results
        #[arg(long, default_value_t = 50, allow_hyphen_values = true, value_parser = parse_limit)]
        limit: usize,
        /// Results to skip
        #[arg(long, default_value_t = 0, allow_hyphen_values = true)]
        offset: usize,
    },
    /// Remove a Type that no Resource has and no other Type is under
    #[command(before_help = examples::TYPE_REMOVE)]
    Remove {
        /// A name or a label
        #[arg(value_name = "TYPE")]
        reference: String,
    },
}

#[derive(Subcommand)]
enum RelationCommand {
    /// Add a relation kind under a standard relation
    #[command(before_help = examples::RELATION_ADD)]
    Add {
        /// Its name: the IRI local name and the label
        #[arg(value_parser = parse_relation_name)]
        name: String,
        /// The standard relation it is a sub-property of
        #[arg(long, value_name = "RELATION", required = true)]
        parent: String,
    },
    /// List the relation kinds, sorted by label
    #[command(before_help = examples::RELATION_LIST)]
    List {
        /// Maximum number of results
        #[arg(long, default_value_t = 50, allow_hyphen_values = true, value_parser = parse_limit)]
        limit: usize,
        /// Results to skip
        #[arg(long, default_value_t = 0, allow_hyphen_values = true)]
        offset: usize,
    },
    /// Remove a relation kind that no relation uses and no other kind is under
    #[command(before_help = examples::RELATION_REMOVE)]
    Remove {
        /// A relation kind
        #[arg(value_name = "RELATION")]
        reference: String,
    },
}

/// Rejects bad relation kind names at parse time, so they are usage errors in clap's format.
fn parse_relation_name(name: &str) -> Result<String, String> {
    relation::check_name(name)
        .map(|()| name.to_string())
        .map_err(|e| e.message)
}

/// Rejects bad Type names at parse time, so they are usage errors in clap's format.
fn parse_type_name(name: &str) -> Result<String, String> {
    core::types::check_name(name)
        .map(|()| name.to_string())
        .map_err(|e| e.message)
}

/// Rejects bad labels at parse time, so they are usage errors in clap's format.
fn parse_label(label: &str) -> Result<String, String> {
    core::normalise_label(label).map_err(|e| e.message)
}

/// Rejects bad titles at parse time, so they are usage errors in clap's format.
fn parse_title(title: &str) -> Result<String, String> {
    resource::normalise_title(title).map_err(|e| e.message)
}

/// Rejects bad media type patterns at parse time, so they are usage errors in clap's format.
fn parse_media_pattern(pattern: &str) -> Result<resource::MediaPattern, String> {
    resource::parse_media_pattern(pattern).map_err(|e| e.message)
}

/// Rejects bad `--max-size` values at parse time, so they are usage errors in clap's format.
fn parse_max_size(size: &str) -> Result<u64, String> {
    core::parse_size(size).ok_or_else(|| {
        "use a whole number of bytes, optionally with B, KiB, MiB, GiB or TiB (such as 512MiB), up to 16 EiB".to_string()
    })
}

/// Rejects bad `--fields` lists at parse time, so they are usage errors in clap's format.
fn parse_fields(list: &str) -> Result<FieldList, String> {
    resource::parse_fields(list)
        .map(FieldList)
        .map_err(|e| e.message)
}

/// A limit below 1 would page forever (`next_offset` would never advance).
fn parse_limit(limit: &str) -> Result<usize, String> {
    match limit.parse::<usize>() {
        Ok(0) => Err("the limit must be at least 1".to_string()),
        Ok(n) => Ok(n),
        Err(e) => Err(e.to_string()),
    }
}

/// Makes outside text safe to print: control, separator, bidi and invisible format characters
/// become a visible `\u{..}` escape, so a hand-edited store or a hostile argument cannot drive
/// the terminal or forge rows (spec §9.3). ZWNJ and ZWJ are kept: scripts need them.
fn printable(text: &str) -> String {
    escape_where(text, escaped)
}

/// Like `printable`, but keeps line feeds: for text clap lays out itself.
fn printable_lines(text: &str) -> String {
    escape_where(text, |c| escaped(c) && c != '\n')
}

/// Whether spec §9.3 escapes `c`: the one place the list is written.
fn escaped(c: char) -> bool {
    c.is_control() // C0 (TAB, LF, CR), DEL, C1 (U+0085)
        || matches!(c,
            '\u{2028}' | '\u{2029}' // line and paragraph separators
            | '\u{061C}' | '\u{200E}' | '\u{200F}' // bidi marks
            | '\u{202A}'..='\u{202E}' | '\u{2066}'..='\u{2069}' // bidi embeddings, isolates
            | '\u{00AD}' | '\u{180E}' | '\u{200B}' // invisible format characters
            | '\u{2060}'..='\u{2064}' | '\u{206A}'..='\u{206F}'
            | '\u{FEFF}' | '\u{FFF9}'..='\u{FFFB}'
            | '\u{E0000}'..='\u{E007F}') // tag characters
}

fn escape_where(text: &str, unsafe_char: impl Fn(char) -> bool) -> String {
    use std::fmt::Write;
    let mut out = String::with_capacity(text.len());
    for c in text.chars() {
        if unsafe_char(c) {
            write!(out, "\\u{{{:x}}}", u32::from(c)).expect("writing to a String");
        } else {
            out.push(c);
        }
    }
    out
}

/// An IRI (bare or in N-Triples form) as a prefixed name from the fixed prefix table, when its
/// local part is a plain name; anything else is returned as given.
fn compact(term: &str) -> String {
    let iri = term
        .strip_prefix('<')
        .and_then(|t| t.strip_suffix('>'))
        .unwrap_or(term);
    for (name, ns) in ontology::PREFIXES {
        if let Some(local) = iri.strip_prefix(ns) {
            let plain = !local.is_empty()
                && local
                    .chars()
                    .all(|c| c.is_alphanumeric() || matches!(c, '-' | '_'));
            if plain {
                return format!("{name}:{local}");
            }
        }
    }
    term.to_string()
}

fn env(key: &str) -> Option<String> {
    std::env::var(key).ok()
}

/// The `--agent` value parser: trimmed, non-empty, no control characters (spec §9.6).
fn agent_flag(value: &str) -> Result<String, String> {
    core::config::check_agent_flag(value)
}

/// The clap command tree, for tests that enumerate every subcommand.
pub fn command() -> clap::Command {
    Cli::command().styles(clap::builder::Styles::plain())
}

/// A clap usage error as text-mode stderr: clap's layout without colour, every argument it
/// repeats (and the rest of its text) escaped per spec §9.3, line breaks of its own kept.
pub fn usage_text(mut err: clap::Error) -> String {
    use clap::error::{ContextKind, ContextValue};
    let escaped_values: Vec<(ContextKind, ContextValue)> = err
        .context()
        .filter(|(kind, _)| *kind != ContextKind::Usage)
        .map(|(kind, value)| {
            let value = match value {
                ContextValue::String(v) => ContextValue::String(printable(v)),
                ContextValue::Strings(v) => {
                    ContextValue::Strings(v.iter().map(|s| printable(s)).collect())
                }
                ContextValue::StyledStr(v) => {
                    ContextValue::String(printable(&v.ansi().to_string()))
                }
                // Stays StyledStrs: the formatter only renders Suggested (the `tip:` line) in
                // that form.
                ContextValue::StyledStrs(v) => ContextValue::StyledStrs(
                    v.iter()
                        .map(|s| clap::builder::StyledStr::from(printable(&s.ansi().to_string())))
                        .collect(),
                ),
                other => other.clone(),
            };
            (kind, value)
        })
        .collect();
    for (kind, value) in escaped_values {
        err.insert(kind, value);
    }
    printable_lines(&err.render().ansi().to_string())
}

/// Parses argv. Help and version output is clap's own; a usage error is rendered through
/// `usage_text`, so argv never reaches the terminal raw. `Err` carries the exit code.
fn parse() -> Result<Cli, ExitCode> {
    use clap::FromArgMatches;
    use clap::error::ErrorKind;
    let first = match Cli::try_parse() {
        Ok(cli) => return Ok(cli),
        Err(err) => err,
    };
    if matches!(
        first.kind(),
        ErrorKind::DisplayHelp
            | ErrorKind::DisplayVersion
            | ErrorKind::DisplayHelpOnMissingArgumentOrSubcommand
    ) {
        let _ = first.print();
        return Err(ExitCode::from(u8::try_from(first.exit_code()).unwrap_or(2)));
    }
    let err = match command()
        .try_get_matches()
        .and_then(|mut m| Cli::from_arg_matches_mut(&mut m))
    {
        Err(plain) => plain,
        Ok(_) => first,
    };
    Err(usage(err))
}

fn usage(err: clap::Error) -> ExitCode {
    let _ = std::io::stderr().write_all(usage_text(err).as_bytes());
    ExitCode::from(2)
}

pub fn run() -> ExitCode {
    let cli = match parse() {
        Ok(cli) => cli,
        Err(code) => return code,
    };
    if let Command::Schema { name } = &cli.command {
        return show_schema(&cli, name);
    }
    if let Command::Generate(what) = &cli.command {
        return generate::run(what);
    }
    if let Command::Help { topic } = &cli.command {
        return help(topic.as_ref());
    }
    let (clock, ids) = match injected() {
        Ok(injected) => injected,
        Err(message) => {
            eprintln!("error: {message}");
            return ExitCode::from(3);
        }
    };
    let mut warnings = String::new();
    match execute(&cli, clock, ids, &mut warnings) {
        Ok(()) => {
            print_warnings(&warnings);
            ExitCode::SUCCESS
        }
        Err(err) => {
            report(&err, cli.json);
            ExitCode::from(err.exit_code())
        }
    }
}

/// `hali help [agents [--snippet] | <command>…]`: reads no identity, config, store or state and
/// writes only to stdout (stderr for a usage error). A closed stdout exits 1, silently.
fn help(topic: Option<&HelpTopic>) -> ExitCode {
    let words: &[OsString] = match topic {
        Some(HelpTopic::Agents { snippet }) => {
            let text = if *snippet {
                format!("{}\n", core::guide::snippet())
            } else {
                core::guide::text().to_string()
            };
            let mut stdout = std::io::stdout().lock();
            return match stdout
                .write_all(text.as_bytes())
                .and_then(|()| stdout.flush())
            {
                Ok(()) => ExitCode::SUCCESS,
                Err(_) => ExitCode::from(1),
            };
        }
        Some(HelpTopic::Command(words)) => words,
        None => &[],
    };
    // The help of `hali <words>…` is what `hali <words>… --help` prints; words after a `--`
    // are not command names.
    let argv: Vec<OsString> = std::iter::once(OsString::from("hali"))
        .chain(words.iter().take_while(|w| *w != "--").cloned())
        .chain(std::iter::once(OsString::from("--help")))
        .collect();
    match Cli::command().try_get_matches_from(&argv) {
        Err(err) if err.kind() == clap::error::ErrorKind::DisplayHelp => {
            let _ = err.print();
            ExitCode::SUCCESS
        }
        _ => match command().try_get_matches_from(&argv) {
            Err(plain) => usage(plain),
            Ok(_) => usage(command().error(
                clap::error::ErrorKind::InvalidSubcommand,
                "help takes command names only",
            )),
        },
    }
}

/// `hali schema`: reads no config or store. An unknown name is a clap usage error.
fn show_schema(cli: &Cli, words: &[String]) -> ExitCode {
    if words.is_empty() {
        if cli.json {
            print_json(&SchemaList {
                schema_version: SCHEMA_VERSION,
                schemas: schema::names(),
            });
        } else {
            for name in schema::names() {
                println!("{name}");
            }
        }
        return ExitCode::SUCCESS;
    }
    match schema::get(&words.join(" ")) {
        Some(doc) => {
            print_json(&doc);
            ExitCode::SUCCESS
        }
        None => usage(command().error(
            clap::error::ErrorKind::InvalidValue,
            format!(
                "unknown schema `{}`; valid names: {}",
                printable(&words.join(" ")),
                schema::names().join(", ")
            ),
        )),
    }
}

/// A warning never fails a command, so a stderr that cannot be written is ignored.
fn print_warnings(warnings: &str) {
    let _ = std::io::stderr().write_all(warnings.as_bytes());
}

/// Runs `cli`. Text mode prints the config warnings before the command runs; under `--json` they
/// are left in `deferred`, for the caller to print if the command succeeds.
fn execute(
    cli: &Cli,
    clock: Box<dyn Clock>,
    ids: Box<dyn IdGen>,
    deferred: &mut String,
) -> Result<(), Error> {
    // Checked on every command but `schema`, before the store is read.
    let agent = core::config::agent_name(
        cli.agent.as_deref(),
        std::env::var_os("HALI_AGENT").as_deref(),
    )?;
    // `skill install` reads no config, store or state.
    if let Command::Skill(SkillCommand::Install { agents, print }) = &cli.command {
        return skill_install(cli, *agents, *print);
    }
    if let Command::Scan { .. } = &cli.command {
        scan_usage(&cli.command)?;
    }
    let config_path = paths::config_file(env).ok();
    let config = match &config_path {
        Some(path) => match storage::read_text(path) {
            Ok(Some(text)) => core::config::parse(&text, path)?,
            Ok(None) => core::config::Config::default(),
            Err(_) => return Err(Error::config_invalid(path, "cannot read it")),
        },
        None => core::config::Config::default(),
    };
    // An invalid config reports only `CONFIG_INVALID`, so scan's excludes are checked before
    // any warning.
    if let Command::Scan {
        list: false,
        forget_root: None,
        ..
    } = &cli.command
    {
        check_scan_excludes(&config, config_path.as_deref())?;
    }
    if let Some(path) = &config_path {
        let warnings = config_warnings(path, &config.unknown_keys);
        if cli.json {
            *deferred = warnings;
        } else {
            print_warnings(&warnings);
        }
    }
    let ctx = Context::new(&config.language, clock, ids)
        .with_open(config.open.clone())
        .with_agent(agent);
    if let Command::Scan { .. } = &cli.command {
        return scan(cli, &ctx, &config);
    }
    if let Command::Relink { .. } = &cli.command {
        return relink(cli, &ctx, &config);
    }
    if let Command::Query { query } = &cli.command {
        return run_query(cli, query);
    }
    // Usage errors come before the store is read.
    if let Command::Concept(ConceptCommand::Edit {
        add_alt,
        remove_alt,
        ..
    }) = &cli.command
    {
        concept::check_alt_lists(add_alt, remove_alt)?;
    }
    if let Command::Add { paths, title, .. } = &cli.command
        && title.is_some()
        && paths.len() > 1
    {
        return Err(Error::usage("--title takes exactly one path"));
    }
    if let Command::Add { paths, .. } = &cli.command {
        refuse_own_files("add", paths)?;
    }
    // `new`: the title, then files.dir, before the store is read.
    let files_dir = match &cli.command {
        Command::New { title, .. } => {
            resource::normalise_title(title)?;
            Some(new_files_dir(&config)?)
        }
        _ => None,
    };
    let dir = paths::data_dir(env).map_err(|_| Error::store_io(None))?;
    let writer = open_writer(cli, &dir)?;
    let mut store = load_store(writer.as_ref(), &dir)?;

    match &cli.command {
        Command::Add {
            paths,
            title,
            types,
            tags,
            new,
        } => {
            resource::check_add_refs(&ctx, &store, types, tags)?;
            let files = inspect_all(paths)?;
            if !new {
                resource::check_moves(&store, &files, |p| storage::stat(Path::new(p)))?;
            }
            let user = core::config::user_name(&config, env);
            let mut added = resource::add_all(
                &ctx,
                &mut store,
                &files,
                title.as_deref(),
                types,
                tags,
                &user,
            )?;
            for record in added
                .value
                .added
                .iter_mut()
                .chain(&mut added.value.existing)
            {
                observe(record);
            }
            let output = AddedOutput {
                schema_version: SCHEMA_VERSION,
                all: &added.value,
            };
            let verb = if cli.dry_run { "would add" } else { "added" };
            let text = || {
                for r in &added.value.added {
                    println!("{verb} resource {}", describe_record(r));
                }
                for r in &added.value.existing {
                    println!("existing resource {}", describe_record(r));
                }
            };
            mutated(
                cli,
                writer.as_ref(),
                &store,
                storage::File::Resources,
                output,
                &added.changes,
                text,
                None,
            )?;
        }
        Command::New {
            title,
            types,
            tags,
            path_only,
        } => {
            let files_dir = files_dir.expect("files.dir is resolved for new");
            let new = resource::NewFile {
                title: title.clone(),
                types: types.clone(),
                tags: tags.clone(),
                dir_real: files_dir.clone(),
                user_name: core::config::user_name(&config, env),
            };
            let created = resource::new_resource(&ctx, &mut store, &new, |p| {
                storage::exists_at(Path::new(p))
            })?;
            if !cli.dry_run {
                let file = create_new_file(&config, &files_dir, &created.value)?;
                let saved = writer
                    .as_ref()
                    .expect("a real run of a mutating command holds the writer")
                    .save(&store, storage::File::Resources);
                if let Err(err) = saved {
                    storage::remove_created(&file);
                    return Err(err.into());
                }
            }
            let record = &created.value.record;
            let output = ResourceOutput {
                schema_version: SCHEMA_VERSION,
                resource: record,
            };
            if *path_only {
                println!("{}", printable(&created.value.path));
            } else if cli.json && cli.dry_run {
                print_json(&DryRunOutput {
                    payload: output,
                    dry_run: true,
                    changes: &created.changes,
                });
            } else if cli.json {
                print_json(&output);
            } else {
                let verb = if cli.dry_run {
                    "would create"
                } else {
                    "created"
                };
                println!("{verb} resource {}", describe_record(record));
                if cli.dry_run {
                    print_changes(&created.changes);
                }
            }
        }
        Command::Edit {
            reference,
            title,
            add_types,
            remove_types,
            add_tags,
            remove_tags,
        } => {
            let id = resource::resolve_ref(&store, reference, paths::ref_path)?;
            let edit = resource::Edit {
                title: title.clone(),
                add_types: add_types.clone(),
                remove_types: remove_types.clone(),
                add_tags: add_tags.clone(),
                remove_tags: remove_tags.clone(),
            };
            let mut edited = resource::edit(&ctx, &mut store, &id, &edit)?;
            observe(&mut edited.value);
            let output = ResourceOutput {
                schema_version: SCHEMA_VERSION,
                resource: &edited.value,
            };
            let record = &edited.value;
            let text = || {
                let verb = match (cli.dry_run, edited.changes.is_empty()) {
                    (_, true) => "unchanged",
                    (true, false) => "would edit",
                    (false, false) => "edited",
                };
                println!(
                    "{verb} resource {} \"{}\"",
                    printable(&record.id),
                    printable(&record.title)
                );
            };
            mutated(
                cli,
                writer.as_ref(),
                &store,
                storage::File::Resources,
                output,
                &edited.changes,
                text,
                None,
            )?;
        }
        Command::Forget { reference, force } => {
            let id = resource::resolve_ref(&store, reference, paths::ref_path)?;
            let mut forgotten = resource::forget(&ctx, &mut store, &id, *force)?;
            observe(&mut forgotten.value);
            let output = ResourceOutput {
                schema_version: SCHEMA_VERSION,
                resource: &forgotten.value,
            };
            let record = &forgotten.value;
            let text = || {
                let verb = if cli.dry_run {
                    "would forget"
                } else {
                    "forgot"
                };
                println!("{verb} resource {}", describe_record(record));
            };
            let confirmation = Confirmation {
                command: "forget",
                question: format!("forget resource {}", describe_record(record)),
                retry: format!(
                    "hali forget {}{} --yes",
                    core::shell_quote(&record.id),
                    if *force { " --force" } else { "" }
                ),
            };
            mutated(
                cli,
                writer.as_ref(),
                &store,
                storage::File::Resources,
                output,
                &forgotten.changes,
                text,
                Some(&confirmation),
            )?;
        }
        Command::Refresh { refs, all } => {
            let target = if *all {
                resource::Target::All
            } else {
                let mut ids = Vec::new();
                for r in refs {
                    ids.push(resource::resolve_ref(&store, r, paths::ref_path)?);
                }
                resource::Target::Ids(ids)
            };
            let mut done = resource::refresh(
                &ctx,
                &mut store,
                &target,
                |p| storage::stat(Path::new(p)),
                |p| match storage::inspect(Path::new(p)) {
                    Ok(found) => Ok(resource::Seen::Hashed(resource::Hashed {
                        byte_size: found.byte_size,
                        modified: core::rfc3339(found.mtime),
                        sha256: found.sha256,
                    })),
                    Err(storage::InspectError::Missing | storage::InspectError::Directory) => {
                        Ok(resource::Seen::Missing)
                    }
                    // `inspect` has no limit, so it is never TooLarge.
                    Err(storage::InspectError::Other | storage::InspectError::TooLarge) => {
                        Err(Error::not_a_regular_file(p, "other"))
                    }
                    Err(storage::InspectError::Unreadable) => Err(Error::file_unreadable(p)),
                },
            )?;
            for record in done
                .value
                .refreshed
                .iter_mut()
                .chain(&mut done.value.missing)
            {
                observe(record);
            }
            let output = RefreshedOutput {
                schema_version: SCHEMA_VERSION,
                done: &done.value,
            };
            let verb = if cli.dry_run {
                "would refresh"
            } else {
                "refreshed"
            };
            let text = || {
                for r in &done.value.refreshed {
                    println!("{verb} resource {}", describe_record(r));
                }
                for r in &done.value.missing {
                    println!("missing resource {}", describe_record(r));
                }
                println!("unchanged {}", done.value.unchanged);
            };
            mutated(
                cli,
                writer.as_ref(),
                &store,
                storage::File::Resources,
                output,
                &done.changes,
                text,
                None,
            )?;
        }
        Command::Find {
            title,
            media_type,
            missing,
            stale,
            tags,
            exact,
            types,
            related_to,
            via,
            sort,
            limit,
            offset,
            fields,
            path_only,
        } => {
            let related_to = related_to
                .as_deref()
                .map(|r| resource::resolve_ref(&store, r, paths::ref_path))
                .transpose()?;
            let query = resource::Query {
                related_to,
                via: via.clone(),
                title: title.clone(),
                media_type: media_type.clone(),
                missing: *missing,
                stale: *stale,
                tags: tags.clone(),
                exact: *exact,
                types: types.clone(),
                sort: match sort {
                    SortArg::Modified => resource::Sort::Modified,
                    SortArg::Added => resource::Sort::Added,
                    SortArg::Title => resource::Sort::Title,
                },
                offset: *offset,
                limit: *limit,
            };
            let found = resource::find(&ctx, &store, &query, |p| storage::stat(Path::new(p)))?;
            if *path_only {
                for r in &found.results {
                    println!("{}", printable(&r.path));
                }
            } else if cli.json {
                let results: Vec<serde_json::Value> = found
                    .results
                    .iter()
                    .map(|r| match fields {
                        Some(FieldList(f)) => resource::narrow(r, f),
                        None => serde_json::to_value(r).expect("records serialize"),
                    })
                    .collect();
                print_json(&FindOutput {
                    schema_version: SCHEMA_VERSION,
                    results,
                    total: found.total,
                    truncated: found.truncated,
                    next_offset: found.next_offset,
                });
            } else {
                for r in &found.results {
                    let marker = if r.missing {
                        "\tmissing"
                    } else if r.stale {
                        "\tstale"
                    } else {
                        ""
                    };
                    println!(
                        "{}\t{}\t{}{marker}",
                        printable(&r.id),
                        printable(&r.title),
                        printable(&r.path)
                    );
                }
                if let Some(next) = found.next_offset {
                    eprintln!(
                        "note: showing {} of {}; next: --offset {next}",
                        found.results.len(),
                        found.total
                    );
                }
            }
        }
        Command::Show {
            reference,
            path_only,
        } => {
            let id = resource::resolve_ref(&store, reference, paths::ref_path)?;
            let mut shown = resource::show(&ctx, &store, &id)?;
            observe(&mut shown.record);
            for related in &mut shown.relations {
                observe(&mut related.resource);
            }
            if *path_only {
                println!("{}", printable(&shown.record.path));
            } else if cli.json {
                print_json(&ResourceOutput {
                    schema_version: SCHEMA_VERSION,
                    resource: &shown,
                });
            } else {
                print_shown(&shown);
            }
        }
        Command::Concept(ConceptCommand::Add {
            label,
            broader,
            alt,
        }) => {
            let added = concept::add(&ctx, &mut store, label, broader, alt)?;
            let concept = &added.value;
            let output = AddOutput {
                schema_version: SCHEMA_VERSION,
                concept,
            };
            if cli.dry_run {
                if cli.json {
                    print_json(&DryRunOutput {
                        payload: output,
                        dry_run: true,
                        changes: &added.changes,
                    });
                } else {
                    println!(
                        "would add concept {} \"{}\"",
                        printable(&concept.id),
                        printable(&concept.label)
                    );
                    print_changes(&added.changes);
                }
            } else {
                let writer = writer
                    .as_ref()
                    .expect("a real run of a mutating command holds the writer");
                writer.save(&store, storage::File::Vocabulary)?;
                if cli.json {
                    print_json(&output);
                } else {
                    println!(
                        "added concept {} \"{}\"",
                        printable(&concept.id),
                        printable(&concept.label)
                    );
                }
            }
        }
        Command::Concept(ConceptCommand::Show { reference }) => {
            let shown = concept::show(&ctx, &store, reference)?;
            if cli.json {
                print_json(&ShowConceptOutput {
                    schema_version: SCHEMA_VERSION,
                    concept: &shown,
                });
            } else {
                let lines = [
                    ("id", shown.id.clone()),
                    ("label", shown.label.clone()),
                    ("alt_labels", shown.alt_labels.join(", ")),
                    ("broader", shown.broader.join(", ")),
                    ("narrower", shown.narrower.join(", ")),
                    ("tagged", shown.tagged.to_string()),
                ];
                for (name, value) in lines {
                    println!("{name}\t{}", printable(&value));
                }
            }
        }
        Command::Concept(ConceptCommand::Rename { reference, label }) => {
            let renamed = concept::rename(&ctx, &mut store, reference, label)?;
            concept_mutated(
                cli,
                writer.as_ref(),
                &store,
                &renamed,
                ["renamed", "would rename"],
                None,
            )?;
        }
        Command::Concept(ConceptCommand::Edit {
            reference,
            add_alt,
            remove_alt,
            add_broader,
            remove_broader,
        }) => {
            let change = concept::ConceptEdit {
                add_alt: add_alt.clone(),
                remove_alt: remove_alt.clone(),
                add_broader: add_broader.clone(),
                remove_broader: remove_broader.clone(),
            };
            let edited = concept::edit(&ctx, &mut store, reference, &change)?;
            concept_mutated(
                cli,
                writer.as_ref(),
                &store,
                &edited,
                ["edited", "would edit"],
                None,
            )?;
        }
        Command::Concept(ConceptCommand::Remove { reference }) => {
            let removed = concept::remove(&ctx, &mut store, reference)?;
            let c = &removed.value;
            let confirmation = Confirmation {
                command: "concept remove",
                question: format!(
                    "remove concept {} \"{}\"",
                    printable(&c.id),
                    printable(&c.label)
                ),
                retry: remove_retry("concept remove", &c.id),
            };
            concept_mutated(
                cli,
                writer.as_ref(),
                &store,
                &removed,
                ["removed", "would remove"],
                Some(&confirmation),
            )?;
        }
        Command::Concept(ConceptCommand::List { limit, offset }) => {
            let page = concept::list(&ctx, &store, *offset, *limit);
            if cli.json {
                print_json(&ListOutput {
                    schema_version: SCHEMA_VERSION,
                    page: &page,
                });
            } else {
                for c in &page.results {
                    println!("{}\t{}", printable(&c.id), printable(&c.label));
                }
                if let Some(next) = page.next_offset {
                    eprintln!(
                        "note: showing {} of {}; next: --offset {next}",
                        page.results.len(),
                        page.total
                    );
                }
            }
        }
        Command::Type(TypeCommand::Add { name, parent }) => {
            let added = types::add(&ctx, &mut store, name, parent.as_deref())?;
            type_mutated(
                cli,
                writer.as_ref(),
                &store,
                &added,
                ["added", "would add"],
                None,
            )?;
        }
        Command::Type(TypeCommand::List { limit, offset }) => {
            let page = types::list(&ctx, &store, *offset, *limit);
            if cli.json {
                print_json(&TypeListOutput {
                    schema_version: SCHEMA_VERSION,
                    page: &page,
                });
            } else {
                for t in &page.results {
                    println!(
                        "{}\t{}\t{}",
                        printable(&t.id),
                        printable(&t.label),
                        printable(&t.parents.join(", "))
                    );
                }
                if let Some(next) = page.next_offset {
                    eprintln!(
                        "note: showing {} of {}; next: --offset {next}",
                        page.results.len(),
                        page.total
                    );
                }
            }
        }
        Command::Type(TypeCommand::Remove { reference }) => {
            let removed = types::remove(&ctx, &mut store, reference)?;
            let t = &removed.value;
            let confirmation = Confirmation {
                command: "type remove",
                question: format!(
                    "remove type {} \"{}\"",
                    printable(&t.id),
                    printable(&t.label)
                ),
                retry: remove_retry("type remove", &t.id),
            };
            type_mutated(
                cli,
                writer.as_ref(),
                &store,
                &removed,
                ["removed", "would remove"],
                Some(&confirmation),
            )?;
        }
        Command::Relate { from, relation, to } | Command::Unrelate { from, relation, to } => {
            let relate = matches!(cli.command, Command::Relate { .. });
            // The arguments resolve in order: A, the relation, then B.
            let a = resource::resolve_ref(&store, from, paths::ref_path)?;
            relation::resolve(&ctx, &store, relation)?;
            let b = if relate {
                resource::resolve_ref(&store, to, paths::ref_path)?
            } else {
                resource::resolve_ref_or_uuid(&store, to, paths::ref_path)?
            };
            let done = if relate {
                relation::relate(&ctx, &mut store, &a, relation, &b)?
            } else {
                relation::unrelate(&ctx, &mut store, &a, relation, &b)?
            };
            let link = &done.value;
            let output = RelateOutput {
                schema_version: SCHEMA_VERSION,
                relation: link,
            };
            let [past, would] = if relate {
                ["related", "would relate"]
            } else {
                ["unrelated", "would unrelate"]
            };
            let text = || {
                let verb = match (cli.dry_run, done.changes.is_empty()) {
                    (_, true) => "unchanged",
                    (true, false) => would,
                    (false, false) => past,
                };
                println!(
                    "{verb} {} {} {}",
                    printable(&link.from),
                    printable(&link.relation),
                    printable(&link.to)
                );
            };
            mutated(
                cli,
                writer.as_ref(),
                &store,
                storage::File::Resources,
                output,
                &done.changes,
                text,
                None,
            )?;
        }
        Command::Relation(RelationCommand::Add { name, parent }) => {
            let added = relation::add(&ctx, &mut store, name, parent)?;
            relation_mutated(
                cli,
                writer.as_ref(),
                &store,
                &added,
                ["added", "would add"],
                None,
            )?;
        }
        Command::Relation(RelationCommand::List { limit, offset }) => {
            let page = relation::list(&ctx, &store, *offset, *limit);
            if cli.json {
                print_json(&RelationListOutput {
                    schema_version: SCHEMA_VERSION,
                    page: &page,
                });
            } else {
                for k in &page.results {
                    println!(
                        "{}\t{}\t{}",
                        printable(&k.id),
                        printable(&k.label),
                        printable(&k.parents.join(", "))
                    );
                }
                if let Some(next) = page.next_offset {
                    eprintln!(
                        "note: showing {} of {}; next: --offset {next}",
                        page.results.len(),
                        page.total
                    );
                }
            }
        }
        Command::Relation(RelationCommand::Remove { reference }) => {
            let removed = relation::remove(&ctx, &mut store, reference)?;
            let k = &removed.value;
            let confirmation = Confirmation {
                command: "relation remove",
                question: format!(
                    "remove relation {} \"{}\"",
                    printable(&k.id),
                    printable(&k.label)
                ),
                retry: remove_retry("relation remove", &k.id),
            };
            relation_mutated(
                cli,
                writer.as_ref(),
                &store,
                &removed,
                ["removed", "would remove"],
                Some(&confirmation),
            )?;
        }
        Command::Schema { .. } | Command::Generate(_) | Command::Help { .. } => {
            unreachable!("handled before the store is loaded")
        }
        Command::Scan { .. }
        | Command::Relink { .. }
        | Command::Query { .. }
        | Command::Skill(_) => {
            unreachable!("handled before the store is loaded")
        }
        Command::Describe { brief } => {
            let described = describe::describe(&ctx, &store, &dir.to_string_lossy(), *brief);
            // Only the ~/.claude location is reported; without HOME the skill is not installed.
            let installed = paths::skill_dirs(env)
                .ok()
                .and_then(|(claude, _)| storage::skill::read_installed(&claude.join("SKILL.md")));
            let skill = core::skill::state(installed.as_deref());
            if cli.json {
                print_json(&DescribeOutput {
                    schema_version: SCHEMA_VERSION,
                    description: &described,
                    skill: &skill,
                });
            } else {
                let c = &described.counts;
                let lines = [
                    ("core_version", described.core_version.clone()),
                    ("store", described.store.clone()),
                    ("resources", c.resources.to_string()),
                    ("concepts", c.concepts.to_string()),
                    ("types", c.types.to_string()),
                    ("relation_kinds", c.relation_kinds.to_string()),
                    ("relations", c.relations.to_string()),
                    (
                        "skill_installed",
                        skill.installed.clone().unwrap_or_else(|| "-".to_string()),
                    ),
                    ("skill_binary", skill.binary.clone()),
                    ("skill_stale", skill.stale.to_string()),
                ];
                for (name, value) in lines {
                    println!("{name}\t{}", printable(&value));
                }
                for c in described.concepts.iter().flatten() {
                    println!("concept\t{}\t{}", printable(&c.id), printable(&c.label));
                }
                for t in described.types.iter().flatten() {
                    println!(
                        "type\t{}\t{}\t{}",
                        printable(&t.id),
                        printable(&t.label),
                        printable(&t.parents.join(", "))
                    );
                }
                for k in described.relation_kinds.iter().flatten() {
                    println!(
                        "relation_kind\t{}\t{}\t{}",
                        printable(&k.id),
                        printable(&k.label),
                        printable(&k.parents.join(", "))
                    );
                }
            }
        }
        Command::Validate { limit, offset } => {
            let report = validate::validate(&store, *offset, *limit)?;
            if cli.json {
                print_json(&ValidateOutput {
                    schema_version: SCHEMA_VERSION,
                    report: &report,
                });
            } else if report.conforms {
                println!("the store conforms to the SHACL shapes");
            } else {
                let dash = || "-".to_string();
                for v in &report.results {
                    println!(
                        "{}\t{}\t{}\t{}",
                        printable(&compact(&v.focus_node)),
                        printable(&v.shape.as_deref().map_or_else(dash, compact)),
                        printable(&v.value.as_deref().map_or_else(dash, compact)),
                        printable(&v.message)
                    );
                }
                if let Some(next) = report.next_offset {
                    eprintln!(
                        "note: showing {} of {}; next: --offset {next}",
                        report.results.len(),
                        report.total
                    );
                }
            }
            if let Some(err) = report.error() {
                return Err(err);
            }
        }
    }
    Ok(())
}

/// Whether a real run of `command` writes the store, so takes the exclusive lock before it
/// loads (spec §3.3). Only called for commands that load the store.
fn writes_store(command: &Command) -> bool {
    // A positive list: a new command is a reader until it is added here.
    matches!(
        command,
        Command::Add { .. }
            | Command::New { .. }
            | Command::Edit { .. }
            | Command::Forget { .. }
            | Command::Refresh { .. }
            | Command::Relate { .. }
            | Command::Unrelate { .. }
            | Command::Relink { .. }
            | Command::Scan { .. }
            | Command::Concept(
                ConceptCommand::Add { .. }
                    | ConceptCommand::Rename { .. }
                    | ConceptCommand::Edit { .. }
                    | ConceptCommand::Remove { .. },
            )
            | Command::Type(TypeCommand::Add { .. } | TypeCommand::Remove { .. })
            | Command::Relation(RelationCommand::Add { .. } | RelationCommand::Remove { .. })
    )
}

/// The writer of a real run of a mutating command, holding the exclusive store lock until the
/// process ends; `None` for a reader or a dry run. A test-hooks build steers its publish with
/// `HALI_TEST_PUBLISH_STALL` (spec §14.2).
fn open_writer(cli: &Cli, dir: &Path) -> Result<Option<storage::Writer>, Error> {
    if cli.dry_run || !writes_store(&cli.command) {
        return Ok(None);
    }
    #[cfg_attr(not(feature = "test-hooks"), allow(unused_mut))]
    let mut writer = storage::Writer::open(dir)?;
    #[cfg(feature = "test-hooks")]
    if let Some(marker) = env("HALI_TEST_PUBLISH_STALL") {
        writer.stall_publish(marker.into());
    }
    Ok(Some(writer))
}

/// Loads the store: under the writer's exclusive lock, else under a shared one.
fn load_store(writer: Option<&storage::Writer>, dir: &Path) -> Result<storage::Store, Error> {
    Ok(match writer {
        Some(writer) => writer.load()?,
        None => storage::load(dir)?,
    })
}

/// Resolves, checks and inspects each path argument in order, stopping at the first error. A
/// real path given twice is inspected once.
fn inspect_all(args: &[OsString]) -> Result<Vec<FileFacts>, Error> {
    let mut files: Vec<FileFacts> = Vec::new();
    for arg in args {
        let real = paths::real_path(arg).map_err(|e| match e {
            paths::PathError::NonUtf8 { path } => Error::non_utf8_path(&path),
            paths::PathError::Missing { path } => Error::not_a_regular_file(&path, "missing"),
        })?;
        if files.iter().any(|f| f.path == real) {
            continue;
        }
        let found = storage::inspect(Path::new(&real)).map_err(|e| match e {
            storage::InspectError::Missing => Error::not_a_regular_file(&real, "missing"),
            storage::InspectError::Directory => Error::not_a_regular_file(&real, "directory"),
            // `inspect` has no limit, so it is never TooLarge.
            storage::InspectError::Other | storage::InspectError::TooLarge => {
                Error::not_a_regular_file(&real, "other")
            }
            storage::InspectError::Unreadable => Error::file_unreadable(&real),
        })?;
        files.push(file_facts(real, found));
    }
    Ok(files)
}

/// What hashing a file at its real path found, with its detected media type.
fn file_facts(real: String, found: storage::Inspected) -> FileFacts {
    let name = Path::new(&real)
        .file_name()
        .and_then(|n| n.to_str())
        .unwrap_or("");
    FileFacts {
        media_type: media_type::detect(name, &found.head),
        byte_size: found.byte_size,
        modified: core::rfc3339(found.mtime),
        sha256: found.sha256,
        path: real,
    }
}

/// The usage errors of `hali scan` (spec §9.1 **Scan:**), before the config, the state and the
/// store are read: `--list` and `--forget-root` stand alone, the scan flags need a root, and
/// `--force` needs `--prune`.
fn scan_usage(command: &Command) -> Result<(), Error> {
    let Command::Scan {
        root,
        list,
        forget_root,
        include_hidden,
        no_ignore,
        excludes,
        max_size,
        media_types,
        prune,
        force,
    } = command
    else {
        unreachable!("only called for scan");
    };
    let flags: Vec<&str> = [
        ("--include-hidden", *include_hidden),
        ("--no-ignore", *no_ignore),
        ("--exclude", !excludes.is_empty()),
        ("--max-size", max_size.is_some()),
        ("--media-type", !media_types.is_empty()),
    ]
    .into_iter()
    .filter_map(|(flag, given)| given.then_some(flag))
    .collect();
    let mut others: Vec<&str> = Vec::new();
    if root.is_some() {
        others.push("a root");
    }
    if *prune {
        others.push("--prune");
    }
    if *force {
        others.push("--force");
    }
    others.extend(&flags);
    if *list {
        if forget_root.is_some() {
            others.push("--forget-root");
        }
        if !others.is_empty() {
            return Err(Error::usage(&format!(
                "--list takes no other argument; it was given {}",
                others.join(", ")
            )));
        }
    } else if forget_root.is_some() {
        if !others.is_empty() {
            return Err(Error::usage(&format!(
                "--forget-root takes one root and no other argument; it was given {}",
                others.join(", ")
            )));
        }
    } else if root.is_none()
        && let Some(flag) = flags.first()
    {
        return Err(Error::usage(&format!(
            "{flag} needs a scan root; a bare scan uses the settings each root was remembered with"
        )));
    } else if *force && !*prune {
        return Err(Error::usage(
            "--force is for --prune; a scan without --prune forgets nothing",
        ));
    }
    Ok(())
}

/// A state dir I/O error is `STORE_IO`, with a fix that names the state dir.
fn state_io(err: storage::Error) -> Error {
    match err {
        storage::Error::Io { path } => Error::state_io(&path),
        other => other.into(),
    }
}

/// Why `root` (a real path) is never a scan or relink root: it is hali's real data dir or
/// state dir, or inside one. `None` when it is neither.
fn own_dir(root: &str, data: Option<&Path>, state: Option<&Path>) -> Option<&'static str> {
    if data.is_some_and(|d| Path::new(root).starts_with(d)) {
        Some("hali's data dir or inside it")
    } else if state.is_some_and(|s| Path::new(root).starts_with(s)) {
        Some("hali's state dir or inside it")
    } else {
        None
    }
}

/// A usage error for the first path argument of `command` whose real path is inside hali's data
/// dir or state dir: hali rewrites those files, so they are never Resources. An argument that
/// does not resolve is skipped here and reported where it is read.
fn refuse_own_files(command: &str, args: &[OsString]) -> Result<(), Error> {
    let data = paths::data_dir(env).ok().and_then(|d| paths::real_dir(&d));
    let state = paths::state_dir(env).ok().and_then(|d| paths::real_dir(&d));
    for arg in args {
        let Ok(real) = paths::real_path(arg) else {
            continue;
        };
        for (dir, name) in [(&data, "data dir"), (&state, "state dir")] {
            if dir
                .as_ref()
                .is_some_and(|d| Path::new(&real).starts_with(d))
            {
                return Err(Error::usage(&format!(
                    "{command} path {real} is inside hali's {name}"
                )));
            }
        }
    }
    Ok(())
}

/// The real path of files.dir for `hali new`, which may not exist yet; never hali's data dir or
/// state dir, or inside one.
fn new_files_dir(config: &core::config::Config) -> Result<String, Error> {
    use paths::FilesDirError;
    let data = paths::data_dir(env).ok();
    let state = paths::state_dir(env).ok();
    let own: Vec<&Path> = data
        .iter()
        .chain(state.iter())
        .map(|d| d.as_path())
        .collect();
    paths::new_files_dir(env, config.files_dir.as_deref(), &own).map_err(|e| match e {
        FilesDirError::Unresolved => Error::files_dir_unusable(None, "unresolved"),
        FilesDirError::Relative { path } => Error::files_dir_unusable(Some(&path), "relative"),
        FilesDirError::NonUtf8 { path } => Error::non_utf8_path(&path),
        FilesDirError::NotADirectory { path } => {
            Error::files_dir_unusable(Some(&path), "not_a_directory")
        }
        FilesDirError::OwnDir { path } => Error::files_dir_unusable(Some(&path), "own_dir"),
    })
}

/// Creates files.dir (`files_dir`, its real path) if needed, then the file `new` cataloged,
/// never over anything that is there.
fn create_new_file(
    config: &core::config::Config,
    files_dir: &str,
    created: &resource::Created,
) -> Result<storage::CreatedFile, Error> {
    let unusable = || Error::files_dir_unusable(Some(files_dir), "cannot_create");
    storage::create_dirs(Path::new(files_dir)).map_err(|_| unusable())?;
    // Now that it exists, it must still resolve to the real path the name was chosen in.
    if new_files_dir(config)? != files_dir {
        return Err(unusable());
    }
    storage::create_new(
        Path::new(&created.path),
        created.content.as_bytes(),
        created.mtime,
    )
    .map_err(|_| unusable())
}

/// The state dir (spec §4), and the remembered Scan roots in it: none when the file is missing.
fn remembered_roots() -> Result<(std::path::PathBuf, Vec<core::roots::RootEntry>), Error> {
    let state = paths::state_dir(env).map_err(|_| Error::state_dir_unresolved())?;
    let roots = match storage::state::read_roots(&state).map_err(state_io)? {
        None => Vec::new(),
        Some(text) => core::roots::parse(&text)
            .map_err(|_| Error::roots_unparseable(&state.join(storage::state::ROOTS_FILE)))?,
    };
    Ok((state, roots))
}

/// The size limit of new files when neither `--max-size` nor `[scan] max_size` sets one: 1 GiB.
const DEFAULT_MAX_SIZE: u64 = 1 << 30;

/// `hali scan` (spec §9.1 **Scan:**): `--list`, `--forget-root`, a scan of one root, or a bare
/// scan of every remembered root. Its usage errors were checked by `scan_usage`.
fn scan(cli: &Cli, ctx: &Context, config: &core::config::Config) -> Result<(), Error> {
    let Command::Scan {
        root,
        list,
        forget_root,
        ..
    } = &cli.command
    else {
        unreachable!("only called for scan");
    };
    if *list {
        return scan_list(cli);
    }
    if let Some(arg) = forget_root {
        return scan_forget_root(cli, arg);
    }
    match root {
        Some(root) => scan_one(cli, ctx, config, root),
        None => scan_remembered(cli, ctx, config),
    }
}

/// `[scan] exclude` must hold gitignore globs; only a scan that walks checks it.
fn check_scan_excludes(config: &core::config::Config, path: Option<&Path>) -> Result<(), Error> {
    storage::walk::WalkOptions::new(false, false, config.scan.exclude.clone(), Vec::new())
        .map(drop)
        .map_err(|_| {
            Error::config_invalid(
                path.unwrap_or(Path::new("config.toml")),
                "[scan] exclude has a pattern that is not a gitignore glob, or starts with !",
            )
        })
}

/// `hali scan --list`: the remembered Scan roots, read-only.
fn scan_list(cli: &Cli) -> Result<(), Error> {
    let (_, roots) = remembered_roots()?;
    if cli.json {
        print_json(&RootListOutput {
            schema_version: SCHEMA_VERSION,
            roots: &roots,
        });
        return Ok(());
    }
    for entry in &roots {
        let mut line = printable(&entry.root);
        if entry.include_hidden {
            line.push_str("\t--include-hidden");
        }
        if entry.no_ignore {
            line.push_str("\t--no-ignore");
        }
        for glob in &entry.exclude {
            line.push_str(&format!("\t--exclude={}", printable(glob)));
        }
        if let Some(bytes) = entry.max_size {
            line.push_str(&format!("\t--max-size={bytes}"));
        }
        for pattern in &entry.media_types {
            line.push_str(&format!("\t--media-type={}", printable(pattern)));
        }
        println!("{line}");
    }
    Ok(())
}

/// `hali scan --forget-root <root>`: stops remembering a root, matched on its real path if it
/// resolves, else on the argument made absolute. Only `roots.json` changes; it never asks.
fn scan_forget_root(cli: &Cli, arg: &OsString) -> Result<(), Error> {
    let (state, roots) = remembered_roots()?;
    let unknown = || {
        Error::usage(&format!(
            "{} is not a remembered scan root; see hali scan --list",
            arg.to_string_lossy()
        ))
    };
    let path = arg.to_str().and_then(paths::ref_path).ok_or_else(unknown)?;
    // A remembered root never ends in `/` (except `/` itself), whatever the argument did.
    let trimmed = path.trim_end_matches('/');
    let path = if trimmed.is_empty() { "/" } else { trimmed };
    let (rest, gone) = core::roots::forget(roots, path).ok_or_else(unknown)?;
    let output = ForgotRootOutput {
        schema_version: SCHEMA_VERSION,
        root: &gone,
    };
    if cli.dry_run {
        if cli.json {
            print_json(&DryRunOutput {
                payload: output,
                dry_run: true,
                changes: &[],
            });
        } else {
            println!("would forget root {}", printable(&gone.root));
            print_changes(&[]);
        }
        return Ok(());
    }
    storage::state::write_roots(&state, &core::roots::serialise(&rest)).map_err(state_io)?;
    if cli.json {
        print_json(&output);
    } else {
        println!("forgot root {}", printable(&gone.root));
    }
    Ok(())
}

/// The walker options of one root: the config's excludes and `include_hidden` merged with the
/// flags, and `prune` never entered. `Err` names an exclude that is not a valid glob.
fn walk_options(
    config: &core::config::Config,
    include_hidden: bool,
    no_ignore: bool,
    excludes: &[String],
    prune: &[std::path::PathBuf],
) -> Result<storage::walk::WalkOptions, String> {
    let mut all_excludes = config.scan.exclude.clone();
    all_excludes.extend(excludes.iter().cloned());
    storage::walk::WalkOptions::new(
        include_hidden || config.scan.include_hidden,
        no_ignore,
        all_excludes,
        prune.to_vec(),
    )
}

/// Hashes a file for a scan, as `core::scan` wants it.
fn scan_inspect(p: &str) -> Result<FileFacts, core::scan::Unhashable> {
    use core::scan::Unhashable;
    storage::inspect(Path::new(p))
        .map(|found| file_facts(p.to_string(), found))
        .map_err(|e| match e {
            storage::InspectError::Missing => Unhashable::Missing,
            // `inspect` has no limit, so it is never TooLarge.
            storage::InspectError::Directory
            | storage::InspectError::Other
            | storage::InspectError::TooLarge => Unhashable::NotRegular,
            storage::InspectError::Unreadable => Unhashable::Unreadable,
        })
}

/// Observes every record of a scan's outcome after the change.
fn observe_scanned(v: &mut core::scan::Scanned) {
    for record in v
        .added
        .iter_mut()
        .chain(&mut v.refreshed)
        .chain(v.relinked.iter_mut().map(|r| &mut r.resource))
        .chain(v.ambiguous.iter_mut().map(|a| &mut a.resource))
        .chain(&mut v.missing)
        .chain(&mut v.pruned)
    {
        observe(record);
    }
}

/// The text of a scan after its root lines: the counts, then the lists.
fn print_scanned(cli: &Cli, v: &core::scan::Scanned) {
    let c = &v.counts;
    for (name, n) in [
        ("added", c.added),
        ("refreshed", c.refreshed),
        ("relinked", c.relinked),
        ("ambiguous", c.ambiguous),
        ("unchanged", c.unchanged),
        ("missing", c.missing),
        ("pruned", c.pruned),
        ("skipped", c.skipped),
    ] {
        println!("{name}\t{n}");
    }
    for (media, n) in &v.media_types {
        println!("media_type\t{}\t{n}", printable(media));
    }
    let [add, refresh, forget] = if cli.dry_run {
        ["would add", "would refresh", "would forget"]
    } else {
        ["added", "refreshed", "forgot"]
    };
    for r in &v.added {
        println!("{add} resource {}", describe_record(r));
    }
    for r in &v.refreshed {
        println!("{refresh} resource {}", describe_record(r));
    }
    for r in &v.relinked {
        println!(
            "{} {}",
            relink_verb(cli),
            describe_move(&r.resource, &r.from)
        );
    }
    for a in &v.ambiguous {
        println!("ambiguous resource {}", describe_record(&a.resource));
        for c in &a.candidates {
            println!("candidate {}", printable(c));
        }
    }
    for r in &v.missing {
        println!("missing resource {}", describe_record(r));
    }
    for r in &v.pruned {
        println!("{forget} resource {}", describe_record(r));
    }
    for s in &v.skipped {
        println!("skipped {} {}", s.reason, printable(&s.path));
    }
    if v.truncated {
        println!("truncated\ttrue");
    }
}

/// `hali scan <root>`. Checks come in this order: the `--exclude` globs, the root (data dir
/// refused), the state, the store; then the walk, eagerly and on this thread, then hashing,
/// one SHACL check and the write; then the root is remembered with the flags given.
fn scan_one(
    cli: &Cli,
    ctx: &Context,
    config: &core::config::Config,
    root: &OsString,
) -> Result<(), Error> {
    use storage::walk::WalkOptions;
    let Command::Scan {
        include_hidden,
        no_ignore,
        excludes,
        max_size,
        media_types,
        prune,
        force,
        ..
    } = &cli.command
    else {
        unreachable!("only called for scan");
    };
    let bad_exclude = |pattern: String| {
        Error::usage(&format!(
            "invalid --exclude pattern {pattern:?}: give a gitignore glob that does not start with !"
        ))
    };
    WalkOptions::new(false, false, excludes.clone(), Vec::new()).map_err(bad_exclude)?;
    let mut walk_options =
        walk_options(config, *include_hidden, *no_ignore, excludes, &[]).map_err(bad_exclude)?;

    let root = paths::scan_root(root).map_err(|e| match e {
        paths::RootError::NonUtf8 { path } => Error::non_utf8_path(&path),
        paths::RootError::NotADirectory { path } => Error::usage(&format!(
            "scan root {path} is not a directory; use hali add for a file"
        )),
        paths::RootError::Unreadable { path } => Error::file_unreadable(&path),
    })?;
    let dir = paths::data_dir(env).map_err(|_| Error::store_io(None))?;
    let data = paths::real_dir(&dir);
    let state_real = paths::state_dir(env)
        .ok()
        .and_then(|state| paths::real_dir(&state));
    if let Some(why) = own_dir(&root, data.as_deref(), state_real.as_deref()) {
        return Err(Error::usage(&format!("scan root {root} is {why}")));
    }
    let (state, remembered) = remembered_roots()?;
    let writer = open_writer(cli, &dir)?;
    let mut store = load_store(writer.as_ref(), &dir)?;

    // A data dir or state dir under the root is never entered, so scan never catalogs its own
    // store or state.
    walk_options.prune = data.into_iter().chain(paths::real_dir(&state)).collect();
    let mut progress = Progress::new(!cli.json && progress_shown());
    let mut walked = 0;
    let entries: Vec<storage::walk::Walked> = storage::walk::walk(Path::new(&root), &walk_options)
        .inspect(|_| {
            walked += 1;
            progress.update(walked, 0);
        })
        .collect();
    let options = core::scan::ScanOptions {
        root: root.clone(),
        max_size: max_size
            .or(config.scan.max_size)
            .unwrap_or(DEFAULT_MAX_SIZE),
        media_types: media_types.clone(),
    };
    let user = core::config::user_name(config, env);
    let result = core::scan::scan_with(
        ctx,
        &mut store,
        &options,
        pruning(*prune, *force),
        entries,
        |p| storage::stat(Path::new(p)),
        scan_inspect,
        media_type::glob_type,
        |seen, hashed| progress.update(seen, hashed),
        &user,
    );
    progress.finish();
    let mut done = result?;
    observe_scanned(&mut done.value);

    let output = ScanOutput {
        schema_version: SCHEMA_VERSION,
        root: &root,
        scanned: &done.value,
    };
    let text = || {
        println!("root\t{}", printable(&root));
        print_scanned(cli, &done.value);
    };
    if cli.dry_run {
        return mutated(
            cli,
            None,
            &store,
            storage::File::Resources,
            output,
            &done.changes,
            text,
            None,
        );
    }
    // The root is remembered after the store is saved, so the state dir is made ready first: a
    // state dir that cannot be written fails the scan with the store untouched.
    storage::state::prepare(&state).map_err(state_io)?;
    // Only a scan that would forget something asks; the retry repeats the flags given.
    if !done.changes.is_empty() && done.value.counts.pruned > 0 {
        let mut retry = format!("hali scan {}", core::shell_quote(&root));
        if *include_hidden {
            retry.push_str(" --include-hidden");
        }
        if *no_ignore {
            retry.push_str(" --no-ignore");
        }
        for glob in excludes {
            retry.push_str(&format!(" --exclude={}", core::shell_quote(glob)));
        }
        if let Some(bytes) = max_size {
            retry.push_str(&format!(" --max-size={bytes}"));
        }
        for pattern in media_types {
            retry.push_str(&format!(
                " --media-type={}",
                core::shell_quote(&pattern.to_string())
            ));
        }
        retry.push_str(" --prune");
        if *force {
            retry.push_str(" --force");
        }
        retry.push_str(" --yes");
        let confirmation = Confirmation {
            command: "scan",
            question: format!(
                "forget {} missing resources under {}",
                done.value.counts.pruned,
                printable(&root)
            ),
            retry,
        };
        confirm(cli, &confirmation)?;
    }
    if !done.changes.is_empty() {
        let writer = writer.as_ref().expect("a real scan holds the writer");
        writer.save(&store, storage::File::Resources)?;
    }
    // A real scan that succeeded remembers its root with the flags given on the command line.
    let entry = core::roots::RootEntry {
        root: root.clone(),
        include_hidden: *include_hidden,
        no_ignore: *no_ignore,
        exclude: excludes.clone(),
        max_size: *max_size,
        media_types: media_types.iter().map(ToString::to_string).collect(),
    };
    let roots = core::roots::remember(remembered, entry);
    storage::state::write_roots(&state, &core::roots::serialise(&roots)).map_err(state_io)?;
    if cli.json {
        print_json(&output);
    } else {
        text();
    }
    Ok(())
}

fn pruning(prune: bool, force: bool) -> core::scan::Prune {
    match (prune, force) {
        (false, _) => core::scan::Prune::Off,
        (true, false) => core::scan::Prune::On,
        (true, true) => core::scan::Prune::Forced,
    }
}

/// A remembered root a bare scan did not scan, and why.
#[derive(Serialize)]
struct Unavailable {
    root: String,
    reason: &'static str,
}

/// A bare `hali scan [--prune [--force]]`: every remembered root with its own settings, as one
/// run. A root that is gone, not a directory, unreadable, in the data dir or the state dir, or
/// empty with Resources cataloged under it, is `unavailable` and its Resources are never pruned or relinked.
/// `roots.json` is never rewritten.
fn scan_remembered(cli: &Cli, ctx: &Context, config: &core::config::Config) -> Result<(), Error> {
    let Command::Scan { prune, force, .. } = &cli.command else {
        unreachable!("only called for scan");
    };
    let dir = paths::data_dir(env).map_err(|_| Error::store_io(None))?;
    let data = paths::real_dir(&dir);
    let (state, remembered) = remembered_roots()?;
    let corrupt = || Error::roots_unparseable(&state.join(storage::state::ROOTS_FILE));
    let state_real = paths::real_dir(&state);
    let never_walked: Vec<std::path::PathBuf> =
        data.iter().cloned().chain(state_real.clone()).collect();

    // Every root's settings are checked before the store is read.
    let mut planned: Vec<(core::scan::ScanOptions, storage::walk::WalkOptions)> = Vec::new();
    let mut unavailable: Vec<Unavailable> = Vec::new();
    // The root as remembered, by real path.
    let mut remembered_as: HashMap<String, &str> = HashMap::new();
    for entry in &remembered {
        let walk = walk_options(
            config,
            entry.include_hidden,
            entry.no_ignore,
            &entry.exclude,
            &never_walked,
        )
        .map_err(|_| corrupt())?;
        let media_types = entry
            .media_types
            .iter()
            .map(|p| resource::parse_media_pattern(p))
            .collect::<Result<Vec<_>, _>>()
            .map_err(|_| corrupt())?;
        let real = match paths::scan_root(std::ffi::OsStr::new(&entry.root)) {
            Ok(real) => real,
            Err(e) => {
                let reason = match e {
                    paths::RootError::NonUtf8 { .. } => "not UTF-8",
                    paths::RootError::NotADirectory { .. } => "gone or not a directory",
                    paths::RootError::Unreadable { .. } => "unreadable",
                };
                unavailable.push(Unavailable {
                    root: entry.root.clone(),
                    reason,
                });
                continue;
            }
        };
        if let Some(reason) = own_dir(&real, data.as_deref(), state_real.as_deref()) {
            unavailable.push(Unavailable {
                root: entry.root.clone(),
                reason,
            });
            continue;
        }
        if planned.iter().any(|(o, _)| o.root == real) {
            continue;
        }
        let options = core::scan::ScanOptions {
            root: real,
            max_size: entry
                .max_size
                .or(config.scan.max_size)
                .unwrap_or(DEFAULT_MAX_SIZE),
            media_types,
        };
        remembered_as.insert(options.root.clone(), &entry.root);
        planned.push((options, walk));
    }
    planned.sort_by(|a, b| a.0.root.cmp(&b.0.root));
    let writer = open_writer(cli, &dir)?;
    let mut store = load_store(writer.as_ref(), &dir)?;

    // Every walk runs to the end on this thread before anything is hashed.
    let mut progress = Progress::new(!cli.json && progress_shown());
    let mut walked = 0;
    let mut roots: Vec<core::scan::RootScan> = Vec::new();
    for (options, walk) in planned {
        let entries = storage::walk::walk(Path::new(&options.root), &walk)
            .inspect(|_| {
                walked += 1;
                progress.update(walked, 0);
            })
            .collect();
        roots.push(core::scan::RootScan { options, entries });
    }
    let empty: Vec<String> = core::scan::empty_roots(&store, &roots)
        .into_iter()
        .map(str::to_string)
        .collect();
    let mut unavailable_roots: Vec<String> = unavailable.iter().map(|u| u.root.clone()).collect();
    unavailable.extend(empty.iter().map(|real| Unavailable {
        root: remembered_as[real].to_string(),
        reason: "empty, but resources are cataloged under it",
    }));
    unavailable.sort_by(|a, b| a.root.cmp(&b.root));
    // Resources are recorded at real paths.
    unavailable_roots.extend(empty);
    let scanned_roots: Vec<String> = roots
        .iter()
        .map(|r| r.options.root.clone())
        .filter(|root| !unavailable_roots.contains(root))
        .collect();
    let user = core::config::user_name(config, env);
    let result = core::scan::scan_roots(
        ctx,
        &mut store,
        roots,
        &unavailable_roots,
        pruning(*prune, *force),
        |p| storage::stat(Path::new(p)),
        scan_inspect,
        media_type::glob_type,
        |seen, hashed| progress.update(seen, hashed),
        &user,
    );
    progress.finish();
    let mut done = result?;
    observe_scanned(&mut done.value);

    let output = RootsScanOutput {
        schema_version: SCHEMA_VERSION,
        roots: &scanned_roots,
        unavailable: &unavailable,
        scanned: &done.value,
    };
    let text = || {
        for root in &scanned_roots {
            println!("root\t{}", printable(root));
        }
        for u in &unavailable {
            println!("unavailable\t{}\t{}", printable(&u.root), u.reason);
        }
        print_scanned(cli, &done.value);
    };
    let confirmation = (done.value.counts.pruned > 0).then(|| Confirmation {
        command: "scan",
        question: format!(
            "forget {} missing resources under {} scan roots",
            done.value.counts.pruned,
            scanned_roots.len()
        ),
        retry: if *force {
            "hali scan --prune --force --yes".to_string()
        } else {
            "hali scan --prune --yes".to_string()
        },
    });
    mutated(
        cli,
        writer.as_ref(),
        &store,
        storage::File::Resources,
        output,
        &done.changes,
        text,
        confirmation.as_ref(),
    )
}

/// `hali relink` (spec §9.1 **Relink:**). Usage errors and the roots come before the store is
/// read. A search walks the roots on this thread, hashes only files with the size of a Missing
/// Resource (each read capped at that size + 1) and never asks; an explicit relink asks only
/// under `--force` when the content differs.
fn relink(cli: &Cli, ctx: &Context, config: &core::config::Config) -> Result<(), Error> {
    let Command::Relink {
        reference,
        path,
        roots,
        force,
    } = &cli.command
    else {
        unreachable!("only called for relink");
    };
    match (reference, path) {
        (Some(_), None) => return Err(Error::usage("relink <ref> needs the <path> of the file")),
        (Some(_), Some(_)) if !roots.is_empty() => {
            return Err(Error::usage(
                "--root is for a search; it cannot be given with <ref> <path>",
            ));
        }
        (None, _) if *force => {
            return Err(Error::usage(
                "--force is for relink <ref> <path>; a search never forces",
            ));
        }
        _ => {}
    }
    let dir = paths::data_dir(env).map_err(|_| Error::store_io(None))?;
    if let (Some(reference), Some(path)) = (reference, path) {
        refuse_own_files("relink", std::slice::from_ref(path))?;
        return relink_explicit(cli, ctx, &dir, reference, path, *force);
    }

    // hali's own data dir and state dir are never searched: pruned under a root, refused or
    // skipped as one.
    let data = paths::real_dir(&dir);
    let state_real = paths::state_dir(env)
        .ok()
        .and_then(|state| paths::real_dir(&state));
    let own = |root: &str| own_dir(root, data.as_deref(), state_real.as_deref());
    let mut searched: Vec<String> = Vec::new();
    let state = if roots.is_empty() {
        // The default roots: the files.dir chain, then the remembered roots in byte order,
        // without repeats; an unusable one, or one in the data dir or state dir, is skipped
        // silently.
        let (state, remembered) = remembered_roots()?;
        let files_dir = paths::files_dir(env, config.files_dir.as_deref());
        let defaults = files_dir
            .iter()
            .map(|d| d.as_os_str())
            .chain(remembered.iter().map(|r| std::ffi::OsStr::new(&r.root)));
        for root in defaults {
            if let Ok(real) = paths::scan_root(root)
                && own(&real).is_none()
                && !searched.contains(&real)
            {
                searched.push(real);
            }
        }
        Some(state)
    } else {
        for root in roots {
            let real = paths::scan_root(root).map_err(|e| match e {
                paths::RootError::NonUtf8 { path } => Error::non_utf8_path(&path),
                paths::RootError::NotADirectory { path } => {
                    Error::usage(&format!("relink root {path} is not a directory"))
                }
                paths::RootError::Unreadable { path } => Error::file_unreadable(&path),
            })?;
            if let Some(why) = own(&real) {
                return Err(Error::usage(&format!("relink root {real} is {why}")));
            }
            if !searched.contains(&real) {
                searched.push(real);
            }
        }
        paths::state_dir(env).ok()
    };
    let writer = open_writer(cli, &dir)?;
    let mut store = load_store(writer.as_ref(), &dir)?;
    // Relink walks with its own settings; the data dir and the state dir are never entered.
    let never_walked = data
        .into_iter()
        .chain(state.as_deref().and_then(paths::real_dir))
        .collect();
    let options = storage::walk::WalkOptions::new(false, false, Vec::new(), never_walked)
        .expect("no excludes to check");
    let mut done = core::relink::search(
        ctx,
        &mut store,
        &searched,
        |root| storage::walk::walk(Path::new(root), &options).collect(),
        |p| storage::stat(Path::new(p)),
        |p, cap| {
            storage::inspect_bounded(Path::new(p), cap)
                .ok()
                .map(|found| resource::Hashed {
                    byte_size: found.byte_size,
                    modified: core::rfc3339(found.mtime),
                    sha256: found.sha256,
                })
        },
    )?;
    let v = &mut done.value;
    for record in v
        .relinked
        .iter_mut()
        .map(|r| &mut r.resource)
        .chain(v.ambiguous.iter_mut().map(|a| &mut a.resource))
        .chain(&mut v.unmatched)
    {
        observe(record);
    }
    let output = SearchOutput {
        schema_version: SCHEMA_VERSION,
        roots: &searched,
        searched: &done.value,
    };
    let text = || {
        let v = &done.value;
        for root in &searched {
            println!("root\t{}", printable(root));
        }
        for r in &v.relinked {
            println!(
                "{} {}",
                relink_verb(cli),
                describe_move(&r.resource, &r.from)
            );
        }
        for a in &v.ambiguous {
            println!("ambiguous resource {}", describe_record(&a.resource));
            for c in &a.candidates {
                println!("candidate {}", printable(c));
            }
        }
        for r in &v.unmatched {
            println!("unmatched resource {}", describe_record(r));
        }
        let c = &v.counts;
        println!(
            "counts\t{} relinked, {} ambiguous, {} unmatched",
            c.relinked, c.ambiguous, c.unmatched
        );
        if v.truncated {
            println!("truncated\ttrue");
        }
    };
    mutated(
        cli,
        writer.as_ref(),
        &store,
        storage::File::Resources,
        output,
        &done.changes,
        text,
        None,
    )
}

/// `hali relink <ref> <path> [--force]`: the reference, then the file, then the content check;
/// only a forced relink of other content asks (spec §9.8).
fn relink_explicit(
    cli: &Cli,
    ctx: &Context,
    dir: &Path,
    reference: &str,
    path: &OsString,
    force: bool,
) -> Result<(), Error> {
    let writer = open_writer(cli, dir)?;
    let mut store = load_store(writer.as_ref(), dir)?;
    let id = resource::resolve_ref(&store, reference, paths::ref_path)?;
    let file = inspect_all(std::slice::from_ref(path))?.remove(0);
    let hashed = resource::Hashed {
        byte_size: file.byte_size,
        modified: file.modified,
        sha256: file.sha256,
    };
    let mut done = core::relink::explicit(ctx, &mut store, &id, &file.path, &hashed, force)?;
    observe(&mut done.value.resource);
    let v = &done.value;
    let output = ExplicitOutput {
        schema_version: SCHEMA_VERSION,
        explicit: v,
    };
    let text = || {
        println!(
            "{} {}",
            relink_verb(cli),
            describe_move(&v.resource, &v.from)
        )
    };
    let confirmation = Confirmation {
        command: "relink",
        question: format!("relink resource {}", describe_record(&v.resource)),
        retry: format!(
            "hali relink {} {} --force --yes",
            core::shell_quote(&v.resource.id),
            core::positional(&v.resource.path)
        ),
    };
    mutated(
        cli,
        writer.as_ref(),
        &store,
        storage::File::Resources,
        output,
        &done.changes,
        text,
        v.refreshed.then_some(&confirmation),
    )
}

fn relink_verb(cli: &Cli) -> &'static str {
    if cli.dry_run {
        "would relink resource"
    } else {
        "relinked resource"
    }
}

/// `<id> "<title>" <old path> -> <new path>`, safe to print.
fn describe_move(record: &Record, from: &str) -> String {
    format!(
        "{} \"{}\" {} -> {}",
        printable(&record.id),
        printable(&record.title),
        printable(from),
        printable(&record.path)
    )
}

/// Whether to show progress: stderr is a terminal. A test-hooks build can be steered by
/// `HALI_TEST_TTY=1|0`; a release build cannot.
fn progress_shown() -> bool {
    #[cfg(feature = "test-hooks")]
    if let Some(forced) = env("HALI_TEST_TTY") {
        return forced == "1";
    }
    std::io::stderr().is_terminal()
}

/// The `scanning: <seen> files, <hashed> hashed` line on stderr, rewritten in place at most 10
/// times a second and cleared by `finish`. It names no file.
struct Progress {
    shown: bool,
    drawn: Option<std::time::Instant>,
    seen: usize,
    hashed: usize,
    width: usize,
}

impl Progress {
    fn new(shown: bool) -> Progress {
        Progress {
            shown,
            drawn: None,
            seen: 0,
            hashed: 0,
            width: 0,
        }
    }

    fn update(&mut self, seen: usize, hashed: usize) {
        self.seen = self.seen.max(seen);
        self.hashed = self.hashed.max(hashed);
        let recent = self
            .drawn
            .is_some_and(|t| t.elapsed() < std::time::Duration::from_millis(100));
        if self.shown && !recent {
            self.draw();
        }
    }

    fn draw(&mut self) {
        let line = format!("scanning: {} files, {} hashed", self.seen, self.hashed);
        self.width = self.width.max(line.len());
        let mut stderr = std::io::stderr();
        let _ = write!(stderr, "\r{line}");
        let _ = stderr.flush();
        self.drawn = Some(std::time::Instant::now());
    }

    /// Shows the totals, then clears the line.
    fn finish(&mut self) {
        if !self.shown || self.drawn.is_none() {
            return;
        }
        self.draw();
        let mut stderr = std::io::stderr();
        let _ = write!(stderr, "\r{}\r", " ".repeat(self.width));
        let _ = stderr.flush();
    }
}

/// Sets a record's `missing` and `stale` from `stat` on its path now.
fn observe(record: &mut Record) {
    let seen = storage::stat(Path::new(&record.path));
    record.observe(seen);
}

/// `<id> "<title>" <path>`, safe to print.
fn describe_record(record: &Record) -> String {
    format!(
        "{} \"{}\" {}",
        printable(&record.id),
        printable(&record.title),
        printable(&record.path)
    )
}

/// What a destructive command asks before it writes (spec §9.8).
struct Confirmation {
    /// The command name, as `CONFIRMATION_REQUIRED` reports it.
    command: &'static str,
    /// The prompt, without the `? [y/N] `; already safe to print.
    question: String,
    /// The command that confirms it, for `suggested_command`.
    retry: String,
}

/// Whether to ask: stdin and stderr are both terminals. A test-hooks build can be steered by
/// `HALI_TEST_TTY=1|0`; a release build cannot.
fn interactive() -> bool {
    #[cfg(feature = "test-hooks")]
    if let Some(forced) = env("HALI_TEST_TTY") {
        return forced == "1";
    }
    std::io::stdin().is_terminal() && std::io::stderr().is_terminal()
}

/// Passes if `--yes` was given or the user answers `y`/`yes` at the prompt. Without a terminal
/// nothing is read from stdin; anything but a yes, end of input or a read error declines.
fn confirm(cli: &Cli, what: &Confirmation) -> Result<(), Error> {
    if cli.yes {
        return Ok(());
    }
    if !interactive() {
        return Err(Error::confirmation_required(
            what.command,
            &what.retry,
            false,
        ));
    }
    let mut stderr = std::io::stderr();
    let _ = write!(stderr, "{}? [y/N] ", what.question);
    let _ = stderr.flush();
    let mut line = Vec::new();
    // An answer is a few characters: read at most a bounded line, and decline longer input.
    let read = std::io::stdin()
        .lock()
        .take(MAX_ANSWER)
        .read_until(b'\n', &mut line);
    if !matches!(read, Ok(n) if n > 0) {
        // No newline was typed, so end the prompt line.
        let _ = writeln!(stderr);
    }
    if line.last() != Some(&b'\n') && line.len() as u64 >= MAX_ANSWER {
        line.clear();
    }
    let answer = String::from_utf8(line).unwrap_or_default();
    let answer = answer.trim();
    if answer.eq_ignore_ascii_case("y") || answer.eq_ignore_ascii_case("yes") {
        Ok(())
    } else {
        Err(Error::confirmation_required(
            what.command,
            &what.retry,
            true,
        ))
    }
}

/// The command that confirms removing `id` with `command` (`concept remove`, `type remove`).
fn remove_retry(command: &str, id: &str) -> String {
    if id.starts_with('-') {
        format!("hali --yes {command} {}", core::positional(id))
    } else {
        format!("hali {command} {} --yes", core::shell_quote(id))
    }
}

/// What a vocabulary command's text summary names: `<verb> <noun> <id> "<label>"`. `verbs` are
/// the past and the dry-run verb; an unchanged one reads `unchanged`.
struct Summary<'a> {
    noun: &'static str,
    id: &'a str,
    label: &'a str,
    verbs: [&'a str; 2],
}

/// The end of a mutating command on `vocabulary.ttl`.
fn vocabulary_mutated(
    cli: &Cli,
    writer: Option<&storage::Writer>,
    store: &storage::Store,
    output: impl Serialize,
    summary: &Summary<'_>,
    changes: &[Change],
    confirmation: Option<&Confirmation>,
) -> Result<(), Error> {
    let text = || {
        let verb = match (cli.dry_run, changes.is_empty()) {
            (_, true) => "unchanged",
            (true, false) => summary.verbs[1],
            (false, false) => summary.verbs[0],
        };
        println!(
            "{verb} {} {} \"{}\"",
            summary.noun,
            printable(summary.id),
            printable(summary.label)
        );
    };
    mutated(
        cli,
        writer,
        store,
        storage::File::Vocabulary,
        output,
        changes,
        text,
        confirmation,
    )
}

/// The end of `concept rename|edit|remove`.
fn concept_mutated(
    cli: &Cli,
    writer: Option<&storage::Writer>,
    store: &storage::Store,
    done: &core::Mutation<concept::Concept>,
    verbs: [&str; 2],
    confirmation: Option<&Confirmation>,
) -> Result<(), Error> {
    let c = &done.value;
    let output = AddOutput {
        schema_version: SCHEMA_VERSION,
        concept: c,
    };
    let summary = Summary {
        noun: "concept",
        id: &c.id,
        label: &c.label,
        verbs,
    };
    vocabulary_mutated(
        cli,
        writer,
        store,
        output,
        &summary,
        &done.changes,
        confirmation,
    )
}

/// The end of `type add|remove`.
fn type_mutated(
    cli: &Cli,
    writer: Option<&storage::Writer>,
    store: &storage::Store,
    done: &core::Mutation<types::Type>,
    verbs: [&str; 2],
    confirmation: Option<&Confirmation>,
) -> Result<(), Error> {
    let t = &done.value;
    let output = TypeOutput {
        schema_version: SCHEMA_VERSION,
        type_: t,
    };
    let summary = Summary {
        noun: "type",
        id: &t.id,
        label: &t.label,
        verbs,
    };
    vocabulary_mutated(
        cli,
        writer,
        store,
        output,
        &summary,
        &done.changes,
        confirmation,
    )
}

/// The end of `relation add|remove`.
fn relation_mutated(
    cli: &Cli,
    writer: Option<&storage::Writer>,
    store: &storage::Store,
    done: &core::Mutation<relation::RelationKind>,
    verbs: [&str; 2],
    confirmation: Option<&Confirmation>,
) -> Result<(), Error> {
    let k = &done.value;
    let output = RelationKindOutput {
        schema_version: SCHEMA_VERSION,
        relation_kind: k,
    };
    let summary = Summary {
        noun: "relation",
        id: &k.id,
        label: &k.label,
        verbs,
    };
    vocabulary_mutated(
        cli,
        writer,
        store,
        output,
        &summary,
        &done.changes,
        confirmation,
    )
}

/// The end of a mutating command on one store file: under `--dry-run`, the payload with the
/// changes (or the `text` summary and the change lines); otherwise, if anything changed, it is
/// confirmed (when the command asks), the file is saved, then the payload (or the `text`
/// summary) is printed.
#[allow(clippy::too_many_arguments)]
fn mutated(
    cli: &Cli,
    writer: Option<&storage::Writer>,
    store: &storage::Store,
    file: storage::File,
    output: impl Serialize,
    changes: &[Change],
    text: impl Fn(),
    confirmation: Option<&Confirmation>,
) -> Result<(), Error> {
    if cli.dry_run {
        if cli.json {
            print_json(&DryRunOutput {
                payload: output,
                dry_run: true,
                changes,
            });
        } else {
            text();
            print_changes(changes);
        }
        return Ok(());
    }
    if !changes.is_empty() {
        if let Some(what) = confirmation {
            confirm(cli, what)?;
        }
        writer
            .expect("a real run of a mutating command holds the writer")
            .save(store, file)?;
    }
    if cli.json {
        print_json(&output);
    } else {
        text();
    }
    Ok(())
}

/// `show` in text mode: one `name<TAB>value` line per field.
fn print_shown(shown: &resource::Shown) {
    let r = &shown.record;
    let tags: Vec<String> = r
        .tags
        .iter()
        .map(|t| format!("{} ({})", t.label, t.id))
        .collect();
    let mut lines = vec![
        ("id", r.id.clone()),
        ("title", r.title.clone()),
        ("path", r.path.clone()),
        ("media_type", r.media_type.clone()),
        ("editable", r.editable.to_string()),
        ("missing", r.missing.to_string()),
        ("stale", r.stale.to_string()),
        ("types", r.types.join(", ")),
        ("tags", tags.join(", ")),
        ("byte_size", r.byte_size.to_string()),
        ("modified", r.modified.clone()),
    ];
    for related in &shown.relations {
        let arrow = if related.direction == "out" {
            "->"
        } else {
            "<-"
        };
        lines.push((
            "relation",
            format!(
                "{arrow} {} {} \"{}\"",
                related.relation, related.resource.id, related.resource.title
            ),
        ));
    }
    if let Some(c) = &shown.catalog_record {
        lines.push(("catalog_record", c.id.clone()));
        lines.push(("issued", c.issued.clone().unwrap_or_default()));
        lines.push(("record_modified", c.modified.clone().unwrap_or_default()));
        if let Some(a) = &c.attributed_to {
            let name = a.name.clone().unwrap_or_default();
            lines.push(("attributed_to", format!("{name} ({})", a.id)));
        }
    }
    for (name, value) in lines {
        println!("{name}\t{}", printable(&value));
    }
}

#[derive(Serialize)]
struct RefreshedOutput<'a> {
    schema_version: u32,
    #[serde(flatten)]
    done: &'a resource::Refreshed,
}

#[derive(Serialize)]
struct SearchOutput<'a> {
    schema_version: u32,
    roots: &'a [String],
    #[serde(flatten)]
    searched: &'a core::relink::Searched,
}

#[derive(Serialize)]
struct ExplicitOutput<'a> {
    schema_version: u32,
    #[serde(flatten)]
    explicit: &'a core::relink::Explicit,
}

#[derive(Serialize)]
struct ScanOutput<'a> {
    schema_version: u32,
    root: &'a str,
    #[serde(flatten)]
    scanned: &'a core::scan::Scanned,
}

/// A bare scan: the roots scanned and the ones that could not be, where `root` was.
#[derive(Serialize)]
struct RootsScanOutput<'a> {
    schema_version: u32,
    roots: &'a [String],
    unavailable: &'a [Unavailable],
    #[serde(flatten)]
    scanned: &'a core::scan::Scanned,
}

#[derive(Serialize)]
struct RootListOutput<'a> {
    schema_version: u32,
    roots: &'a [core::roots::RootEntry],
}

#[derive(Serialize)]
struct ForgotRootOutput<'a> {
    schema_version: u32,
    root: &'a core::roots::RootEntry,
}

#[derive(Serialize)]
struct AddedOutput<'a> {
    schema_version: u32,
    #[serde(flatten)]
    all: &'a resource::AddedAll,
}

#[derive(Serialize)]
struct ResourceOutput<'a, R: Serialize> {
    schema_version: u32,
    resource: &'a R,
}

#[derive(Serialize)]
struct AddOutput<'a> {
    schema_version: u32,
    concept: &'a concept::Concept,
}

#[derive(Serialize)]
struct ShowConceptOutput<'a> {
    schema_version: u32,
    concept: &'a concept::Shown,
}

/// A mutating command's payload under `--dry-run`: the real payload, then the changes.
#[derive(Serialize)]
struct DryRunOutput<'a, P: Serialize> {
    #[serde(flatten)]
    payload: P,
    dry_run: bool,
    changes: &'a [Change],
}

/// The `+ `/`- ` lines of a dry run, then the note on stderr.
fn print_changes(changes: &[Change]) {
    for change in changes {
        let sign = match change.op {
            Op::Add => '+',
            Op::Remove => '-',
        };
        println!("{sign} {}", printable(&change.triple));
    }
    eprintln!("note: dry run; nothing was written");
}

#[derive(Serialize)]
struct ListOutput<'a> {
    schema_version: u32,
    #[serde(flatten)]
    page: &'a concept::Page,
}

#[derive(Serialize)]
struct TypeOutput<'a> {
    schema_version: u32,
    #[serde(rename = "type")]
    type_: &'a types::Type,
}

#[derive(Serialize)]
struct TypeListOutput<'a> {
    schema_version: u32,
    #[serde(flatten)]
    page: &'a types::Page,
}

#[derive(Serialize)]
struct RelateOutput<'a> {
    schema_version: u32,
    relation: &'a relation::Link,
}

#[derive(Serialize)]
struct RelationKindOutput<'a> {
    schema_version: u32,
    relation_kind: &'a relation::RelationKind,
}

#[derive(Serialize)]
struct DescribeOutput<'a> {
    schema_version: u32,
    #[serde(flatten)]
    description: &'a describe::Description,
    skill: &'a core::skill::State,
}

#[derive(Serialize)]
struct RelationListOutput<'a> {
    schema_version: u32,
    #[serde(flatten)]
    page: &'a relation::Page,
}

#[derive(Serialize)]
struct ValidateOutput<'a> {
    schema_version: u32,
    #[serde(flatten)]
    report: &'a validate::Report,
}

#[derive(Serialize)]
struct SchemaList {
    schema_version: u32,
    schemas: Vec<&'static str>,
}

#[derive(Serialize)]
struct FindOutput {
    schema_version: u32,
    results: Vec<serde_json::Value>,
    total: usize,
    truncated: bool,
    next_offset: Option<usize>,
}

#[derive(Serialize)]
struct ErrorOutput<'a> {
    schema_version: u32,
    error: &'a Error,
}

/// `hali skill install [--agents] [--print]` (spec §11.3): reads `HOME` only (no config, store
/// or state, no lock). Every directory and file of both locations is checked before anything is
/// written; a dry run stops after the checks. `--print` reads no `HOME` and ignores `--json`
/// and `--dry-run`.
fn skill_install(cli: &Cli, agents: bool, print: bool) -> Result<(), Error> {
    if print {
        print!("{}", core::skill::skill_md());
        return Ok(());
    }
    let (claude, agents_dir) = paths::skill_dirs(env)
        .map_err(|_| Error::skill_dir_unusable(None, "unresolved", None, false, false))?;
    let mut dirs = vec![claude];
    if agents {
        dirs.push(agents_dir);
    }
    let files = core::skill::files();
    let files: Vec<(&str, &[u8])> = files.iter().map(|(n, t)| (*n, t.as_bytes())).collect();
    let unusable = |e: storage::skill::Unusable, written: bool| {
        let path = e.path.to_string_lossy();
        Error::skill_dir_unusable(Some(&path), e.reason, e.problem, e.home, written)
    };
    let mut checked = storage::skill::check(&dirs, &files).map_err(|e| unusable(e, false))?;
    let reported: Vec<SkillFile> = checked
        .iter()
        .flat_map(|c| &c.files)
        .map(|f| SkillFile {
            path: f.path.to_string_lossy().into_owned(),
            action: core::skill::action(f.current.as_deref(), &f.new),
        })
        .collect();
    if !cli.dry_run {
        let mut wrote = false;
        for c in &mut checked {
            storage::skill::install(c, &mut wrote).map_err(|e| unusable(e, wrote))?;
        }
    }
    let payload = SkillInstallOutput {
        schema_version: SCHEMA_VERSION,
        version: env!("CARGO_PKG_VERSION"),
        files: &reported,
    };
    if cli.json {
        if cli.dry_run {
            print_json(&DryRunOutput {
                payload,
                dry_run: true,
                changes: &[],
            });
        } else {
            print_json(&payload);
        }
        return Ok(());
    }
    for f in &reported {
        let action = match (cli.dry_run, f.action) {
            (true, "created") => "would create",
            (true, "updated") => "would update",
            (_, action) => action,
        };
        println!("{action} skill file {}", printable(&f.path));
    }
    if cli.dry_run {
        eprintln!("note: dry run; nothing was written");
    }
    Ok(())
}

#[derive(Serialize)]
struct SkillFile {
    path: String,
    action: &'static str,
}

#[derive(Serialize)]
struct SkillInstallOutput<'a> {
    schema_version: u32,
    version: &'static str,
    files: &'a [SkillFile],
}

/// `hali query`: the text is parsed after the config and before the store is read; an absent data
/// dir is queried as the core graph alone. `--dry-run` and `--yes` change nothing.
fn run_query(cli: &Cli, text: &str) -> Result<(), Error> {
    use core::query::{self, Answer, Limits};
    let prepared = query::parse(text)?;
    let dir = paths::data_dir(env).map_err(|_| Error::store_io(None))?;
    let store = storage::load(&dir)?;
    match query::run(&store, &prepared, Limits::default())? {
        Answer::Boolean(b) if cli.json => println!("{{\"head\":{{}},\"boolean\":{b}}}"),
        Answer::Boolean(b) => println!("{b}"),
        Answer::Solutions { variables, rows } if cli.json => {
            let bindings: Vec<serde_json::Value> = rows
                .iter()
                .map(|row| {
                    let cells = variables
                        .iter()
                        .zip(row)
                        .filter_map(|(v, cell)| Some((v.clone(), result_term(cell.as_ref()?))));
                    serde_json::Value::Object(cells.collect())
                })
                .collect();
            print_json(&serde_json::json!({
                "head": {"vars": variables},
                "results": {"bindings": bindings},
            }));
        }
        Answer::Solutions { variables, rows } => {
            let header: Vec<String> = variables.iter().map(|v| printable(v)).collect();
            println!("{}", header.join("\t"));
            for row in &rows {
                let cells: Vec<String> = row
                    .iter()
                    .map(|cell| cell.as_ref().map_or(String::new(), cell_text))
                    .collect();
                println!("{}", cells.join("\t"));
            }
        }
        Answer::Triples(triples) => {
            let keep_layout = |c: char| escaped(c) && c != '\n' && c != '\t';
            print!("{}", storage::turtle_document(triples, keep_layout));
        }
    }
    Ok(())
}

/// A term in the W3C SPARQL 1.1 Query Results JSON format.
fn result_term(term: &oxigraph::model::Term) -> serde_json::Value {
    use oxigraph::model::Term;
    use serde_json::json;
    match term {
        Term::NamedNode(n) => json!({"type": "uri", "value": n.as_str()}),
        Term::BlankNode(b) => json!({"type": "bnode", "value": b.as_str()}),
        Term::Literal(l) => {
            if let Some(language) = l.language() {
                json!({"type": "literal", "value": l.value(), "xml:lang": language})
            } else if l.datatype() == oxigraph::model::vocab::xsd::STRING {
                json!({"type": "literal", "value": l.value()})
            } else {
                json!({"type": "literal", "value": l.value(), "datatype": l.datatype().as_str()})
            }
        }
        Term::Triple(t) => json!({"type": "triple", "value": {
            "subject": result_term(&t.subject.clone().into()),
            "predicate": result_term(&t.predicate.clone().into()),
            "object": result_term(&t.object),
        }}),
    }
}

/// A SELECT cell in text mode: the N-Triples form of the term, IRIs shortened through the
/// prefix table, every part escaped for the terminal (spec §9.3).
fn cell_text(term: &oxigraph::model::Term) -> String {
    use oxigraph::model::Term;
    match term {
        Term::NamedNode(n) => printable(&compact(&format!("<{}>", n.as_str()))),
        Term::BlankNode(b) => printable(&format!("_:{}", b.as_str())),
        Term::Literal(l) => {
            let value = l.value().replace('\\', "\\\\").replace('"', "\\\"");
            let mut cell = format!("\"{}\"", printable(&value));
            if let Some(language) = l.language() {
                cell.push_str(&format!("@{}", printable(language)));
            } else if l.datatype() != oxigraph::model::vocab::xsd::STRING {
                let datatype = compact(&format!("<{}>", l.datatype().as_str()));
                cell.push_str(&format!("^^{}", printable(&datatype)));
            }
            cell
        }
        Term::Triple(t) => format!(
            "<<( {} {} {} )>>",
            cell_text(&t.subject.clone().into()),
            cell_text(&t.predicate.clone().into()),
            cell_text(&t.object)
        ),
    }
}

fn print_json(value: &impl Serialize) {
    println!(
        "{}",
        serde_json::to_string(value).expect("output serializes")
    );
}

/// One `warning:` line per unknown config key, path and key escaped (spec §4.1, §9.3).
fn config_warnings(path: &Path, unknown_keys: &[String]) -> String {
    let path = printable(&path.display().to_string());
    unknown_keys
        .iter()
        .map(|key| {
            let key = printable(key);
            format!("warning: config file {path}: unknown key `{key}` is ignored\n")
        })
        .collect()
}

/// Writes an error to stderr: the JSON envelope, or `error:` and `hint:` lines.
fn report(err: &Error, json: bool) {
    if json {
        let envelope = ErrorOutput {
            schema_version: SCHEMA_VERSION,
            error: err,
        };
        eprintln!(
            "{}",
            serde_json::to_string(&envelope).expect("errors serialize")
        );
        return;
    }
    eprint!("{}", error_text(err));
}

/// What text mode writes to stderr for an error: an `error:` line, then a `hint:` line. The
/// message, fix and command are each escaped for the terminal (spec §9.3), so outside text
/// cannot add lines or drive the terminal. `details` is never printed.
pub fn error_text(err: &Error) -> String {
    let mut text = format!("error: {}\n", printable(&err.message));
    if let Some(fix) = &err.suggested_fix {
        let fix = printable(fix);
        match &err.suggested_command {
            Some(cmd) => text.push_str(&format!("hint: {fix} Try: {}\n", printable(cmd))),
            None => text.push_str(&format!("hint: {fix}\n")),
        }
    }
    text
}

type Injected = (Box<dyn Clock>, Box<dyn IdGen>);

/// The clock and id generator: the system ones, unless a test-hooks build is steered by
/// `HALI_TEST_NOW` / `HALI_TEST_ID_SEED` (spec §14.2).
#[cfg(not(feature = "test-hooks"))]
fn injected() -> Result<Injected, String> {
    Ok((Box::new(core::SystemClock), Box::new(core::RandomIdGen)))
}

#[cfg(feature = "test-hooks")]
fn injected() -> Result<Injected, String> {
    let clock: Box<dyn Clock> = match env("HALI_TEST_NOW") {
        Some(now) if is_rfc3339_utc(&now) => Box::new(core::FixedClock::new(&now)),
        Some(_) => return Err("HALI_TEST_NOW must look like 2026-10-24T09:30:00Z".to_string()),
        None => Box::new(core::SystemClock),
    };
    let ids: Box<dyn IdGen> = match env("HALI_TEST_ID_SEED") {
        Some(seed) => match seed.parse::<u64>() {
            Ok(seed) => Box::new(core::SeededIdGen::new(seed)),
            Err(_) => return Err("HALI_TEST_ID_SEED must be a decimal u64".to_string()),
        },
        None => Box::new(core::RandomIdGen),
    };
    Ok((clock, ids))
}

/// `YYYY-MM-DDTHH:MM:SSZ` with in-range fields.
#[cfg(feature = "test-hooks")]
fn is_rfc3339_utc(s: &str) -> bool {
    let b = s.as_bytes();
    let num = |from: usize, to: usize| -> Option<u32> {
        b.get(from..to)?.iter().try_fold(0u32, |n, &c| {
            c.is_ascii_digit().then(|| n * 10 + u32::from(c - b'0'))
        })
    };
    let fields = (|| {
        Some((
            num(0, 4)?,
            num(5, 7)?,
            num(8, 10)?,
            num(11, 13)?,
            num(14, 16)?,
            num(17, 19)?,
        ))
    })();
    b.len() == 20
        && [
            (4, b'-'),
            (7, b'-'),
            (10, b'T'),
            (13, b':'),
            (16, b':'),
            (19, b'Z'),
        ]
        .iter()
        .all(|&(i, c)| b[i] == c)
        && matches!(fields, Some((_, mo, d, h, mi, sec))
            if (1..=12).contains(&mo) && (1..=31).contains(&d) && h < 24 && mi < 60 && sec < 60)
}

#[cfg(test)]
mod tests {
    use super::{compact, printable};

    #[test]
    fn compact_uses_the_prefix_table_for_plain_local_names() {
        assert_eq!(compact("<https://w3id.org/hali#ml>"), "hali:ml");
        assert_eq!(
            compact("https://w3id.org/hali#LabelUniqueShape"),
            "hali:LabelUniqueShape"
        );
        assert_eq!(
            compact("<https://w3id.org/hali#a/b>"),
            "<https://w3id.org/hali#a/b>"
        );
        assert_eq!(compact("<http://example.org/x>"), "<http://example.org/x>");
        assert_eq!(compact("\"x\"@en"), "\"x\"@en");
    }

    #[test]
    fn printable_escapes_controls_and_keeps_letters() {
        assert_eq!(
            printable("a\u{1b}b\u{7f}\u{85}\u{202e}\n"),
            "a\\u{1b}b\\u{7f}\\u{85}\\u{202e}\\u{a}"
        );
        assert_eq!(
            printable(
                "\t\r\u{2028}\u{2029}\u{61c}\u{ad}\u{180e}\u{200b}\u{2060}\u{206f}\u{feff}\u{fff9}\u{e0041}"
            ),
            "\\u{9}\\u{d}\\u{2028}\\u{2029}\\u{61c}\\u{ad}\\u{180e}\\u{200b}\\u{2060}\\u{206f}\\u{feff}\\u{fff9}\\u{e0041}"
        );
        let kept = "\u{200c}\u{200d}\u{a0}\u{34f}\u{fe0f}\u{fffd}\u{3164}\u{2065}\u{2070}";
        assert_eq!(printable(kept), kept);
        assert_eq!(printable("café 日本"), "café 日本");
    }
}
