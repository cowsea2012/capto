// Resolve literals before rustc checks format strings. Missing keys, incompatible
// placeholders and untranslated keys in an additional locale fail the build.
use std::{collections::BTreeMap, env, fs, path::PathBuf};

fn catalog(locale: &str) -> BTreeMap<String, String> {
    let path = format!("locales/{locale}.json");
    println!("cargo:rerun-if-changed={path}");
    serde_json::from_str(&fs::read_to_string(path).expect("read UI catalog")).expect("UI strings")
}
fn main() {
    println!("cargo:rerun-if-env-changed=CAPTO_LOCALE");
    let locale = env::var("CAPTO_LOCALE").unwrap_or_else(|_| "zh-Hant".into());
    assert!(
        locale
            .chars()
            .all(|c| c.is_ascii_alphanumeric() || c == '-')
    );
    let strings = catalog(&locale);
    if locale != "zh-Hant" {
        assert!(
            strings.keys().eq(catalog("zh-Hant").keys()),
            "UI catalog keys differ"
        );
    }
    let mut source = String::from("macro_rules! tr {\n");
    for (key, text) in strings {
        assert!(!text.trim().is_empty(), "empty UI string: {key}");
        source.push_str(&format!("({key:?}) => {{ {text:?} }};\n"));
    }
    source.push_str("}\n");
    fs::write(
        PathBuf::from(env::var_os("OUT_DIR").unwrap()).join("messages.rs"),
        source,
    )
    .unwrap();
}
