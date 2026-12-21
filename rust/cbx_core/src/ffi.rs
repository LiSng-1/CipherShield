//! C ABI for Dart FFI. Every entry point catches panics.

use crate::error::{CbxError, Result};
use crate::format::{self, Manifest};
use crate::session::{self, Origin};
use crate::vault::{HardwareSlot, LockShortcut, VaultMeta, META_SCHEMA_V2};
use std::panic::{catch_unwind, AssertUnwindSafe};
use std::slice;

fn guard(f: impl FnOnce() -> Result<()>) -> i32 {
    match catch_unwind(AssertUnwindSafe(f)) {
        Ok(Ok(())) => 0,
        Ok(Err(e)) => e.code(),
        Err(_) => 99,
    }
}

#[no_mangle]
pub extern "C" fn cbx_version() -> u32 {
    0x0002_0000
}

#[no_mangle]
pub extern "C" fn cbx_session_count() -> u32 {
    session::active_count() as u32
}

/// Unlock a legacy v1 vault.meta with password -> opaque handle.
/// Returns 0 ok, 9 duress, 16 delete, 8 bad password, 17 hardware-required for a
/// v2 meta, other = error code.
#[no_mangle]
pub unsafe extern "C" fn cbx_unlock(
    meta_ptr: *const u8,
    meta_len: usize,
    pass_ptr: *const u8,
    pass_len: usize,
    out_handle: *mut u64,
) -> i32 {
    guard(|| {
        if meta_ptr.is_null() || pass_ptr.is_null() || out_handle.is_null() {
            return Err(CbxError::Malformed);
        }
        let meta_bytes = slice::from_raw_parts(meta_ptr, meta_len);
        let pass_bytes = slice::from_raw_parts(pass_ptr, pass_len);
        let meta_str = std::str::from_utf8(meta_bytes).map_err(|_| CbxError::Meta("utf8".into()))?;
        let pass = std::str::from_utf8(pass_bytes).map_err(|_| CbxError::BadPassword)?;
        let meta = VaultMeta::from_json(meta_str)?;
        let vmk = meta.unlock(pass)?;
        let fp = meta.slot_fingerprint(Origin::Password);
        let h = session::open_with(vmk, Origin::Password, &meta.vault_id, fp);
        *out_handle = h;
        Ok(())
    })
}

/// Close a session handle: drops its VMK and stops every loopback service
/// started through it (joining the service threads and wiping their plaintext
/// segment caches) before returning 0.
#[no_mangle]
pub unsafe extern "C" fn cbx_close(handle: u64) -> i32 {
    if session::close(handle) {
        0
    } else {
        CbxError::BadSession.code()
    }
}

/// Encrypt a plaintext buffer into a freshly allocated CBOX object.
/// Caller must release `out_ptr` with `cbx_free(out_ptr, out_len)`.
#[no_mangle]
pub unsafe extern "C" fn cbx_encrypt_bytes(
    handle: u64,
    name_ptr: *const u8,
    name_len: usize,
    in_ptr: *const u8,
    in_len: usize,
    out_ptr: *mut *mut u8,
    out_len: *mut usize,
) -> i32 {
    guard(|| {
        if name_ptr.is_null() || out_ptr.is_null() || out_len.is_null() || (in_ptr.is_null() && in_len > 0) {
            return Err(CbxError::Malformed);
        }
        let name = std::str::from_utf8(slice::from_raw_parts(name_ptr, name_len))
            .map_err(|_| CbxError::Malformed)?;
        let plain = if in_len == 0 { &[][..] } else { slice::from_raw_parts(in_ptr, in_len) };
        let (bytes, _m) = session::with_vmk(handle, |vmk| {
            format::encrypt_object_bytes(vmk, plain, Manifest::new(name, "application/octet-stream"))
        })?;
        let mut boxed = bytes.into_boxed_slice();
        let len = boxed.len();
        let ptr = boxed.as_mut_ptr();
        std::mem::forget(boxed);
        *out_ptr = ptr;
        *out_len = len;
        Ok(())
    })
}

/// Decrypt a CBOX buffer; returns plaintext bytes in a freshly allocated buffer.
#[no_mangle]
pub unsafe extern "C" fn cbx_decrypt_bytes(
    handle: u64,
    in_ptr: *const u8,
    in_len: usize,
    out_ptr: *mut *mut u8,
    out_len: *mut usize,
) -> i32 {
    guard(|| {
        if in_ptr.is_null() || out_ptr.is_null() || out_len.is_null() {
            return Err(CbxError::Malformed);
        }
        let data = slice::from_raw_parts(in_ptr, in_len);
        let (_m, plain) = session::with_vmk(handle, |vmk| format::decrypt_object_bytes(vmk, data))?;
        let mut boxed = plain.into_boxed_slice();
        let len = boxed.len();
        let ptr = boxed.as_mut_ptr();
        std::mem::forget(boxed);
        *out_ptr = ptr;
        *out_len = len;
        Ok(())
    })
}

#[no_mangle]
pub unsafe extern "C" fn cbx_free(ptr: *mut u8, len: usize) {
    if ptr.is_null() {
        return;
    }
    let _ = Vec::from_raw_parts(ptr, len, len);
}

// ------------------------- M1 additions: vault creation / recovery / meta ops -------------------------

unsafe fn write_out(mut boxed: Box<[u8]>, out_ptr: *mut *mut u8, out_len: *mut usize) {
    let len = boxed.len();
    let ptr = boxed.as_mut_ptr();
    std::mem::forget(boxed);
    *out_ptr = ptr;
    *out_len = len;
}

