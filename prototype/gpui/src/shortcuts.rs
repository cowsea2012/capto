// Keep button hints and editor key dispatch on the same bindings. First entry
// for each command is its canonical shortcut. Other entries are aliases.
use super::{
    Cmd::{self, *},
    Tool::*,
    session::{NativeAction as N, Preferences},
};

const COMMAND: &[(&str, Cmd)] = &[
    ("c", CopyObject),
    ("v", Paste),
    ("d", Duplicate),
    ("z", Undo),
    ("s", Save),
    ("e", ExportCurrent),
    ("o", Open),
    ("n", New),
    ("+", Plus),
    ("=", Plus),
    ("-", Minus),
    ("9", Fit),
    ("0", Actual),
    #[cfg(windows)]
    ("w", Native(N::Hide)),
    #[cfg(windows)]
    (",", Native(N::Settings)),
    ("1", Actual),
    ("y", Redo),
];
const SHIFT_COMMAND: &[(&str, Cmd)] = &[("s", Save), ("c", Copy), ("v", PasteImage), ("z", Redo)];
const PLAIN: &[(&str, Cmd)] = &[
    ("a", Pick(Arrow)),
    ("t", Pick(Text)),
    ("v", Pick(Select)),
    ("r", Pick(Rectangle)),
    ("e", Pick(Ellipse)),
    ("l", Pick(Line)),
    ("p", Pick(Pen)),
    ("h", Pick(Highlight)),
    ("m", Pick(Pixelate)),
    ("c", Pick(Crop)),
    ("backspace", Delete),
    ("delete", Delete),
    ("left", Move(-1, 0)),
    ("right", Move(1, 0)),
    ("up", Move(0, -1)),
    ("down", Move(0, 1)),
    ("escape", Cancel),
    ("enter", Commit),
];

