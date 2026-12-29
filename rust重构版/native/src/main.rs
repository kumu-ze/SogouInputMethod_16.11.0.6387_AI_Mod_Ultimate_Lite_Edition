//! One local session per installer. No elevation, listeners or shell commands.
use std::io::{self, BufRead, IsTerminal, Read, Write};

const MAX_LINE: u64 = 16 * 1024 * 1024;

fn main() -> io::Result<()> {
    let mut args = std::env::args_os().skip(1);
    let flag = args.next();
    if flag.as_deref() != Some(std::ffi::OsStr::new("--stdio-v1"))
        || args.next().is_some()
        || io::stdin().is_terminal()
    {
        println!(
            "Sogou R4 transaction engine {} (x64). Start the setup wizard to install.",
            env!("CARGO_PKG_VERSION")
        );
        return Ok(());
    }
    let mut input = io::stdin().lock();
    let mut output = io::stdout().lock();
    let mut row = Vec::new();
    loop {
        row.clear();
        let size = input
            .by_ref()
            .take(MAX_LINE + 1)
            .read_until(b'\n', &mut row)?;
        if size == 0 {
            return Ok(());
        }
        if size as u64 > MAX_LINE || !row.ends_with(b"\n") {
            return Err(io::Error::new(
                io::ErrorKind::InvalidData,
                "invalid request size",
            ));
        }
        writeln!(output, "{}", sg_r4_core::dispatch(&row))?;
        output.flush()?;
    }
}