/// Create a fresh vault: returns vault.meta JSON + session handle.
/// KDF params are passed explicitly so the Dart layer can apply calibration tiers.
#[no_mangle]
pub unsafe extern "C" fn cbx_create_vault(
    pass_ptr: *const u8,
    pass_len: usize,
    m_kib: u32,
    t: u32,
    p: u32,
    out_meta_ptr: *mut *mut u8,
    out_meta_len: *mut usize,
    out_handle: *mut u64,
) -> i32 {
    guard(|| {
        if pass_ptr.is_null() || out_meta_ptr.is_null() || out_meta_len.is_null() || out_handle.is_null() {
            return Err(CbxError::Malformed);
        }
        let pass = std::str::from_utf8(slice::from_raw_parts(pass_ptr, pass_len))
            .map_err(|_| CbxError::Meta("utf8".into()))?;
        let params = crate::kdf::KdfParams { m_kib, t, p };
        let (meta, vmk) = crate::vault::create_vault(pass, params)?;
        let fp = meta.slot_fingerprint(Origin::Password);
        let json = meta.to_json()?;
        let handle = session::open_with(vmk, Origin::Password, &meta.vault_id, fp);
        *out_handle = handle;
        write_out(json.into_bytes().into_boxed_slice(), out_meta_ptr, out_meta_len);
        Ok(())
    })
}

/// Generate a 256-bit recovery key (8 x 8 uppercase hex, dash-separated).
#[no_mangle]
pub unsafe extern "C" fn cbx_recovery_generate(out_ptr: *mut *mut u8, out_len: *mut usize) -> i32 {
    guard(|| {
        if out_ptr.is_null() || out_len.is_null() {
            return Err(CbxError::Malformed);
        }
        let key = crate::vault::generate_recovery_key()?;
        write_out(key.into_bytes().into_boxed_slice(), out_ptr, out_len);
        Ok(())
    })
}

/// Add / replace the recovery slot in vault.meta (caller persists returned JSON).
/// Ownership: the session VMK must belong to the target meta (same `vault_id`
/// and still the exact password/recovery slot this session was opened from),
/// otherwise `Corrupted` (6); bad/closed handle is `BadSession` (13).
#[no_mangle]
pub unsafe extern "C" fn cbx_meta_add_recovery(
    handle: u64,
    meta_ptr: *const u8,
    meta_len: usize,
    key_ptr: *const u8,
    key_len: usize,
    out_meta_ptr: *mut *mut u8,
    out_meta_len: *mut usize,
) -> i32 {
    guard(|| {
        if meta_ptr.is_null() || key_ptr.is_null() || out_meta_ptr.is_null() || out_meta_len.is_null() {
            return Err(CbxError::Malformed);
        }
        let meta_str = std::str::from_utf8(slice::from_raw_parts(meta_ptr, meta_len))
            .map_err(|_| CbxError::Meta("utf8".into()))?;
        let key = std::str::from_utf8(slice::from_raw_parts(key_ptr, key_len))
            .map_err(|_| CbxError::BadPassword)?;
        // Recovery is format-identical for v1/v2 and must never be blocked by a
        // damaged hardware slot: lenient parse (schema 1/2 only).
        let mut meta = VaultMeta::from_json_lenient(meta_str)?;
        let vault_id = meta.vault_id.clone();
        let fp_pw = meta.slot_fingerprint(Origin::Password);
        let fp_rec = meta.slot_fingerprint(Origin::Recovery);
        let json = session::with_vmk_checked(
            handle,
            &vault_id,
            |origin| match origin {
                Origin::Password => fp_pw,
                Origin::Recovery => fp_rec,
            },
            None,
            |vmk| {
                meta.add_recovery_slot(vmk, key)?;
                meta.to_json()
            },
        )?;
        write_out(json.into_bytes().into_boxed_slice(), out_meta_ptr, out_meta_len);
        Ok(())
    })
}

/// Unlock with a recovery key (returns opaque session handle).
#[no_mangle]
pub unsafe extern "C" fn cbx_unlock_with_recovery(
    meta_ptr: *const u8,
    meta_len: usize,
    key_ptr: *const u8,
    key_len: usize,
    out_handle: *mut u64,
) -> i32 {
    guard(|| {
        if meta_ptr.is_null() || key_ptr.is_null() || out_handle.is_null() {
            return Err(CbxError::Malformed);
        }
        let meta_str = std::str::from_utf8(slice::from_raw_parts(meta_ptr, meta_len))
            .map_err(|_| CbxError::Meta("utf8".into()))?;
        let key = std::str::from_utf8(slice::from_raw_parts(key_ptr, key_len))
            .map_err(|_| CbxError::BadPassword)?;
        // Lenient parse: the recovery slot never depends on H / hardware_slot.
        let meta = VaultMeta::from_json_lenient(meta_str)?;
        let vmk = meta.unlock_with_recovery(key)?;
        let fp = meta.slot_fingerprint(Origin::Recovery);
        let h = session::open_with(vmk, Origin::Recovery, &meta.vault_id, fp);
        *out_handle = h;
        Ok(())
    })
}

/// Set the duress password verifier (returns updated meta JSON).
#[no_mangle]
pub unsafe extern "C" fn cbx_meta_set_duress(
    meta_ptr: *const u8,
    meta_len: usize,
    duress_ptr: *const u8,
    duress_len: usize,
    out_meta_ptr: *mut *mut u8,
    out_meta_len: *mut usize,
) -> i32 {
    guard(|| {
        if meta_ptr.is_null() || duress_ptr.is_null() || out_meta_ptr.is_null() || out_meta_len.is_null() {
            return Err(CbxError::Malformed);
        }
        let meta_str = std::str::from_utf8(slice::from_raw_parts(meta_ptr, meta_len))
            .map_err(|_| CbxError::Meta("utf8".into()))?;
        let duress = std::str::from_utf8(slice::from_raw_parts(duress_ptr, duress_len))
            .map_err(|_| CbxError::Meta("utf8".into()))?;
        let mut meta = VaultMeta::from_json(meta_str)?;
        meta.set_duress(duress)?;
        let json = meta.to_json()?;
        write_out(json.into_bytes().into_boxed_slice(), out_meta_ptr, out_meta_len);
        Ok(())
    })
}

