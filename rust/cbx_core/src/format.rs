//! CBOX v1 object format.
//!
//! Layout (all multi-byte integers big-endian):
//!   Header (64B):
//!     0..4   magic "CBOX"
//!     4..6   version u16 = 1
//!     6..8   flags u16 (bit0 = has trailer, must be 1)
//!     8..16  createdAt u64
//!     16..32 objSalt 16B
//!     32..44 wrapNonce 12B
//!     44..52 trailerNonce 8B
//!     52..56 segSize u32 (default 1 MiB)
//!     56..58 wrappedDekLen u16 (= 48)
//!     58..64 reserved 6B (must be zero)
//!   wrappedDEK (48B) = AES-256-GCM(KEK, wrapNonce, DEK, AAD = Header[0..64])
//     KEK = HKDF-SHA256(salt = objSalt, ikm = VMK, info = "cbx/obj-kek/v1")
//   Body: segments i = 0..segCount-1
//     AES-256-GCM(DEK, nonce = 00000000 || BE64(i), plain_i) -> ct || 16B tag
//   Trailer:
//     manifestCt = AES-256-GCM(DEK, nonce = FFFFFFFF || trailerNonce, manifestJSON,
//                              AAD = SHA-256(Header || wrappedDEK))
//     trailer = manifestCt || u32 BE manifestCtLen || "CBX1"
//       (length+magic at the tail allows streaming suffix parsing)

use crate::error::{CbxError, Result};
use crate::kdf::hkdf32;
use crate::mem::{wipe, Vmk};
use crate::util::{ct_eq, fill_random, random_array};
use aes_gcm::aead::{Aead, Payload};
use aes_gcm::{Aes256Gcm, KeyInit, Nonce};
use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};
use std::io::{Read, Seek, SeekFrom, Write};

pub const HEADER_LEN: usize = 64;
pub const WRAPPED_DEK_LEN: usize = 48;
pub const DEK_LEN: usize = 32;
pub const TAG_LEN: usize = 16;
pub const DEFAULT_SEG_SIZE: u32 = 1 << 20;
pub const TRAILER_MAGIC: &[u8; 4] = b"CBX1";
pub const TRAILER_SUFFIX_LEN: usize = 8; // u32 len + 4B magic
pub const MAX_MANIFEST_CT_LEN: usize = 64 * 1024;
pub const MAX_SEG_SIZE: u32 = 16 * 1024 * 1024;

#[derive(Clone, Debug, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct Manifest {
    pub file_name: String,
    pub size: u64,
    pub plain_sha256: String,
    pub mime: String,
    pub width: u32,
    pub height: u32,
    pub duration_ms: u64,
    pub seg_count: u32,
}

