//! 流式加解密测试：整块/流式往返一致性、跨块边界、篡改拒绝、中止清理、FFI ABI。

use cbx_core::format::{
    decrypt_object_bytes, encrypt_object_with, Manifest, DEFAULT_SEG_SIZE, HEADER_LEN,
    WRAPPED_DEK_LEN,
};
use cbx_core::mem::Vmk;
use cbx_core::stream::{
    close, dec_begin, dec_read, enc_begin, enc_finish, enc_update, DecStream, EncStream,
};
use cbx_core::{session, CbxError};
use sha2::{Digest, Sha256};
use std::path::PathBuf;

fn vmk(seed: u8) -> Vmk {
    Vmk::new([seed; 32])
}

fn temp(name: &str) -> PathBuf {
    std::env::temp_dir().join(name)
}

fn small_enc(vmk: &Vmk, plain: &[u8], seg: u32) -> (Vec<u8>, Manifest) {
    let mut out = Vec::new();
    let m = encrypt_object_with(
        vmk,
        &mut &plain[..],
        &mut out,
        Manifest::new("a.bin", "application/octet-stream"),
        seg,
        1_700_000_000,
    )
    .unwrap();
    (out, m)
}

fn sha_hex(data: &[u8]) -> String {
    hex::encode(Sha256::digest(data))
}

// ------------------------- 核心 API：整块/流式往返一致性 -------------------------

#[test]
fn stream_encrypt_whole_decrypt_roundtrip() {
    let k = vmk(31);
    let path = temp("cbx_stream_rt1.cbox");
    let plain: Vec<u8> = (0..(4096 * 2 + 777)).map(|i| (i % 251) as u8).collect();
    let mut s = EncStream::begin(
        &k,
        &path,
        Manifest::new("big.bin", "video/mp4"),
        4096,
        1_700_000_000,
    )
    .unwrap();
    // 乱序分块推入（1 / 4095 / 2 / 8193 / 其余）
    let mut off = 0usize;
    for n in [1usize, 4095, 2, 8193, plain.len()] {
        if off >= plain.len() {
            break;
        }
        let end = (off + n).min(plain.len());
        s.update(&plain[off..end]).unwrap();
        off = end;
    }
    let m = s.finish().unwrap();
    assert_eq!(m.size, plain.len() as u64);
    assert_eq!(m.seg_count, 3);
    assert_eq!(m.plain_sha256, sha_hex(&plain));
    assert_eq!(m.mime, "video/mp4");
    // 整块解密回读：明文与清单完全一致
    let data = std::fs::read(&path).unwrap();
    let (m2, pt) = decrypt_object_bytes(&k, &data).unwrap();
    assert_eq!(pt, plain);
    assert_eq!(m2, m);
    std::fs::remove_file(&path).ok();
}

#[test]
fn whole_encrypt_stream_decrypt_roundtrip() {
    let k = vmk(32);
    let plain: Vec<u8> = (0..9000u32).map(|i| (i % 241) as u8).collect();
    let (ct, m0) = small_enc(&k, &plain, 4096);
    let path = temp("cbx_stream_rt2.cbox");
    std::fs::write(&path, &ct).unwrap();
    let mut d = DecStream::begin(&k, &path).unwrap();
    assert_eq!(d.manifest(), &m0);
    // 7 字节小缓冲逐段边界读出
    let mut out = Vec::new();
    let mut buf = [0u8; 7];
    loop {
        let n = d.read(&mut buf).unwrap();
        if n == 0 {
            break;
        }
        out.extend_from_slice(&buf[..n]);
    }
    assert_eq!(out, plain);
    assert_eq!(d.read(&mut buf).unwrap(), 0); // EOF 幂等
    std::fs::remove_file(&path).ok();
}