/// Remove the duress verifier (returns updated meta JSON). Does not alter the
/// password/recovery slots or VMK, and never creates a session.
#[no_mangle]
pub unsafe extern "C" fn cbx_meta_clear_duress(
    meta_ptr: *const u8,
    meta_len: usize,
    out_meta_ptr: *mut *mut u8,
    out_meta_len: *mut usize,
) -> i32 {
    guard(|| {
        if meta_ptr.is_null() || out_meta_ptr.is_null() || out_meta_len.is_null() {
            return Err(CbxError::Malformed);
        }
        let meta_str = std::str::from_utf8(slice::from_raw_parts(meta_ptr, meta_len))
            .map_err(|_| CbxError::Meta("utf8".into()))?;
        let mut meta = VaultMeta::from_json_lenient(meta_str)?;
        meta.clear_duress();
        let json = meta.to_json()?;
        write_out(json.into_bytes().into_boxed_slice(), out_meta_ptr, out_meta_len);
        Ok(())
    })
}

/// Set the delete-password verifier (returns updated meta JSON). The caller
/// (Dart) is responsible for executing full account destruction on unlock code 16.
#[no_mangle]
pub unsafe extern "C" fn cbx_meta_set_delete(
    meta_ptr: *const u8,
    meta_len: usize,
    delete_ptr: *const u8,
    delete_len: usize,
    out_meta_ptr: *mut *mut u8,
    out_meta_len: *mut usize,
) -> i32 {
    guard(|| {
        if meta_ptr.is_null() || delete_ptr.is_null() || out_meta_ptr.is_null() || out_meta_len.is_null() {
            return Err(CbxError::Malformed);
        }
        let meta_str = std::str::from_utf8(slice::from_raw_parts(meta_ptr, meta_len))
            .map_err(|_| CbxError::Meta("utf8".into()))?;
        let delete = std::str::from_utf8(slice::from_raw_parts(delete_ptr, delete_len))
            .map_err(|_| CbxError::Meta("utf8".into()))?;
        let mut meta = VaultMeta::from_json(meta_str)?;
        meta.set_delete(delete)?;
        let json = meta.to_json()?;
        write_out(json.into_bytes().into_boxed_slice(), out_meta_ptr, out_meta_len);
        Ok(())
    })
}

/// Remove the delete-password verifier (returns updated meta JSON). Does not
/// alter data, keys, or any other slot.
#[no_mangle]
pub unsafe extern "C" fn cbx_meta_clear_delete(
    meta_ptr: *const u8,
    meta_len: usize,
    out_meta_ptr: *mut *mut u8,
    out_meta_len: *mut usize,
) -> i32 {
    guard(|| {
        if meta_ptr.is_null() || out_meta_ptr.is_null() || out_meta_len.is_null() {
            return Err(CbxError::Malformed);
        }
        let meta_str = std::str::from_utf8(slice::from_raw_parts(meta_ptr, meta_len))
            .map_err(|_| CbxError::Meta("utf8".into()))?;
        let mut meta = VaultMeta::from_json_lenient(meta_str)?;
        meta.clear_delete();
        let json = meta.to_json()?;
        write_out(json.into_bytes().into_boxed_slice(), out_meta_ptr, out_meta_len);
        Ok(())
    })
}

/// Re-wrap VMK under a new password (returns updated meta JSON).
#[no_mangle]
pub unsafe extern "C" fn cbx_meta_change_password(
    handle: u64,
    meta_ptr: *const u8,
    meta_len: usize,
    old_ptr: *const u8,
    old_len: usize,
    new_ptr: *const u8,
    new_len: usize,
    out_meta_ptr: *mut *mut u8,
    out_meta_len: *mut usize,
) -> i32 {
    guard(|| {
        if meta_ptr.is_null() || old_ptr.is_null() || new_ptr.is_null() || out_meta_ptr.is_null() || out_meta_len.is_null() {
            return Err(CbxError::Malformed);
        }
        let meta_str = std::str::from_utf8(slice::from_raw_parts(meta_ptr, meta_len))
            .map_err(|_| CbxError::Meta("utf8".into()))?;
        let old = std::str::from_utf8(slice::from_raw_parts(old_ptr, old_len))
            .map_err(|_| CbxError::BadPassword)?;
        let new = std::str::from_utf8(slice::from_raw_parts(new_ptr, new_len))
            .map_err(|_| CbxError::Meta("utf8".into()))?;
        let mut meta = VaultMeta::from_json(meta_str)?;
        meta.change_password(old, new)?;
        // sanity: session must still hold the same VMK
        session::with_vmk(handle, |vmk| {
            let check = meta.unlock(new)?;
            if check.as_bytes() != vmk.as_bytes() {
                return Err(CbxError::Corrupted);
            }
            Ok(())
        })?;
        let json = meta.to_json()?;
        write_out(json.into_bytes().into_boxed_slice(), out_meta_ptr, out_meta_len);
        Ok(())
    })
}

// ------------------------- M2: encrypted index (index.enc) -------------------------

#[no_mangle]
pub unsafe extern "C" fn cbx_index_encrypt(
    handle: u64,
    in_ptr: *const u8,
    in_len: usize,
    out_ptr: *mut *mut u8,
    out_len: *mut usize,
) -> i32 {
    guard(|| {
        if out_ptr.is_null() || out_len.is_null() || (in_ptr.is_null() && in_len > 0) {
            return Err(CbxError::Malformed);
        }
        let plain = if in_len == 0 { &[][..] } else { slice::from_raw_parts(in_ptr, in_len) };
        let enc = session::with_vmk(handle, |vmk| crate::index::encrypt_index(vmk, plain))?;
        write_out(enc.into_boxed_slice(), out_ptr, out_len);
        Ok(())
    })
}

