//! M0 benchmark: stream-encrypt/decrypt N MiB with 1 MiB segments and report throughput.
//! Usage: cargo run --release --bin cbx_bench -- [size_mib]

use cbx_core::format::{decrypt_object, encrypt_object, Manifest};
use cbx_core::mem::Vmk;
use std::fs::File;
use std::io::{self, BufReader, BufWriter, Read, Write};
use std::time::Instant;

struct PatternReader {
    remaining: u64,
    pos: u64,
}

impl Read for PatternReader {
    fn read(&mut self, buf: &mut [u8]) -> io::Result<usize> {
        if self.remaining == 0 {
            return Ok(0);
        }
        let n = (buf.len() as u64).min(self.remaining).min(64 * 1024) as usize;
        for (i, b) in buf[..n].iter_mut().enumerate() {
            *b = ((self.pos + i as u64).wrapping_mul(2654435761) >> 24) as u8;
        }
        self.pos += n as u64;
        self.remaining -= n as u64;
        Ok(n)
    }
}

struct Sink {
    bytes: u64,
}

impl Write for Sink {
    fn write(&mut self, buf: &[u8]) -> io::Result<usize> {
        self.bytes += buf.len() as u64;
        Ok(buf.len())
    }
    fn flush(&mut self) -> io::Result<()> {
        Ok(())
    }
}

fn main() {
    let size_mib: u64 = std::env::args()
        .nth(1)
        .and_then(|s| s.parse().ok())
        .unwrap_or(256);
    let total = size_mib * 1024 * 1024;
    let tmp = std::env::temp_dir().join("cbx_bench_object.cbox");
    let vmk = Vmk::new([7u8; 32]);

    let mut src = PatternReader { remaining: total, pos: 0 };
    let file = File::create(&tmp).expect("create temp");
    let mut w = BufWriter::with_capacity(1 << 20, file);
    let t0 = Instant::now();
    let mut manifest = Manifest::new("bench.bin", "application/octet-stream");
    manifest.size = 0;
    let m = encrypt_object(&vmk, &mut src, &mut w, manifest).expect("encrypt");
    drop(w);
    let enc_secs = t0.elapsed().as_secs_f64();
    assert_eq!(m.size, total);

    let file = File::open(&tmp).expect("open temp");
    let mut r = BufReader::with_capacity(1 << 20, file);
    let mut sink = Sink { bytes: 0 };
    let t1 = Instant::now();
    let d = decrypt_object(&vmk, &mut r, &mut sink).expect("decrypt");
    let dec_secs = t1.elapsed().as_secs_f64();
    assert_eq!(d.manifest.size, total);
    assert_eq!(sink.bytes, total);

    let _ = std::fs::remove_file(&tmp);
    println!(
        "size={}MiB segSize=1MiB segments={} encrypt={:.2}s ({:.1} MiB/s) decrypt={:.2}s ({:.1} MiB/s)",
        size_mib,
        m.seg_count,
        enc_secs,
        size_mib as f64 / enc_secs,
        dec_secs,
        size_mib as f64 / dec_secs
    );
}