pub fn command(key: &str, primary: bool, shift: bool) -> Option<Cmd> {
    let find = |bindings: &[(&str, Cmd)]| {
        bindings
            .iter()
            .find(|(k, _)| *k == key)
            .map(|(_, cmd)| *cmd)
    };
    if primary {
        if shift && let Some(cmd) = find(SHIFT_COMMAND) {
            return Some(cmd);
        }
        find(COMMAND)
    } else {
        find(PLAIN)
    }
}
pub fn tool_label(key: &str, primary: bool, modifiers: gpui::Modifiers) -> String {
    let mut label = String::new();
    #[cfg(windows)]
    let prefixes = [
        (primary, "Ctrl+"),
        (modifiers.alt, "Alt+"),
        (modifiers.shift, "Shift+"),
    ];
    #[cfg(target_os = "macos")]
    let prefixes = [
        (modifiers.control, "⌃"),
        (modifiers.alt, "⌥"),
        (modifiers.shift, "⇧"),
        (primary, "⌘"),
    ];
    for (pressed, symbol) in prefixes {
        if pressed {
            label.push_str(symbol);
        }
    }
    label.push_str(&key.to_uppercase());
    label
}
impl Preferences {
    pub fn editor_command(
        &self,
        key: &str,
        primary: bool,
        modifiers: gpui::Modifiers,
    ) -> Option<Cmd> {
        #[cfg(windows)]
        if primary && modifiers.alt && !modifiers.shift && matches!(key, "2" | "3") {
            return match key {
                "2" => Some(Native(N::Shot("display", false))),
                "3" => Some(Native(N::Shot("window", false))),
                _ => None,
            };
        }
        let fallback = command(key, primary, modifiers.shift);
        if !self.tool_keys.is_empty() {
            let label = tool_label(key, primary, modifiers);
            if let Some((tool, _)) = self.tool_keys.iter().find(|(_, k)| *k == label) {
                return Some(Pick(*tool));
            }
            if let Some(Pick(tool)) = fallback
                && self.tool_keys.iter().any(|(t, _)| *t == tool)
            {
                return None;
            }
        }
        fallback
    }
    pub fn global_label(&self, index: usize) -> Option<String> {
        let letter = &self.keys[index];
        if letter.is_empty() {
            return None;
        }
        if cfg!(windows) && letter.contains('+') {
            return Some(letter.clone());
        }
        Some(if cfg!(target_os = "macos") {
            format!(tr!("key.global_mac"), letter)
        } else {
            format!(tr!("key.global_ctrl"), letter)
        })
    }
    pub fn hint(&self, cmd: Cmd) -> Option<String> {
        if self.hide_shortcuts {
            return None;
        }
        if let Pick(tool) = cmd
            && let Some((_, key)) = self.tool_keys.iter().find(|(t, _)| *t == tool)
        {
            return Some(key.clone());
        }
        match cmd {
            Native(N::Shot("region", true)) => return self.global_label(0),
            Native(N::Stop) => return self.global_label(1),
            _ => {}
        }
        let mac = cfg!(target_os = "macos");
        for (bindings, prefix) in [
            (
                SHIFT_COMMAND,
                if mac {
                    tr!("key.shift_mac")
                } else {
                    tr!("key.shift_ctrl")
                },
            ),
            (COMMAND, if mac { tr!("key.mac") } else { tr!("key.ctrl") }),
            (PLAIN, ""),
        ] {
            if let Some((key, _)) = bindings.iter().find(|(_, c)| *c == cmd) {
                let key = match *key {
                    "escape" => tr!("key.escape").into(),
                    "enter" => if mac {
                        tr!("key.return_mac")
                    } else {
                        tr!("key.enter")
                    }
                    .into(),
                    "backspace" => if mac {
                        tr!("key.backspace")
                    } else {
                        tr!("key.delete")
                    }
                    .into(),
                    "-" => tr!("view.minus").into(),
                    key => key.to_uppercase(),
                };
                if matches!(cmd, Pick(_)) && self.tool_keys.iter().any(|(_, k)| *k == key) {
                    return None;
                }
                return Some(format!("{prefix}{key}"));
            }
        }
        None
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn file_and_view_keys() {
        let p = Preferences {
            tool_keys: vec![(Arrow, "R".into())],
            ..Default::default()
        };
        assert_eq!(
            p.editor_command("r", false, Default::default()),
            Some(Pick(Arrow))
        );
        assert_eq!(p.hint(Pick(Rectangle)), None);
        assert_eq!(p.editor_command("a", false, Default::default()), None);
        assert_eq!(p.hint(Pick(Arrow)).as_deref(), Some("R"));
        assert_eq!(command("e", true, false), Some(ExportCurrent));
        assert_eq!(command("e", false, false), Some(Pick(Ellipse)));
        assert_eq!(command("s", true, true), Some(Save));
        assert_eq!(command("0", true, false), Some(Actual));
        assert_eq!(command("9", true, false), Some(Fit));
        assert_eq!(
            Preferences::default().hint(ExportCurrent).as_deref(),
            Some(if cfg!(windows) { "Ctrl+E" } else { "⌘E" })
        );
    }
    #[test]
    fn labels_follow_active_bindings_and_survive_preferences_upgrade() {
        let mut p: Preferences =
            serde_json::from_str(r#"{"keys":["K",""],"folder":null,"no_shadow":true}"#).unwrap();
        let capture = Native(N::Shot("region", true));
        assert!(p.hint(capture).unwrap().ends_with('K'));
        assert!(p.hint(Native(N::Shot("region", false))).is_none());
        assert!(p.hint(Native(N::Stop)).is_none());
        assert!(p.hint(Pick(RoundedRectangle)).is_none());
        assert!(command("v", true, true) == Some(PasteImage));
        assert!(command("v", true, false) == Some(Paste));
        assert!(command("v", false, false) == Some(Pick(Select)));
        assert!(command("z", true, true) == Some(Redo));
        if cfg!(target_os = "macos") {
            assert_eq!(p.hint(Copy).as_deref(), Some("⇧⌘C"))
        }
        p.keys[0] = "B".into();
        assert!(p.hint(capture).unwrap().ends_with('B'));
        p.hide_shortcuts = true;
        let restored: Preferences =
            serde_json::from_slice(&serde_json::to_vec(&p).unwrap()).unwrap();
        assert!(
            restored.no_shadow && restored.hint(capture).is_none() && restored.hint(Undo).is_none()
        );
        assert!(command("z", true, false) == Some(Undo));
    }
}

#[cfg(all(windows, test))]
#[test]
fn windows_tool_keys_persist_without_shadowing_export_or_capture() {
    let prefs = Preferences {
        tool_keys: vec![(Arrow, "E".into())],
        ..Default::default()
    };
    let p: Preferences = serde_json::from_slice(&serde_json::to_vec(&prefs).unwrap()).unwrap();
    assert_eq!(
        p.editor_command("e", false, Default::default()),
        Some(Pick(Arrow))
    );
    let m = gpui::Modifiers {
        control: true,
        ..Default::default()
    };
    assert_eq!(p.editor_command("e", true, m), Some(ExportCurrent));
    assert_eq!(
        p.editor_command("2", true, gpui::Modifiers { alt: true, ..m }),
        Some(Native(N::Shot("display", false)))
    );
    assert_eq!(p.hint(Pick(Ellipse)), None);
    assert_eq!(p.hint(Pick(Arrow)).as_deref(), Some("E"));
}