#[no_mangle]
pub unsafe extern "C" fn cbx_index_decrypt(
    handle: u64,
    in_ptr: *const u8,
    in_len: usize,
    out_ptr: *mut *mut u8,
    out_len: *mut usize,
) -> i32 {
    guard(|| {
        if in_ptr.is_null() || out_ptr.is_null() || out_len.is_null() {
            return Err(CbxError::Malformed);
        }
        let data = slice::from_raw_parts(in_ptr, in_len);
        let plain = session::with_vmk(handle, |vmk| crate::index::decrypt_index(vmk, data))?;
        write_out(plain.into_boxed_slice(), out_ptr, out_len);
        Ok(())
    })
}

// ------------------------- M3: loopback streaming proxy -------------------------

#[no_mangle]
pub unsafe extern "C" fn cbx_loopback_start(
    handle: u64,
    path_ptr: *const u8,
    path_len: usize,
    mime_ptr: *const u8,
    mime_len: usize,
    out_port: *mut u16,
    out_token_ptr: *mut *mut u8,
    out_token_len: *mut usize,
) -> i32 {
    guard(|| {
        if path_ptr.is_null() || out_port.is_null() || out_token_ptr.is_null() || out_token_len.is_null() {
            return Err(CbxError::Malformed);
        }
        let path = std::str::from_utf8(slice::from_raw_parts(path_ptr, path_len))
            .map_err(|_| CbxError::Malformed)?;
        let mime = if mime_ptr.is_null() || mime_len == 0 {
            ""
        } else {
            std::str::from_utf8(slice::from_raw_parts(mime_ptr, mime_len)).map_err(|_| CbxError::Malformed)?
        };
        let (port, token) = crate::loopback::start(handle, path, mime)?;
        *out_port = port;
        write_out(token.into_bytes().into_boxed_slice(), out_token_ptr, out_token_len);
        Ok(())
    })
}

#[no_mangle]
pub extern "C" fn cbx_loopback_stop(port: u16) -> i32 {
    if crate::loopback::stop(port) { 0 } else { 4 }
}

// ------------------------- M3: 大文件流式加解密（内存 O(块)） -------------------------
//
// 流句柄与会话句柄是独立的编号空间；流句柄无效/已释放统一返回 13（BadSession）。
// 生命周期：begin_* -> update/read... -> finish（加密）或 read 至 out_n=0（解密），
// 最后 cbx_stream_close 释放（幂等）；未 finish 的加密流 close 时删除半成品文件。

/// 流式加密开始：在 `path` 写出 CBOX 头部，返回流句柄。
/// 后续用 cbx_stream_update 推入明文、cbx_stream_finish 写尾部收尾；
/// 中途放弃用 cbx_stream_close（删除半成品）。密钥沿用会话句柄派生，仅存流状态。
#[no_mangle]
pub unsafe extern "C" fn cbx_stream_begin_encrypt(
    handle: u64,
    path_ptr: *const u8,
    path_len: usize,
    name_ptr: *const u8,
    name_len: usize,
    mime_ptr: *const u8,
    mime_len: usize,
    out_stream: *mut u64,
) -> i32 {
    guard(|| {
        if path_ptr.is_null() || name_ptr.is_null() || out_stream.is_null() {
            return Err(CbxError::Malformed);
        }
        let path = std::str::from_utf8(slice::from_raw_parts(path_ptr, path_len))
            .map_err(|_| CbxError::Malformed)?;
        let name = std::str::from_utf8(slice::from_raw_parts(name_ptr, name_len))
            .map_err(|_| CbxError::Malformed)?;
        let mime = if mime_ptr.is_null() || mime_len == 0 {
            "application/octet-stream"
        } else {
            std::str::from_utf8(slice::from_raw_parts(mime_ptr, mime_len)).map_err(|_| CbxError::Malformed)?
        };
        let id = crate::stream::enc_begin(handle, std::path::Path::new(path), Manifest::new(name, mime))?;
        *out_stream = id;
        Ok(())
    })
}

/// 推入一段明文（任意分块大小；内部按 1 MiB 段加密写盘，内存 O(块)）。
#[no_mangle]
pub unsafe extern "C" fn cbx_stream_update(stream: u64, in_ptr: *const u8, in_len: usize) -> i32 {
    guard(|| {
        if in_ptr.is_null() && in_len > 0 {
            return Err(CbxError::Malformed);
        }
        let data = if in_len == 0 { &[][..] } else { slice::from_raw_parts(in_ptr, in_len) };
        crate::stream::enc_update(stream, data)
    })
}

/// 加密流收尾：写入尾部清单（plainSha256/size/segCount）并释放流。
#[no_mangle]
pub extern "C" fn cbx_stream_finish(stream: u64) -> i32 {
    guard(|| crate::stream::enc_finish(stream).map(|_| ()))
}

/// 流式解密开始：校验 CBOX 头部/trailer 清单并定位正文，返回流句柄；
/// out_size 返回明文总长（进度用）。
#[no_mangle]
pub unsafe extern "C" fn cbx_stream_begin_decrypt(
    handle: u64,
    path_ptr: *const u8,
    path_len: usize,
    out_stream: *mut u64,
    out_size: *mut u64,
) -> i32 {
    guard(|| {
        if path_ptr.is_null() || out_stream.is_null() || out_size.is_null() {
            return Err(CbxError::Malformed);
        }
        let path = std::str::from_utf8(slice::from_raw_parts(path_ptr, path_len))
            .map_err(|_| CbxError::Malformed)?;
        let (id, manifest) = crate::stream::dec_begin(handle, std::path::Path::new(path))?;
        *out_stream = id;
        *out_size = manifest.size;
        Ok(())
    })
}