impl Manifest {
    pub fn new(file_name: &str, mime: &str) -> Self {
        Self {
            file_name: file_name.to_string(),
            size: 0,
            plain_sha256: String::new(),
            mime: mime.to_string(),
            width: 0,
            height: 0,
            duration_ms: 0,
            seg_count: 0,
        }
    }
    pub fn with_dims(mut self, width: u32, height: u32, duration_ms: u64) -> Self {
        self.width = width;
        self.height = height;
        self.duration_ms = duration_ms;
        self
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Header {
    pub version: u16,
    pub flags: u16,
    pub created_at: u64,
    pub obj_salt: [u8; 16],
    pub wrap_nonce: [u8; 12],
    pub trailer_nonce: [u8; 8],
    pub seg_size: u32,
    pub wrapped_dek_len: u16,
}

impl Header {
    pub fn new(created_at: u64, seg_size: u32) -> Result<Self> {
        Ok(Self {
            version: 1,
            flags: 1,
            created_at,
            obj_salt: random_array::<16>()?,
            wrap_nonce: random_array::<12>()?,
            trailer_nonce: random_array::<8>()?,
            seg_size,
            wrapped_dek_len: WRAPPED_DEK_LEN as u16,
        })
    }

    pub fn to_bytes(&self) -> [u8; HEADER_LEN] {
        let mut b = [0u8; HEADER_LEN];
        b[0..4].copy_from_slice(b"CBOX");
        b[4..6].copy_from_slice(&self.version.to_be_bytes());
        b[6..8].copy_from_slice(&self.flags.to_be_bytes());
        b[8..16].copy_from_slice(&self.created_at.to_be_bytes());
        b[16..32].copy_from_slice(&self.obj_salt);
        b[32..44].copy_from_slice(&self.wrap_nonce);
        b[44..52].copy_from_slice(&self.trailer_nonce);
        b[52..56].copy_from_slice(&self.seg_size.to_be_bytes());
        b[56..58].copy_from_slice(&self.wrapped_dek_len.to_be_bytes());
        // 58..64 reserved = 0
        b
    }

    pub fn from_bytes(b: &[u8; HEADER_LEN]) -> Result<Self> {
        if &b[0..4] != b"CBOX" {
            return Err(CbxError::Malformed);
        }
        let version = u16::from_be_bytes([b[4], b[5]]);
        let flags = u16::from_be_bytes([b[6], b[7]]);
        if version != 1 || flags != 1 {
            return Err(CbxError::Malformed);
        }
        if b[58..64].iter().any(|&x| x != 0) {
            return Err(CbxError::Malformed);
        }
        let seg_size = u32::from_be_bytes([b[52], b[53], b[54], b[55]]);
        if seg_size == 0 || seg_size > MAX_SEG_SIZE {
            return Err(CbxError::Malformed);
        }
        let wrapped_dek_len = u16::from_be_bytes([b[56], b[57]]);
        if wrapped_dek_len as usize != WRAPPED_DEK_LEN {
            return Err(CbxError::Malformed);
        }
        let mut h = Header {
            version,
            flags,
            created_at: u64::from_be_bytes(b[8..16].try_into().unwrap()),
            obj_salt: [0u8; 16],
            wrap_nonce: [0u8; 12],
            trailer_nonce: [0u8; 8],
            seg_size,
            wrapped_dek_len,
        };
        h.obj_salt.copy_from_slice(&b[16..32]);
        h.wrap_nonce.copy_from_slice(&b[32..44]);
        h.trailer_nonce.copy_from_slice(&b[44..52]);
        Ok(h)
    }
}

pub(crate) fn obj_kek(vmk: &Vmk, obj_salt: &[u8; 16]) -> [u8; 32] {
    hkdf32(obj_salt, vmk.as_bytes(), b"cbx/obj-kek/v1")
}

pub(crate) fn seg_nonce(i: u64) -> [u8; 12] {
    let mut n = [0u8; 12];
    n[4..12].copy_from_slice(&i.to_be_bytes());
    n
}

pub(crate) fn trailer_gcm_nonce(t: &[u8; 8]) -> [u8; 12] {
    let mut n = [0xFFu8; 12];
    n[4..12].copy_from_slice(t);
    n
}

pub(crate) fn now_unix() -> u64 {
    std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map(|d| d.as_secs())
        .unwrap_or(0)
}

/// Stream-encrypt one object. `manifest` supplies file_name/mime/dims; size/sha/segCount
/// are filled in as the stream is consumed.
pub fn encrypt_object<R: Read, W: Write>(
    vmk: &Vmk,
    reader: &mut R,
    writer: &mut W,
    manifest: Manifest,
) -> Result<Manifest> {
    encrypt_object_inner(vmk, reader, writer, manifest, DEFAULT_SEG_SIZE, now_unix())
}

/// Deterministic variant for tests (fixed seg_size / created_at).
pub fn encrypt_object_with<R: Read, W: Write>(
    vmk: &Vmk,
    reader: &mut R,
    writer: &mut W,
    manifest: Manifest,
    seg_size: u32,
    created_at: u64,
) -> Result<Manifest> {
    encrypt_object_inner(vmk, reader, writer, manifest, seg_size, created_at)
}

fn encrypt_object_inner<R: Read, W: Write>(
    vmk: &Vmk,
    reader: &mut R,
    writer: &mut W,
    mut manifest: Manifest,
    seg_size: u32,
    created_at: u64,
) -> Result<Manifest> {
    if seg_size == 0 || seg_size > MAX_SEG_SIZE {
        return Err(CbxError::Malformed);
    }
    let header = Header::new(created_at, seg_size)?;
    let header_bytes = header.to_bytes();

    let mut dek = random_array::<DEK_LEN>()?;
    let mut kek = obj_kek(vmk, &header.obj_salt);
    let wrap_cipher = Aes256Gcm::new_from_slice(&kek).map_err(|_| CbxError::Corrupted)?;
    wipe(&mut kek);

    let wrapped = wrap_cipher
        .encrypt(
            Nonce::from_slice(&header.wrap_nonce),
            Payload {
                msg: &dek,
                aad: &header_bytes,
            },
        )
        .map_err(|_| CbxError::Corrupted)?;
    if wrapped.len() != WRAPPED_DEK_LEN {
        return Err(CbxError::Corrupted);
    }

    writer.write_all(&header_bytes)?;
    writer.write_all(&wrapped)?;

    let data_cipher = Aes256Gcm::new_from_slice(&dek).map_err(|_| CbxError::Corrupted)?;

    let mut hasher = Sha256::new();
    let mut size: u64 = 0;
    let mut seg_count: u32 = 0;
    let mut buf = vec![0u8; seg_size as usize];
    loop {
        let mut filled = 0usize;
        while filled < buf.len() {
            let n = reader.read(&mut buf[filled..])?;
            if n == 0 {
                break;
            }
            filled += n;
        }
        if filled == 0 {
            break;
        }
        hasher.update(&buf[..filled]);
        size += filled as u64;
        let nonce = seg_nonce(seg_count as u64);
        let ct = data_cipher
            .encrypt(Nonce::from_slice(&nonce), Payload { msg: &buf[..filled], aad: &[] })
            .map_err(|_| CbxError::Corrupted)?;
        writer.write_all(&ct)?;
        seg_count += 1;
        if filled < buf.len() {
            break;
        }
    }
    wipe(&mut buf);
    wipe(&mut dek);

    manifest.size = size;
    manifest.seg_count = seg_count;
    manifest.plain_sha256 = hex::encode(hasher.finalize());

    let manifest_json = serde_json::to_vec(&manifest)?;
    let mut aad_input = Vec::with_capacity(HEADER_LEN + WRAPPED_DEK_LEN);
    aad_input.extend_from_slice(&header_bytes);
    aad_input.extend_from_slice(&wrapped);
    let trailer_aad = Sha256::digest(&aad_input);

    let t_nonce = trailer_gcm_nonce(&header.trailer_nonce);
    let manifest_ct = data_cipher
        .encrypt(
            Nonce::from_slice(&t_nonce),
            Payload {
                msg: &manifest_json,
                aad: &trailer_aad,
            },
        )
        .map_err(|_| CbxError::Corrupted)?;
    if manifest_ct.len() > MAX_MANIFEST_CT_LEN {
        return Err(CbxError::Malformed);
    }
    writer.write_all(&manifest_ct)?;
    writer.write_all(&(manifest_ct.len() as u32).to_be_bytes())?;
    writer.write_all(TRAILER_MAGIC)?;
    writer.flush()?;
    Ok(manifest)
}


/// Result of a full decrypt pass.
pub struct Decrypted {
    pub manifest: Manifest,
}

/// 已解析的对象序言：头部 + wrapped DEK + trailer 清单（正文未解密）。
/// 整块解密与流式解密（stream.rs）共用，保证校验口径与错误码完全一致。
pub(crate) struct ObjectPrologue {
    pub manifest: Manifest,
    pub data_cipher: Aes256Gcm,
    pub seg_size: u64,
    pub body_len: u64,
}

/// 解析并校验对象序言（含 trailer 清单解密与 seg/size/长度一致性检查），
/// 结束时定位到正文起始处。
pub(crate) fn open_prologue<R: Read + Seek>(vmk: &Vmk, reader: &mut R) -> Result<ObjectPrologue> {
    let file_len = reader.seek(SeekFrom::End(0))?;
    if file_len < (HEADER_LEN + WRAPPED_DEK_LEN + TRAILER_SUFFIX_LEN) as u64 {
        return Err(CbxError::Truncated);
    }
    reader.seek(SeekFrom::Start(0))?;
    let mut header_bytes = [0u8; HEADER_LEN];
    reader.read_exact(&mut header_bytes)?;
    let header = Header::from_bytes(&header_bytes)?;
    let mut wrapped = [0u8; WRAPPED_DEK_LEN];
    reader.read_exact(&mut wrapped)?;

    let mut kek = obj_kek(vmk, &header.obj_salt);
    let wrap_cipher = Aes256Gcm::new_from_slice(&kek).map_err(|_| CbxError::Corrupted)?;
    wipe(&mut kek);
    let mut dek_vec = wrap_cipher
        .decrypt(
            Nonce::from_slice(&header.wrap_nonce),
            Payload {
                msg: &wrapped,
                aad: &header_bytes,
            },
        )
        .map_err(|_| CbxError::Corrupted)?;
    if dek_vec.len() != DEK_LEN {
        wipe(&mut dek_vec);
        return Err(CbxError::Corrupted);
    }
    let data_cipher = Aes256Gcm::new_from_slice(&dek_vec).map_err(|_| CbxError::Corrupted)?;
    wipe(&mut dek_vec);

    // Trailer suffix: [u32 ctLen][ "CBX1" ]
    reader.seek(SeekFrom::Start(file_len - TRAILER_SUFFIX_LEN as u64))?;
    let mut suffix = [0u8; TRAILER_SUFFIX_LEN];
    reader.read_exact(&mut suffix)?;
    if &suffix[4..8] != TRAILER_MAGIC {
        return Err(CbxError::Truncated);
    }
    let ct_len = u32::from_be_bytes([suffix[0], suffix[1], suffix[2], suffix[3]]) as usize;
    if ct_len == 0 || ct_len > MAX_MANIFEST_CT_LEN {
        return Err(CbxError::Malformed);
    }
    let trailer_total = ct_len + TRAILER_SUFFIX_LEN;
    let body_end = file_len
        .checked_sub(trailer_total as u64)
        .ok_or(CbxError::Truncated)?;
    if body_end < (HEADER_LEN + WRAPPED_DEK_LEN) as u64 {
        return Err(CbxError::Truncated);
    }
    reader.seek(SeekFrom::Start(body_end))?;
    let mut manifest_ct = vec![0u8; ct_len];
    reader.read_exact(&mut manifest_ct)?;

    let mut aad_input = Vec::with_capacity(HEADER_LEN + WRAPPED_DEK_LEN);
    aad_input.extend_from_slice(&header_bytes);
    aad_input.extend_from_slice(&wrapped);
    let trailer_aad = Sha256::digest(&aad_input);
    let t_nonce = trailer_gcm_nonce(&header.trailer_nonce);
    let manifest_json = data_cipher
        .decrypt(
            Nonce::from_slice(&t_nonce),
            Payload {
                msg: &manifest_ct,
                aad: &trailer_aad,
            },
        )
        .map_err(|_| CbxError::Corrupted)?;
    let manifest: Manifest = serde_json::from_slice(&manifest_json).map_err(|_| CbxError::Corrupted)?;

    let seg = header.seg_size as u64;
    let expected_segs: u64 = if manifest.size == 0 {
        0
    } else {
        (manifest.size + seg - 1) / seg
    };
    if manifest.seg_count as u64 != expected_segs {
        return Err(CbxError::Corrupted);
    }
    let body_start = (HEADER_LEN + WRAPPED_DEK_LEN) as u64;
    let body_len = body_end - body_start;
    let expected_body = manifest.size + expected_segs * TAG_LEN as u64;
    if body_len < expected_body {
        return Err(CbxError::Truncated);
    }
    if body_len != expected_body {
        return Err(CbxError::Corrupted);
    }
    reader.seek(SeekFrom::Start(body_start))?;
    Ok(ObjectPrologue {
        manifest,
        data_cipher,
        seg_size: seg,
        body_len,
    })
}

/// Decrypt a CBOX stream (requires Seek to locate the trailer from the tail).
/// Plaintext is written to `writer` only after header/trailer/AAD are validated;
/// every segment is authenticated before its bytes are released.
pub fn decrypt_object<R: Read + Seek, W: Write>(
    vmk: &Vmk,
    reader: &mut R,
    writer: &mut W,
) -> Result<Decrypted> {
    let prologue = open_prologue(vmk, reader)?;
    let seg = prologue.seg_size;
    let mut hasher = Sha256::new();
    let mut remaining = prologue.manifest.size;
    let mut ct_buf = vec![0u8; seg as usize + TAG_LEN];
    for i in 0..prologue.manifest.seg_count {
        let plain_len = remaining.min(seg) as usize;
        let ct_len_i = plain_len + TAG_LEN;
        reader.read_exact(&mut ct_buf[..ct_len_i])?;
        let nonce = seg_nonce(u64::from(i));
        let pt = prologue
            .data_cipher
            .decrypt(Nonce::from_slice(&nonce), Payload { msg: &ct_buf[..ct_len_i], aad: &[] })
            .map_err(|_| CbxError::Corrupted)?;
        if pt.len() != plain_len {
            return Err(CbxError::Corrupted);
        }
        hasher.update(&pt);
        writer.write_all(&pt)?;
        remaining -= plain_len as u64;
    }
    writer.flush()?;
    let digest = hex::encode(hasher.finalize());
    if !ct_eq(digest.as_bytes(), prologue.manifest.plain_sha256.as_bytes()) {
        return Err(CbxError::ManifestMismatch);
    }
    Ok(Decrypted { manifest: prologue.manifest })
}

pub fn encrypt_object_bytes(vmk: &Vmk, plain: &[u8], manifest: Manifest) -> Result<(Vec<u8>, Manifest)> {
    let mut out = Vec::with_capacity(plain.len() + 256);
    let m = encrypt_object(vmk, &mut &plain[..], &mut out, manifest)?;
    Ok((out, m))
}

pub fn decrypt_object_bytes(vmk: &Vmk, data: &[u8]) -> Result<(Manifest, Vec<u8>)> {
    let mut cur = std::io::Cursor::new(data);
    let mut out = Vec::new();
    let d = decrypt_object(vmk, &mut cur, &mut out)?;
    Ok((d.manifest, out))
}

/// Fast check of the trailer without decrypting the body.
pub fn inspect_header(data: &[u8]) -> Result<Header> {
    if data.len() < HEADER_LEN {
        return Err(CbxError::Truncated);
    }
    let mut b = [0u8; HEADER_LEN];
    b.copy_from_slice(&data[..HEADER_LEN]);
    Header::from_bytes(&b)
}

/// Fill random bytes helper exported for tests / FFI.
pub fn random_bytes(len: usize) -> Result<Vec<u8>> {
    let mut v = vec![0u8; len];
    fill_random(&mut v)?;
    Ok(v)
}

/// used by tests to make sure `fill_random` is wired
#[allow(dead_code)]
fn _assert_random() -> Result<()> {
    let mut x = [0u8; 4];
    fill_random(&mut x)
}
