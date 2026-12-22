//! Pass the target triple to the crate, so that a run can record it.

fn main() {
    println!("cargo::rerun-if-changed=build.rs");
    let target = std::env::var("TARGET").expect("Cargo sets TARGET for build scripts");
    println!("cargo::rustc-env=AITHER_PLATFORM={target}");
}