/// 读取解密明文到 out（容量 cap，必须 > 0）；out_n 返回字节数。
/// out_n = 0 表示 EOF 且明文 SHA-256 校验通过；段密文逐段认证后才释放明文。
/// 篡改/截断返回 6/5/1，清单 SHA 不符返回 7。
#[no_mangle]
pub unsafe extern "C" fn cbx_stream_read(
    stream: u64,
    out_ptr: *mut u8,
    cap: usize,
    out_n: *mut usize,
) -> i32 {
    guard(|| {
        if out_ptr.is_null() || out_n.is_null() || cap == 0 {
            return Err(CbxError::Malformed);
        }
        let out = slice::from_raw_parts_mut(out_ptr, cap);
        let n = crate::stream::dec_read(stream, out)?;
        *out_n = n;
        Ok(())
    })
}

/// 释放流（幂等）：未收尾的加密流会删除半成品文件。
#[no_mangle]
pub extern "C" fn cbx_stream_close(stream: u64) -> i32 {
    crate::stream::close(stream);
    0
}

// ------------------------- Step 4-A: vault v2 hardware binding -------------------------
//
// Contract (design §5.2): `H` is 32 raw bytes; `hw_slot_json` is the UTF-8 JSON
// of `HardwareSlot` (`{"v":1,"nonce":"<24 hex>","ct":"<96 hex>"}`); every
// `out_*` buffer is allocated by Rust and released with `cbx_free`. Optional
// `(NULL, 0)` pairs mean "absent"; a pointer/length mismatch is `Malformed`
// (4). A required `H` that is missing or not 32 bytes is `HardwareRequired`
// (17). `H` is copied into a stack buffer that is wiped on every exit path.
// Nothing in this module logs passwords, `H`, VMK or recovery keys.

/// One-call owner of a 32-byte hardware secret; volatile-wiped on drop.
struct HwSecret([u8; 32]);

impl HwSecret {
    /// Required `H`: missing pointer or any length other than 32 -> 17.
    unsafe fn read_required(ptr: *const u8, len: usize) -> Result<Self> {
        if ptr.is_null() || len != 32 {
            return Err(CbxError::HardwareRequired);
        }
        let mut out = [0u8; 32];
        out.copy_from_slice(slice::from_raw_parts(ptr, 32));
        Ok(Self(out))
    }

    /// Optional `H` (only `cbx_meta_reset_password`): `(NULL, 0)` -> absent.
    /// A null pointer with a non-zero length violates the optional-argument
    /// convention (`Malformed`); a present pointer of any length other than 32
    /// is a bad hardware secret (`HardwareRequired`).
    unsafe fn read_optional(ptr: *const u8, len: usize) -> Result<Option<Self>> {
        if ptr.is_null() {
            return if len == 0 { Ok(None) } else { Err(CbxError::Malformed) };
        }
        if len != 32 {
            return Err(CbxError::HardwareRequired);
        }
        let mut out = [0u8; 32];
        out.copy_from_slice(slice::from_raw_parts(ptr, 32));
        Ok(Some(Self(out)))
    }

    fn as_array(&self) -> &[u8; 32] {
        &self.0
    }
}

impl Drop for HwSecret {
    fn drop(&mut self) {
        crate::mem::wipe(&mut self.0);
    }
}

/// UTF-8 meta text; invalid UTF-8 is a structural (`Meta`, 10) error.
unsafe fn meta_utf8<'a>(ptr: *const u8, len: usize) -> Result<&'a str> {
    std::str::from_utf8(slice::from_raw_parts(ptr, len)).map_err(|_| CbxError::Meta("utf8".into()))
}

/// Optional UTF-8 argument: `(NULL, 0)` == absent; anything else must be a
/// non-null pointer with a non-zero length (`Malformed` otherwise).
unsafe fn opt_utf8<'a>(ptr: *const u8, len: usize) -> Result<Option<&'a str>> {
    if ptr.is_null() {
        if len == 0 {
            return Ok(None);
        }
        return Err(CbxError::Malformed);
    }
    if len == 0 {
        return Err(CbxError::Malformed);
    }
    Ok(Some(meta_utf8(ptr, len)?))
}

/// Generate a fresh v2 vault id: `v2-` + 16 lowercase hex (CSPRNG).
#[no_mangle]
pub unsafe extern "C" fn cbx_vault_id_generate(out_ptr: *mut *mut u8, out_len: *mut usize) -> i32 {
    guard(|| {
        if out_ptr.is_null() || out_len.is_null() {
            return Err(CbxError::Malformed);
        }
        let id = crate::vault::generate_vault_id_v2()?;
        write_out(id.into_bytes().into_boxed_slice(), out_ptr, out_len);
        Ok(())
    })
}

