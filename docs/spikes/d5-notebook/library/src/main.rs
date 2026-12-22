//! `d5-library CELLS.rs`: run the cells through `evcxr::EvalContext`.
use std::time::Instant;

fn main() -> Result<(), Box<dyn std::error::Error>> {
    // The code of the cells runs in a child: a copy of this same program.
    evcxr::runtime_hook();
    let path = std::env::args().nth(1).expect("expected a file of cells");
    let root = std::env::current_dir()?.display().to_string();
    let text = std::fs::read_to_string(path)?.replace("$ROOT", &root);
    let (mut context, outputs) = evcxr::CommandContext::new()?;
    // `execute` returns only once somebody has read the output.
    std::thread::spawn(move || {
        for line in outputs.stdout {
            println!("    {line}");
        }
    });
    for cell in text.split("// %% ").skip(1) {
        let (title, code) = cell.split_once('\n').unwrap();
        let start = Instant::now();
        let result = context.execute(code);
        let seconds = start.elapsed().as_secs_f64();
        let ok = if result.is_ok() { "ok" } else { "error" };
        println!("{title},{ok},{seconds:.3}");
        if let Err(error) = result {
            println!("    {error}");
        }
    }
    Ok(())
}
