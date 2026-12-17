// SPDX-License-Identifier: GPL-3.0-only
// Small static Rust test program for Gate 1 (raw syscalls, no libc hook).
use std::fs;
use std::path::Path;
use std::process::Command;

fn main() {
    println!("static-rust: start");
    match fs::read_to_string("/etc/os-release") {
        Ok(s) => println!("static-rust: os-release={}", s.lines().next().unwrap_or("")),
        Err(e) => println!("static-rust: os-release=error:{e}"),
    }
    println!("static-rust: bash={}", Path::new("/usr/bin/bash").exists());
    match Command::new("/bin/true").status() {
        Ok(st) => println!("static-rust: exec-bin-true=ok code={:?}", st.code()),
        Err(e) => println!("static-rust: exec-bin-true=fail err={e}"),
    }
    println!("static-rust: done");
}