/// Create a fresh hardware-bound v2 vault: allocates the VMK, generates the
/// salt, seals the v2 password slot (password + `H`) and stores `hardware_slot`.
/// No recovery slot is created here (`cbx_meta_add_recovery` adds it).
/// `vault_id` must be `v2-` + 16 lowercase hex; `hw_slot` JSON must be a valid v1
/// hardware slot. Returns the meta JSON + a session handle.
#[no_mangle]
pub unsafe extern "C" fn cbx_create_vault_v2(
    pass_ptr: *const u8,
    pass_len: usize,
    m_kib: u32,
    t: u32,
    p: u32,
    vault_id_ptr: *const u8,
    vault_id_len: usize,
    hw_ptr: *const u8,
    hw_len: usize,
    hw_slot_ptr: *const u8,
    hw_slot_len: usize,
    out_meta_ptr: *mut *mut u8,
    out_meta_len: *mut usize,
    out_handle: *mut u64,
) -> i32 {
    guard(|| {
        if pass_ptr.is_null()
            || vault_id_ptr.is_null()
            || hw_slot_ptr.is_null()
            || out_meta_ptr.is_null()
            || out_meta_len.is_null()
            || out_handle.is_null()
        {
            return Err(CbxError::Malformed);
        }
        let h = HwSecret::read_required(hw_ptr, hw_len)?;
        let pass = std::str::from_utf8(slice::from_raw_parts(pass_ptr, pass_len))
            .map_err(|_| CbxError::Meta("utf8".into()))?;
        let vault_id = meta_utf8(vault_id_ptr, vault_id_len)?;
        let hw_slot_str = meta_utf8(hw_slot_ptr, hw_slot_len)?;
        let hardware_slot = HardwareSlot::from_json(hw_slot_str)?;
        let params = crate::kdf::KdfParams { m_kib, t, p };
        let (meta, vmk) = crate::vault::create_vault_v2(pass, params, vault_id, h.as_array(), hardware_slot)?;
        let json = meta.to_json()?;
        // Self-check the produced meta with the strict parser before handing it out.
        let reparsed = VaultMeta::from_json(&json)?;
        if reparsed != meta {
            return Err(CbxError::Corrupted);
        }
        let fp = meta.slot_fingerprint(Origin::Password);
        let handle = session::open_with(vmk, Origin::Password, &meta.vault_id, fp);
        *out_handle = handle;
        write_out(json.into_bytes().into_boxed_slice(), out_meta_ptr, out_meta_len);
        Ok(())
    })
}

/// v2 password unlock -> opaque handle. The caller MUST run
/// `cbx_meta_precheck_password` first: this entry point evaluates only the v2
/// password slot (no duress/delete check, no v1 fallback), so a duress/delete
/// password yields 8 (`BadPassword`) and never opens a session.
/// Strict parse; structural problems are 10 (`Meta`), wrong password or wrong
/// `H` are 8 (`BadPassword`), missing / non-32-byte `H` is 17.
#[no_mangle]
pub unsafe extern "C" fn cbx_unlock_v2(
    meta_ptr: *const u8,
    meta_len: usize,
    pass_ptr: *const u8,
    pass_len: usize,
    hw_ptr: *const u8,
    hw_len: usize,
    out_handle: *mut u64,
) -> i32 {
    guard(|| {
        if meta_ptr.is_null() || pass_ptr.is_null() || out_handle.is_null() {
            return Err(CbxError::Malformed);
        }
        let meta_str = meta_utf8(meta_ptr, meta_len)?;
        let meta = VaultMeta::from_json(meta_str)?;
        // schema == 2 + valid hardware_slot shape, otherwise Meta (10).
        meta.require_v2_hw()?;
        let pass = std::str::from_utf8(slice::from_raw_parts(pass_ptr, pass_len))
            .map_err(|_| CbxError::BadPassword)?;
        let h = HwSecret::read_required(hw_ptr, hw_len)?;
        let vmk = meta.unlock_v2(pass, h.as_array())?;
        let fp = meta.slot_fingerprint(Origin::Password);
        let handle = session::open_with(vmk, Origin::Password, &meta.vault_id, fp);
        *out_handle = handle;
        Ok(())
    })
}

/// Pure-password shortcut predicate shared by v1 and v2 (lenient parse; needs
/// no H and never calls the Keystore). Returns 0 = no shortcut (NOT "password
/// correct"), 9 = duress, 16 = delete, or a structural error code. Delete is
/// checked before duress. Never creates a session.
#[no_mangle]
pub unsafe extern "C" fn cbx_meta_precheck_password(
    meta_ptr: *const u8,
    meta_len: usize,
    pass_ptr: *const u8,
    pass_len: usize,
) -> i32 {
    guard(|| {
        if meta_ptr.is_null() || pass_ptr.is_null() {
            return Err(CbxError::Malformed);
        }
        let meta_str = meta_utf8(meta_ptr, meta_len)?;
        let meta = VaultMeta::from_json_lenient(meta_str)?;
        let pass = std::str::from_utf8(slice::from_raw_parts(pass_ptr, pass_len))
            .map_err(|_| CbxError::BadPassword)?;
        match meta.precheck(pass)? {
            Some(LockShortcut::Delete) => Err(CbxError::Delete),
            Some(LockShortcut::Duress) => Err(CbxError::Duress),
            None => Ok(()),
        }
    })
}

/// v1 -> v2 migration, called after a successful v1 password unlock. Verifies
/// the old password, requires the session to hold the same VMK, then rewrites
/// the password slot/salt, hardware slot and vault id (`schema=2`,
/// `fail_count=0`). Recovery slot/salt, duress, delete and the opaque integrity
/// tag field are kept untouched (Rust never reads the tag).
/// The input meta is never mutated in place; a failed call returns no JSON.
#[no_mangle]
pub unsafe extern "C" fn cbx_meta_enable_hardware(
    handle: u64,
    meta_ptr: *const u8,
    meta_len: usize,
    pass_ptr: *const u8,
    pass_len: usize,
    new_vault_id_ptr: *const u8,
    new_vault_id_len: usize,
    hw_ptr: *const u8,
    hw_len: usize,
    hw_slot_ptr: *const u8,
    hw_slot_len: usize,
    out_meta_ptr: *mut *mut u8,
    out_meta_len: *mut usize,
) -> i32 {
    guard(|| {
        if meta_ptr.is_null()
            || pass_ptr.is_null()
            || new_vault_id_ptr.is_null()
            || hw_slot_ptr.is_null()
            || out_meta_ptr.is_null()
            || out_meta_len.is_null()
        {
            return Err(CbxError::Malformed);
        }
        let meta_str = meta_utf8(meta_ptr, meta_len)?;
        let mut meta = VaultMeta::from_json(meta_str)?;
        // Already hardware-bound / v2-marked meta is Meta (10), never 17 here.
        meta.require_v1_for_migration()?;
        let h = HwSecret::read_required(hw_ptr, hw_len)?;
        let pass = std::str::from_utf8(slice::from_raw_parts(pass_ptr, pass_len))
            .map_err(|_| CbxError::BadPassword)?;
        let new_id = meta_utf8(new_vault_id_ptr, new_vault_id_len)?;
        let hw_slot_str = meta_utf8(hw_slot_ptr, hw_slot_len)?;
        let hardware_slot = HardwareSlot::from_json(hw_slot_str)?;
        let json = session::with_vmk(handle, |vmk| {
            meta.enable_hardware_with_session_vmk(h.as_array(), hardware_slot, new_id, pass, vmk)?;
            meta.to_json()
        })?;
        write_out(json.into_bytes().into_boxed_slice(), out_meta_ptr, out_meta_len);
        Ok(())
    })
}

