//! The `eikogram` binary: argument parsing and exit codes. All validation
//! and rendering lives in the library so it is testable without a process.

use std::process::ExitCode;

use eikogram_cli::{
    exit_code, render_formats_json, render_formats_text, render_profiles_json,
    render_profiles_text, render_validate_json, render_validate_text, validate_bytes, FileReport,
};

const USAGE: &str = "\
eikogram — validate vector graphics files (SVG, PDF, CGM, EMF, PostScript)

USAGE:
  eikogram validate FILE... [--profile NAME] [--json]
  eikogram formats [--json]
  eikogram profiles [--json]
  eikogram --version
  eikogram --help

EXIT CODES:
  0  every file validated conformant (warnings do not fail a file)
  1  at least one file is nonconformant
  2  the command could not validate: usage error, unreadable file,
     undetected format, unknown profile, or no Rust validator for the format";

fn main() -> ExitCode {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let Some(command) = args.first().map(String::as_str) else {
        eprintln!("{USAGE}");
        return ExitCode::from(2);
    };
    match command {
        "--version" | "-V" | "version" => {
            println!("eikogram {}", env!("CARGO_PKG_VERSION"));
            ExitCode::SUCCESS
        }
        "--help" | "-h" | "help" => {
            println!("{USAGE}");
            ExitCode::SUCCESS
        }
        "formats" => run_info(&args[1..], InfoKind::Formats),
        "profiles" => run_info(&args[1..], InfoKind::Profiles),
        "validate" => run_validate(&args[1..]),
        other => {
            eprintln!("eikogram: unknown command `{other}`\n\n{USAGE}");
            ExitCode::from(2)
        }
    }
}

#[derive(Clone, Copy)]
enum InfoKind {
    Formats,
    Profiles,
}

fn run_info(args: &[String], kind: InfoKind) -> ExitCode {
    let mut json = false;
    for arg in args {
        match arg.as_str() {
            "--json" => json = true,
            "--help" | "-h" => {
                println!("{USAGE}");
                return ExitCode::SUCCESS;
            }
            other => {
                eprintln!("eikogram: unknown option `{other}`");
                return ExitCode::from(2);
            }
        }
    }
    let text = match (kind, json) {
        (InfoKind::Formats, false) => render_formats_text(),
        (InfoKind::Formats, true) => render_formats_json(),
        (InfoKind::Profiles, false) => render_profiles_text(),
        (InfoKind::Profiles, true) => render_profiles_json(),
    };
    println!("{}", text.trim_end());
    ExitCode::SUCCESS
}

fn run_validate(args: &[String]) -> ExitCode {
    let mut files: Vec<String> = Vec::new();
    let mut profile: Option<String> = None;
    let mut json = false;
    let mut iter = args.iter();
    while let Some(arg) = iter.next() {
        match arg.as_str() {
            "--json" => json = true,
            "--help" | "-h" => {
                println!("{USAGE}");
                return ExitCode::SUCCESS;
            }
            "--profile" => match iter.next() {
                Some(value) => profile = Some(value.clone()),
                None => {
                    eprintln!("eikogram: --profile requires a value");
                    return ExitCode::from(2);
                }
            },
            _ if arg.starts_with("--profile=") => {
                profile = Some(arg["--profile=".len()..].to_string());
            }
            _ if arg.starts_with('-') && arg != "-" => {
                eprintln!("eikogram: unknown option `{arg}`");
                return ExitCode::from(2);
            }
            _ => files.push(arg.clone()),
        }
    }
    if files.is_empty() {
        eprintln!("eikogram: no files given\n\n{USAGE}");
        return ExitCode::from(2);
    }

    let reports: Vec<FileReport> = files
        .iter()
        .map(|path| match std::fs::read(path) {
            Ok(bytes) => validate_bytes(path, &bytes, profile.as_deref()),
            Err(error) => FileReport::error(
                path,
                None,
                profile.clone(),
                format!("cannot read file: {error}"),
            ),
        })
        .collect();

    if json {
        println!("{}", render_validate_json(&reports));
    } else {
        print!("{}", render_validate_text(&reports));
    }
    ExitCode::from(exit_code(&reports))
}
