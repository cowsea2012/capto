// Both translations are compiled into the binary. Rust checks the arguments
// of formatted messages on both paths, even when only one locale is in use.
use std::{collections::BTreeMap, env, fs, path::PathBuf};

fn catalog(locale: &str) -> BTreeMap<String, String> {
    let path = format!("locales/{locale}.json");
    println!("cargo:rerun-if-changed={path}");
    serde_json::from_str(&fs::read_to_string(path).expect("read UI catalog")).expect("UI strings")
}
fn main() {
    let en = catalog("en");
    let zh = catalog("zh-Hant");
    assert!(zh.keys().eq(en.keys()), "UI catalog keys differ");
    let mut plain = String::from("macro_rules! tr {\n");
    let mut formatted = String::from("macro_rules! tr_format {\n");
    for (key, text) in &en {
        let other = &zh[key];
        assert!(
            !text.trim().is_empty() && !other.trim().is_empty(),
            "empty UI string: {key}"
        );
        if text == other {
            plain.push_str(&format!("({key:?}) => {{ {text:?} }};\n"));
        } else if text.contains('{') || other.contains('{') {
            formatted.push_str(&format!("({key:?}, $($arg:tt)*) => {{ if crate::chinese() {{ format!({other:?}, $($arg)*) }} else {{ format!({text:?}, $($arg)*) }} }};\n"));
        } else {
            plain.push_str(&format!(
                "({key:?}) => {{ if crate::chinese() {{ {other:?} }} else {{ {text:?} }} }};\n"
            ));
        }
    }
    let source = plain + "}\n" + &formatted + "}\n";
    fs::write(
        PathBuf::from(env::var_os("OUT_DIR").unwrap()).join("messages.rs"),
        source,
    )
    .unwrap();
}