/// v2 change password. `H`, `hardware_slot`, `vault_id`, recovery slot and
/// verifiers are unchanged; only the password slot + salt are rebuilt.
/// Old password hitting duress/delete -> 9/16; new password colliding with
/// duress/delete -> 15; wrong old password / wrong H -> 8; bad handle -> 13.
#[no_mangle]
pub unsafe extern "C" fn cbx_meta_change_password_v2(
    handle: u64,
    meta_ptr: *const u8,
    meta_len: usize,
    hw_ptr: *const u8,
    hw_len: usize,
    old_ptr: *const u8,
    old_len: usize,
    new_ptr: *const u8,
    new_len: usize,
    out_meta_ptr: *mut *mut u8,
    out_meta_len: *mut usize,
) -> i32 {
    guard(|| {
        if meta_ptr.is_null()
            || old_ptr.is_null()
            || new_ptr.is_null()
            || out_meta_ptr.is_null()
            || out_meta_len.is_null()
        {
            return Err(CbxError::Malformed);
        }
        let meta_str = meta_utf8(meta_ptr, meta_len)?;
        let mut meta = VaultMeta::from_json(meta_str)?;
        meta.require_v2_hw()?;
        let h = HwSecret::read_required(hw_ptr, hw_len)?;
        let old = std::str::from_utf8(slice::from_raw_parts(old_ptr, old_len))
            .map_err(|_| CbxError::BadPassword)?;
        let new = std::str::from_utf8(slice::from_raw_parts(new_ptr, new_len))
            .map_err(|_| CbxError::Meta("utf8".into()))?;
        let json = session::with_vmk(handle, |vmk| {
            meta.change_password_v2_with_session_vmk(old, new, h.as_array(), vmk)?;
            meta.to_json()
        })?;
        write_out(json.into_bytes().into_boxed_slice(), out_meta_ptr, out_meta_len);
        Ok(())
    })
}

/// Recovery reset: the handle must be a session opened with the recovery key.
/// The new password slot is rebuilt from the session VMK; `fail_count` is reset;
/// recovery slot/salt, duress and delete are preserved.
/// Ownership: the handle must be a recovery-key session (a password session is
/// `BadSession`, 13) and the target meta must be the vault it was opened from
/// (same `vault_id` and the same recovery slot it unwrapped, else `Corrupted`, 6).
///
/// - v2 / downgrade-marked meta: `H` + `hw_slot` + `new_vault_id` are mandatory
///   (missing `H` -> 17); the result is a new H-bound v2 password slot.
/// - plain v1 meta + `H` + `hw_slot` + `new_vault_id`: upgrades to v2.
/// - plain v1 meta without `H` (all optional args `(NULL, 0)`): in-place v1 reset.
/// - new password equal to duress/delete -> 15; no valid session -> 13.
#[no_mangle]
pub unsafe extern "C" fn cbx_meta_reset_password(
    handle: u64,
    meta_ptr: *const u8,
    meta_len: usize,
    new_ptr: *const u8,
    new_len: usize,
    hw_ptr: *const u8,
    hw_len: usize,
    hw_slot_ptr: *const u8,
    hw_slot_len: usize,
    new_vault_id_ptr: *const u8,
    new_vault_id_len: usize,
    out_meta_ptr: *mut *mut u8,
    out_meta_len: *mut usize,
) -> i32 {
    guard(|| {
        if meta_ptr.is_null() || new_ptr.is_null() || out_meta_ptr.is_null() || out_meta_len.is_null() {
            return Err(CbxError::Malformed);
        }
        let meta_str = meta_utf8(meta_ptr, meta_len)?;
        // Recovery is the repair path: never blocked by a damaged hardware slot.
        let mut meta = VaultMeta::from_json_lenient(meta_str)?;
        let hw = HwSecret::read_optional(hw_ptr, hw_len)?;
        let hw_slot = match opt_utf8(hw_slot_ptr, hw_slot_len)? {
            Some(s) => Some(HardwareSlot::from_json(s)?),
            None => None,
        };
        let new_id = opt_utf8(new_vault_id_ptr, new_vault_id_len)?;
        let new_pw = std::str::from_utf8(slice::from_raw_parts(new_ptr, new_len))
            .map_err(|_| CbxError::Meta("utf8".into()))?;
        let marked = meta.schema == META_SCHEMA_V2 || meta.hardware_slot.is_some() || crate::vault::is_v2_vault_id(&meta.vault_id);
        let pair: Option<(&[u8; 32], HardwareSlot)> = match (hw.as_ref(), hw_slot) {
            (Some(h), Some(slot)) => Some((h.as_array(), slot)),
            (Some(_), None) => return Err(CbxError::Meta("missing hardware_slot".into())),
            (None, Some(_)) => {
                return if marked { Err(CbxError::HardwareRequired) } else { Err(CbxError::Malformed) };
            }
            (None, None) => None,
        };
        if pair.is_none() && marked {
            // Marked (v2 or downgraded) vaults can never be reset without hardware.
            return Err(CbxError::HardwareRequired);
        }
        // A hardware-less reset is the pure-v1 in-place fallback; a stray
        // new_vault_id is rejected by the library (Meta), never silently ignored.
        let vault_id = meta.vault_id.clone();
        let fp_pw = meta.slot_fingerprint(Origin::Password);
        let fp_rec = meta.slot_fingerprint(Origin::Recovery);
        let json = session::with_vmk_checked(
            handle,
            &vault_id,
            |origin| match origin {
                Origin::Password => fp_pw,
                Origin::Recovery => fp_rec,
            },
            Some(Origin::Recovery),
            |vmk| {
                meta.reset_password(pair, new_pw, new_id, vmk)?;
                meta.to_json()
            },
        )?;
        write_out(json.into_bytes().into_boxed_slice(), out_meta_ptr, out_meta_len);
        Ok(())
    })
}

