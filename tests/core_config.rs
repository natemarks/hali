//! Goal tests for unknown config keys at the `core` seam (#190, spec §4.1): `core` returns the
//! unknown keys in `Config::unknown_keys` (display names, unescaped, sorted) and prints nothing.

#[cfg(feature = "goal")]
mod goal {
    use hali::core::config::parse;
    use std::path::Path;

    fn unknown(text: &str) -> Vec<String> {
        parse(text, Path::new("config.toml"))
            .unwrap_or_else(|e| panic!("{text:?}: {}", e.message))
            .unknown_keys
    }

    // criterion 1
    #[test]
    fn open_unknown_key_is_reported() {
        let text = "[open]\neditors = [\"text/html\"]\n";
        assert_eq!(unknown(text), ["[open] editors"]);
    }

    // criterion 2: every table and the top level, sorted; an unknown (sub-)table is one entry
    // and is not looked into.
    #[test]
    fn unknown_keys_in_every_table() {
        let text = r#"
zeta = 1
alpha = 2

[user]
nick = "x"

[vocabulary]
lang = "en"

[files]
directory = "x"

[open]
editors = []

[scan]
excludes = []

[scan.extra]
a = 1
b = 2

[extra.deeper]
c = 3
"#;
        assert_eq!(
            unknown(text),
            [
                "[files] directory",
                "[open] editors",
                "[scan] excludes",
                "[scan] extra",
                "[user] nick",
                "[vocabulary] lang",
                "alpha",
                "extra",
                "zeta",
            ]
        );
    }

    // criterion 3 (guard)
    #[test]
    fn known_keys_report_nothing() {
        let text = r#"
[user]
name = "Nate"

[vocabulary]
language = "en"

[files]
dir = "~/Documents/hali"

[open]
editor = ["text/html"]
system = ["text/csv"]

[scan]
exclude = ["*.tmp"]
include_hidden = false
max_size = "1GiB"
"#;
        assert_eq!(unknown(text), Vec::<String>::new());
        assert_eq!(unknown(""), Vec::<String>::new());
    }
}