#[test]
fn stream_chunk_boundaries() {
    // 默认 1 MiB 段：推入/读出都用刁钻边界（含跨界与整段）
    let k = vmk(33);
    let plain: Vec<u8> =
        (0..(DEFAULT_SEG_SIZE as usize * 2 + 5)).map(|i| (i * 7 % 250) as u8).collect();
    let path = temp("cbx_stream_bound.cbox");
    let mut s = EncStream::begin(&k, &path, Manifest::new("x.bin", ""), DEFAULT_SEG_SIZE, 0).unwrap();
    s.update(&[]).unwrap(); // 空推入 no-op
    let sizes = [
        1usize,
        3,
        4095,
        1,
        DEFAULT_SEG_SIZE as usize - 1,
        DEFAULT_SEG_SIZE as usize + 1,
        999_983,
    ];
    let mut off = 0usize;
    let mut i = 0usize;
    while off < plain.len() {
        let end = (off + sizes[i % sizes.len()]).min(plain.len());
        s.update(&plain[off..end]).unwrap();
        off = end;
        i += 1;
    }
    let m = s.finish().unwrap();
    assert_eq!(m.size, plain.len() as u64);
    assert_eq!(m.seg_count, 3);
    let mut d = DecStream::begin(&k, &path).unwrap();
    let mut out = Vec::new();
    let mut buf = [0u8; 13];
    loop {
        let n = d.read(&mut buf).unwrap();
        if n == 0 {
            break;
        }
        out.extend_from_slice(&buf[..n]);
    }
    assert_eq!(out, plain);
    std::fs::remove_file(&path).ok();
}

#[test]
fn stream_empty_roundtrip() {
    let k = vmk(34);
    let path = temp("cbx_stream_empty.cbox");
    let mut s = EncStream::begin(&k, &path, Manifest::new("empty.txt", "text/plain"), 4096, 0).unwrap();
    s.update(&[]).unwrap();
    let m = s.finish().unwrap();
    assert_eq!(m.size, 0);
    assert_eq!(m.seg_count, 0);
    let mut d = DecStream::begin(&k, &path).unwrap();
    assert_eq!(d.manifest(), &m);
    assert_eq!(d.read(&mut [0u8; 16]).unwrap(), 0); // 空文件首个 read 即 EOF（校验通过）
    assert_eq!(d.read(&mut [0u8; 16]).unwrap(), 0);
    std::fs::remove_file(&path).ok();
}

// ------------------------- 篡改拒绝 -------------------------

#[test]
fn stream_tamper_body_rejected() {
    let k = vmk(35);
    let path = temp("cbx_stream_tamper_body.cbox");
    let plain: Vec<u8> = (0..12_000u32).map(|i| (i % 199) as u8).collect();
    let mut s = EncStream::begin(&k, &path, Manifest::new("t.bin", ""), 4096, 0).unwrap();
    s.update(&plain).unwrap();
    s.finish().unwrap();
    // 翻转正文首段一个 bit：begin（序言）正常，读取时报 Corrupted
    let mut data = std::fs::read(&path).unwrap();
    data[HEADER_LEN + WRAPPED_DEK_LEN + 3] ^= 0x40;
    std::fs::write(&path, &data).unwrap();
    let mut d = DecStream::begin(&k, &path).unwrap();
    let e = d.read(&mut [0u8; 64]).err().unwrap();
    assert_eq!(e.code(), CbxError::Corrupted.code());
    std::fs::remove_file(&path).ok();
}

#[test]
fn stream_tamper_trailer_rejected() {
    let k = vmk(36);
    let path = temp("cbx_stream_tamper_trailer.cbox");
    let mut s = EncStream::begin(&k, &path, Manifest::new("t.bin", ""), 4096, 0).unwrap();
    s.update(b"trailer tamper").unwrap();
    s.finish().unwrap();
    // 翻转尾部清单密文一个 bit（len-10 落在 manifestCt 区）
    let mut data = std::fs::read(&path).unwrap();
    let at = data.len() - 10;
    data[at] ^= 1;
    std::fs::write(&path, &data).unwrap();
    let e = DecStream::begin(&k, &path).err().unwrap();
    assert_eq!(e.code(), CbxError::Corrupted.code());
    std::fs::remove_file(&path).ok();
}