/// v2: set the duress password verifier. Requires the real `H`: whether the
/// candidate password would open the v2 password slot decides `Policy` (15), so
/// duress can never collide with the main password. Everything else matches
/// `cbx_meta_set_duress`.
#[no_mangle]
pub unsafe extern "C" fn cbx_meta_set_duress_v2(
    meta_ptr: *const u8,
    meta_len: usize,
    hw_ptr: *const u8,
    hw_len: usize,
    duress_ptr: *const u8,
    duress_len: usize,
    out_meta_ptr: *mut *mut u8,
    out_meta_len: *mut usize,
) -> i32 {
    guard(|| {
        if meta_ptr.is_null()
            || duress_ptr.is_null()
            || out_meta_ptr.is_null()
            || out_meta_len.is_null()
        {
            return Err(CbxError::Malformed);
        }
        let meta_str = meta_utf8(meta_ptr, meta_len)?;
        let mut meta = VaultMeta::from_json(meta_str)?;
        meta.require_v2_hw()?;
        let h = HwSecret::read_required(hw_ptr, hw_len)?;
        let duress = std::str::from_utf8(slice::from_raw_parts(duress_ptr, duress_len))
            .map_err(|_| CbxError::Meta("utf8".into()))?;
        meta.set_duress_v2(duress, h.as_array())?;
        let json = meta.to_json()?;
        write_out(json.into_bytes().into_boxed_slice(), out_meta_ptr, out_meta_len);
        Ok(())
    })
}

/// v2: set the delete-password verifier. Requires the real `H` for the
/// "candidate must not open the v2 password slot" policy check; otherwise
/// identical to `cbx_meta_set_delete`.
#[no_mangle]
pub unsafe extern "C" fn cbx_meta_set_delete_v2(
    meta_ptr: *const u8,
    meta_len: usize,
    hw_ptr: *const u8,
    hw_len: usize,
    delete_ptr: *const u8,
    delete_len: usize,
    out_meta_ptr: *mut *mut u8,
    out_meta_len: *mut usize,
) -> i32 {
    guard(|| {
        if meta_ptr.is_null()
            || delete_ptr.is_null()
            || out_meta_ptr.is_null()
            || out_meta_len.is_null()
        {
            return Err(CbxError::Malformed);
        }
        let meta_str = meta_utf8(meta_ptr, meta_len)?;
        let mut meta = VaultMeta::from_json(meta_str)?;
        meta.require_v2_hw()?;
        let h = HwSecret::read_required(hw_ptr, hw_len)?;
        let delete = std::str::from_utf8(slice::from_raw_parts(delete_ptr, delete_len))
            .map_err(|_| CbxError::Meta("utf8".into()))?;
        meta.set_delete_v2(delete, h.as_array())?;
        let json = meta.to_json()?;
        write_out(json.into_bytes().into_boxed_slice(), out_meta_ptr, out_meta_len);
        Ok(())
    })
}

/// Export the hardware-unbound backup meta (embedded into CBBX): re-wraps the
/// session VMK under a fresh v1 password slot derived from `pass` alone (no `H`),
/// producing a plain v1-shaped meta (no hardware slot, `schema=1`, v1 vault id)
/// that the legacy v1 unlock path opens directly. Recovery/duress/delete slots
/// and the KDF parameters are preserved as they are.
///
/// `pass` is verified against the CURRENT slot first: a hardware-bound meta
/// requires `hw` (missing `H` -> 17, wrong password / wrong `H` -> 8), a v1 meta
/// is verified with the v1 slot, and the unwrapped VMK must equal the session
/// VMK (mismatch -> 6). The input meta is never mutated; a failed call returns
/// no JSON. Backup trade-off (user-approved): the backup is protected by the
/// master password only and can be brute-forced offline; it survives device
/// changes / data clears where the hardware slot is gone.
#[no_mangle]
pub unsafe extern "C" fn cbx_meta_export_unbound(
    handle: u64,
    meta_ptr: *const u8,
    meta_len: usize,
    pass_ptr: *const u8,
    pass_len: usize,
    hw_ptr: *const u8,
    hw_len: usize,
    out_meta_ptr: *mut *mut u8,
    out_meta_len: *mut usize,
) -> i32 {
    guard(|| {
        if meta_ptr.is_null() || pass_ptr.is_null() || out_meta_ptr.is_null() || out_meta_len.is_null() {
            return Err(CbxError::Malformed);
        }
        let meta_str = meta_utf8(meta_ptr, meta_len)?;
        let meta = VaultMeta::from_json(meta_str)?;
        let pass = std::str::from_utf8(slice::from_raw_parts(pass_ptr, pass_len))
            .map_err(|_| CbxError::BadPassword)?;
        let hw = HwSecret::read_optional(hw_ptr, hw_len)?;
        let json = session::with_vmk(handle, |vmk| {
            let unbound = meta.export_unbound(vmk, pass, hw.as_ref().map(|h| h.as_array()))?;
            unbound.to_json()
        })?;
        write_out(json.into_bytes().into_boxed_slice(), out_meta_ptr, out_meta_len);
        Ok(())
    })
}
