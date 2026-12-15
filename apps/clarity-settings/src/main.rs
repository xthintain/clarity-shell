//! Clarity Settings (scaffold for T001; full implementation lands in T006).

fn main() {
    clarity_common::init_env();

    // Touch every declared dependency so this scaffold compiles with zero
    // unused-crate-dependency warnings before Wave 2 fills in the app.
    let _common = std::any::type_name::<clarity_common::theme::ThemeVariant>();
    let _gtk = std::any::type_name::<gtk4::Window>();
    let _adw = std::any::type_name::<libadwaita::Application>();
    let _serde = std::any::type_name::<serde::de::IgnoredAny>();
    let _json = serde_json::Value::Null;
    let _libc = std::any::type_name::<libc::pid_t>();
}