#[test]
fn stream_truncated_rejected() {
    let k = vmk(37);
    let (ct, _) = small_enc(&k, &vec![9u8; 8192], 4096);
    // 场景一：砍掉半个正文段（尾部保留）→ Truncated
    let tlen = u32::from_be_bytes(ct[ct.len() - 8..ct.len() - 4].try_into().unwrap()) as usize;
    let body_end = ct.len() - 8 - tlen;
    let body_len = body_end - HEADER_LEN - WRAPPED_DEK_LEN;
    let mut broken = ct[..HEADER_LEN + WRAPPED_DEK_LEN].to_vec();
    broken.extend_from_slice(
        &ct[HEADER_LEN + WRAPPED_DEK_LEN..HEADER_LEN + WRAPPED_DEK_LEN + body_len / 2],
    );
    broken.extend_from_slice(&ct[body_end..]);
    let p1 = temp("cbx_stream_trunc1.cbox");
    std::fs::write(&p1, &broken).unwrap();
    let e = DecStream::begin(&k, &p1).err().unwrap();
    assert_eq!(e.code(), CbxError::Truncated.code());
    // 场景二：直接砍掉尾部 → begin 时 Truncated
    let p2 = temp("cbx_stream_trunc2.cbox");
    std::fs::write(&p2, &ct[..ct.len() - 6]).unwrap();
    let e = DecStream::begin(&k, &p2).err().unwrap();
    assert_eq!(e.code(), CbxError::Truncated.code());
    std::fs::remove_file(&p1).ok();
    std::fs::remove_file(&p2).ok();
}

#[test]
fn stream_wrong_vmk_rejected() {
    let path = temp("cbx_stream_wrong_vmk.cbox");
    {
        let mut s =
            EncStream::begin(&vmk(38), &path, Manifest::new("w.bin", ""), 4096, 0).unwrap();
        s.update(b"secret").unwrap();
        s.finish().unwrap();
    }
    let e = DecStream::begin(&vmk(39), &path).err().unwrap();
    assert_eq!(e.code(), CbxError::Corrupted.code());
    std::fs::remove_file(&path).ok();
}

// ------------------------- 中止清理与句柄注册表 -------------------------

#[test]
fn stream_abort_removes_partial() {
    let k = vmk(40);
    let path = temp("cbx_stream_abort.cbox");
    let mut s = EncStream::begin(&k, &path, Manifest::new("a.bin", ""), 4096, 0).unwrap();
    s.update(&[1u8; 100]).unwrap();
    assert!(path.exists()); // 半成品已落盘
    s.abort();
    assert!(!path.exists()); // 中止即删除
}

#[test]
fn stream_registry_lifecycle() {
    let h = session::open(vmk(41));
    let path = temp("cbx_stream_registry.cbox");
    let id = enc_begin(h, &path, Manifest::new("r.bin", "")).unwrap();
    enc_update(id, b"hello ").unwrap();
    enc_update(id, b"world").unwrap();
    let m = enc_finish(id).unwrap();
    assert_eq!(m.size, 11);
    // finish 后句柄即失效
    assert_eq!(enc_update(id, b"x").err().unwrap().code(), CbxError::BadSession.code());
    assert_eq!(enc_finish(id).err().unwrap().code(), CbxError::BadSession.code());
    // 解密流读到 EOF（校验通过）后 close 幂等
    let (did, m2) = dec_begin(h, &path).unwrap();
    assert_eq!(m2.size, 11);
    let mut out = [0u8; 4];
    let mut got = Vec::new();
    loop {
        let n = dec_read(did, &mut out).unwrap();
        if n == 0 {
            break;
        }
        got.extend_from_slice(&out[..n]);
    }
    assert_eq!(got, b"hello world");
    close(did);
    close(did);
    close(999_999); // 未知句柄：幂等无害
    assert_eq!(dec_read(did, &mut out).err().unwrap().code(), CbxError::BadSession.code());
    // 方向误用：加密流句柄喂给 dec_*、解密流句柄喂给 enc_* -> Malformed
    let eid = enc_begin(h, &path, Manifest::new("r2.bin", "")).unwrap();
    assert_eq!(dec_read(eid, &mut out).err().unwrap().code(), CbxError::Malformed.code());
    close(eid); // 未 finish 即 close：半成品被删除
    assert!(!path.exists());
    session::close(h);
}

// ------------------------- C ABI（Dart FFI 同款签名） -------------------------

#[test]
fn ffi_stream_encrypt_decrypt_roundtrip() {
    use cbx_core::ffi::*;
    let pass = b"stream-pass";
    let mut mp: *mut u8 = std::ptr::null_mut();
    let mut ml: usize = 0;
    let mut h: u64 = 0;
    assert_eq!(
        unsafe { cbx_create_vault(pass.as_ptr(), pass.len(), 1024, 1, 1, &mut mp, &mut ml, &mut h) },
        0
    );
    unsafe { cbx_free(mp, ml) };

    let plain: Vec<u8> = (0..100_000u32).map(|i| (i % 253) as u8).collect();
    let path = temp("cbx_ffi_stream.cbox");
    let path_s = path.to_str().unwrap();
    let mut st: u64 = 0;
    assert_eq!(
        unsafe {
            cbx_stream_begin_encrypt(
                h,
                path_s.as_ptr(),
                path_s.len(),
                b"a.bin".as_ptr(),
                5,
                std::ptr::null(),
                0,
                &mut st,
            )
        },
        0
    );
    assert_eq!(unsafe { cbx_stream_update(st, plain.as_ptr(), 40_000) }, 0);
    assert_eq!(unsafe { cbx_stream_update(st, plain[40_000..].as_ptr(), 60_000) }, 0);
    assert_eq!(unsafe { cbx_stream_finish(st) }, 0);
    // finish 后句柄失效 = 13
    assert_eq!(unsafe { cbx_stream_update(st, plain.as_ptr(), 1) }, 13);

    let mut dt: u64 = 0;
    let mut total: u64 = 0;
    assert_eq!(
        unsafe { cbx_stream_begin_decrypt(h, path_s.as_ptr(), path_s.len(), &mut dt, &mut total) },
        0
    );
    assert_eq!(total, plain.len() as u64);
    let mut out = vec![0u8; 7777];
    let mut got = Vec::new();
    loop {
        let mut n: usize = 0;
        assert_eq!(unsafe { cbx_stream_read(dt, out.as_mut_ptr(), out.len(), &mut n) }, 0);
        if n == 0 {
            break;
        }
        got.extend_from_slice(&out[..n]);
    }
    assert_eq!(got, plain);
    assert_eq!(unsafe { cbx_stream_close(dt) }, 0);
    assert_eq!(unsafe { cbx_stream_close(dt) }, 0); // 幂等
    assert_eq!(unsafe { cbx_stream_close(999_999) }, 0);
    // 无效句柄 13；cap=0 参数错误 4
    let mut n: usize = 0;
    assert_eq!(unsafe { cbx_stream_read(999_999, out.as_mut_ptr(), out.len(), &mut n) }, 13);
    assert_eq!(unsafe { cbx_stream_read(dt, out.as_mut_ptr(), 0, &mut n) }, 4);
    assert_eq!(unsafe { cbx_close(h) }, 0);
    std::fs::remove_file(&path).ok();
}

#[test]
fn ffi_stream_tamper_rejected() {
    use cbx_core::ffi::*;
    let pass = b"stream-pass-2";
    let mut mp: *mut u8 = std::ptr::null_mut();
    let mut ml: usize = 0;
    let mut h: u64 = 0;
    assert_eq!(
        unsafe { cbx_create_vault(pass.as_ptr(), pass.len(), 1024, 1, 1, &mut mp, &mut ml, &mut h) },
        0
    );
    unsafe { cbx_free(mp, ml) };
    let path = temp("cbx_ffi_stream_tamper.cbox");
    let path_s = path.to_str().unwrap();
    let mut st: u64 = 0;
    assert_eq!(
        unsafe {
            cbx_stream_begin_encrypt(
                h,
                path_s.as_ptr(),
                path_s.len(),
                b"t.bin".as_ptr(),
                5,
                std::ptr::null(),
                0,
                &mut st,
            )
        },
        0
    );
    assert_eq!(unsafe { cbx_stream_update(st, b"abcdef".as_ptr(), 6) }, 0);
    assert_eq!(unsafe { cbx_stream_finish(st) }, 0);
    // 翻转正文首字节
    let mut data = std::fs::read(&path).unwrap();
    data[HEADER_LEN + WRAPPED_DEK_LEN] ^= 0x80;
    std::fs::write(&path, &data).unwrap();
    let mut dt: u64 = 0;
    let mut total: u64 = 0;
    assert_eq!(
        unsafe { cbx_stream_begin_decrypt(h, path_s.as_ptr(), path_s.len(), &mut dt, &mut total) },
        0
    );
    let mut out = [0u8; 64];
    let mut n: usize = 0;
    assert_eq!(unsafe { cbx_stream_read(dt, out.as_mut_ptr(), out.len(), &mut n) }, 6);
    assert_eq!(unsafe { cbx_stream_close(dt) }, 0);
    assert_eq!(unsafe { cbx_close(h) }, 0);
    std::fs::remove_file(&path).ok();
}
