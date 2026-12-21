//! 流式加解密（begin / update / finish 语义）：单对象分块进出，内存 O(块)。
//!
//! - 加密：[`EncStream::begin`] 写出 CBOX 头部，[`EncStream::update`] 推入明文
//!   （凑满一段即加密落盘），[`EncStream::finish`] 写尾部清单并返回 Manifest；
//!   [`EncStream::abort`] 删除半成品。
//! - 解密：[`DecStream::begin`] 校验头部/trailer 清单（沿用 `format::open_prologue`，
//!   与整块解密同一套校验口径），[`DecStream::read`] 按段认证解密拉取明文；
//!   返回 `Ok(0)` 表示 EOF 且明文 SHA-256 已与清单比对通过。
//!
//! 密钥材料：begin 时从会话 VMK 派生一次性对象 DEK，用 `Zeroizing` 管理，
//! 流结束/丢弃即擦除；段密钥不进入任何全局状态。

use crate::error::{CbxError, Result};
use crate::format::{
    now_unix, obj_kek, open_prologue, seg_nonce, trailer_gcm_nonce, Header, Manifest,
    DEFAULT_SEG_SIZE, DEK_LEN, HEADER_LEN, MAX_MANIFEST_CT_LEN, MAX_SEG_SIZE, TAG_LEN,
    TRAILER_MAGIC, WRAPPED_DEK_LEN,
};
use crate::mem::{wipe, Vmk};
use crate::util::{ct_eq, random_array};
use aes_gcm::aead::{Aead, Payload};
use aes_gcm::{Aes256Gcm, KeyInit, Nonce};
use sha2::{Digest, Sha256};
use std::collections::HashMap;
use std::fs::File;
use std::io::{BufWriter, Read, Write};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{LazyLock, Mutex};
use zeroize::Zeroizing;

/// 流式加密状态机：明文推入 -> CBOX 分段密文落盘。
pub struct EncStream {
    path: PathBuf,
    writer: BufWriter<File>,
    header: Header,
    header_bytes: [u8; HEADER_LEN],
    wrapped: [u8; WRAPPED_DEK_LEN],
    /// 一次性对象 DEK（Zeroizing：drop 即擦除）。
    dek: Zeroizing<[u8; DEK_LEN]>,
    cipher: Aes256Gcm,
    seg_buf: Vec<u8>,
    filled: usize,
    hasher: Sha256,
    size: u64,
    seg_count: u32,
    manifest: Manifest,
}

impl EncStream {
    /// 开始流式加密：写出头部 + wrapped DEK 到 `path`。
    /// `manifest` 的 size/plain_sha256/seg_count 在 finish 时回填。
    pub fn begin(
        vmk: &Vmk,
        path: &Path,
        manifest: Manifest,
        seg_size: u32,
        created_at: u64,
    ) -> Result<Self> {
        if seg_size == 0 || seg_size > MAX_SEG_SIZE {
            return Err(CbxError::Malformed);
        }
        let header = Header::new(created_at, seg_size)?;
        let header_bytes = header.to_bytes();
        let dek = Zeroizing::new(random_array::<DEK_LEN>()?);
        let mut kek = obj_kek(vmk, &header.obj_salt);
        let wrap_cipher = Aes256Gcm::new_from_slice(&kek).map_err(|_| CbxError::Corrupted)?;
        wipe(&mut kek);
        let wrapped_vec = wrap_cipher
            .encrypt(
                Nonce::from_slice(&header.wrap_nonce),
                Payload {
                    msg: &*dek,
                    aad: &header_bytes,
                },
            )
            .map_err(|_| CbxError::Corrupted)?;
        if wrapped_vec.len() != WRAPPED_DEK_LEN {
            return Err(CbxError::Corrupted);
        }
        let mut wrapped = [0u8; WRAPPED_DEK_LEN];
        wrapped.copy_from_slice(&wrapped_vec);
        let cipher = Aes256Gcm::new_from_slice(dek.as_slice()).map_err(|_| CbxError::Corrupted)?;
        if let Some(parent) = path.parent() {
            if !parent.as_os_str().is_empty() {
                std::fs::create_dir_all(parent)?;
            }
        }
        let mut writer = BufWriter::new(File::create(path)?);
        writer.write_all(&header_bytes)?;
        writer.write_all(&wrapped)?;
        Ok(Self {
            path: path.to_path_buf(),
            writer,
            header,
            header_bytes,
            wrapped,
            dek,
            cipher,
            seg_buf: vec![0u8; seg_size as usize],
            filled: 0,
            hasher: Sha256::new(),
            size: 0,
            seg_count: 0,
            manifest,
        })
    }

    /// 默认档位（1 MiB 段）+ 当前时间戳。
    pub fn begin_default(vmk: &Vmk, path: &Path, manifest: Manifest) -> Result<Self> {
        Self::begin(vmk, path, manifest, DEFAULT_SEG_SIZE, now_unix())
    }

    /// 推入一段明文（任意分块大小；凑满一段即加密写盘）。
    pub fn update(&mut self, mut data: &[u8]) -> Result<()> {
        while !data.is_empty() {
            let space = self.seg_buf.len() - self.filled;
            let take = space.min(data.len());
            self.seg_buf[self.filled..self.filled + take].copy_from_slice(&data[..take]);
            self.filled += take;
            data = &data[take..];
            if self.filled == self.seg_buf.len() {
                self.seal_segment()?;
            }
        }
        Ok(())
    }

    fn seal_segment(&mut self) -> Result<()> {
        let n = self.filled;
        let nonce = seg_nonce(self.seg_count as u64);
        let ct = self
            .cipher
            .encrypt(Nonce::from_slice(&nonce), Payload { msg: &self.seg_buf[..n], aad: &[] })
            .map_err(|_| CbxError::Corrupted)?;
        self.writer.write_all(&ct)?;
        self.hasher.update(&self.seg_buf[..n]);
        self.size += n as u64;
        self.seg_count += 1;
        self.filled = 0;
        Ok(())
    }

    /// 收尾：写尾部清单（size / plainSha256 / segCount 回填）并落盘。
    pub fn finish(mut self) -> Result<Manifest> {
        if self.filled > 0 {
            self.seal_segment()?;
        }
        self.manifest.size = self.size;
        self.manifest.seg_count = self.seg_count;
        self.manifest.plain_sha256 = hex::encode(self.hasher.clone().finalize());

        let manifest_json = serde_json::to_vec(&self.manifest)?;
        let mut aad_input = Vec::with_capacity(HEADER_LEN + WRAPPED_DEK_LEN);
        aad_input.extend_from_slice(&self.header_bytes);
        aad_input.extend_from_slice(&self.wrapped);
        let trailer_aad = Sha256::digest(&aad_input);
        let t_nonce = trailer_gcm_nonce(&self.header.trailer_nonce);
        let manifest_ct = self
            .cipher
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
        self.writer.write_all(&manifest_ct)?;
        self.writer.write_all(&(manifest_ct.len() as u32).to_be_bytes())?;
        self.writer.write_all(TRAILER_MAGIC)?;
        self.writer.flush()?;
        Ok(self.manifest.clone())
    }

    /// 中止：丢弃状态并删除半成品文件。
    pub fn abort(self) {
        let path = self.path.clone();
        drop(self); // 先关闭文件句柄（Windows 上打开中的文件无法删除）
        let _ = std::fs::remove_file(&path);
    }
}

impl Drop for EncStream {
    fn drop(&mut self) {
        // 明文段缓冲擦除（DEK 由 Zeroizing 自动擦除）
        wipe(&mut self.seg_buf);
    }
}

/// 流式解密状态机：CBOX 分段密文 -> 明文按需拉取。
pub struct DecStream {
    file: File,
    cipher: Aes256Gcm,
    seg_size: u64,
    /// 尚未读出的明文字节数（manifest.size 剩余）。
    remaining_plain: u64,
    /// 尚未读取的正文字节（含每段 tag）。
    remaining_ct: u64,
    seg_index: u64,
    out_buf: Vec<u8>,
    out_pos: usize,
    out_valid: usize,
    hasher: Sha256,
    expected_sha: String,
    manifest: Manifest,
    /// 已到 EOF（校验通过）。
    done: bool,
    /// 最终 SHA 校验失败：后续 read 持续报错，防止误报 EOF。
    failed: bool,
}

impl DecStream {
    /// 打开 CBOX 文件并完成头部/trailer 清单校验（正文未解密）。
    pub fn begin(vmk: &Vmk, path: &Path) -> Result<Self> {
        let mut file = File::open(path)?;
        let prologue = open_prologue(vmk, &mut file)?;
        let seg = prologue.seg_size;
        Ok(Self {
            file,
            cipher: prologue.data_cipher,
            seg_size: seg,
            remaining_plain: prologue.manifest.size,
            remaining_ct: prologue.body_len,
            seg_index: 0,
            out_buf: vec![0u8; seg as usize + TAG_LEN],
            out_pos: 0,
            out_valid: 0,
            hasher: Sha256::new(),
            expected_sha: prologue.manifest.plain_sha256.clone(),
            manifest: prologue.manifest,
            done: false,
            failed: false,
        })
    }

    /// 清单（文件名/大小/SHA-256 等）。
    pub fn manifest(&self) -> &Manifest {
        &self.manifest
    }

    /// 拉取解密明文；返回 `Ok(0)` 表示 EOF 且 SHA-256 校验通过。
    /// `out` 不得为空。每段密文先认证后释放，段内不落未认证明文。
    pub fn read(&mut self, out: &mut [u8]) -> Result<usize> {
        if self.failed {
            return Err(CbxError::ManifestMismatch);
        }
        if out.is_empty() {
            return Err(CbxError::Malformed);
        }
        if self.out_pos == self.out_valid && self.remaining_plain > 0 {
            self.load_segment()?;
        }
        if self.out_pos == self.out_valid {
            if self.done {
                return Ok(0);
            }
            // 全部明文已交付：最终 SHA-256 与清单比对
            let digest = hex::encode(self.hasher.clone().finalize());
            if !ct_eq(digest.as_bytes(), self.expected_sha.as_bytes()) {
                self.failed = true;
                return Err(CbxError::ManifestMismatch);
            }
            self.done = true;
            return Ok(0);
        }
        let n = (self.out_valid - self.out_pos).min(out.len());
        out[..n].copy_from_slice(&self.out_buf[self.out_pos..self.out_pos + n]);
        self.out_pos += n;
        Ok(n)
    }

    fn load_segment(&mut self) -> Result<()> {
        let plain_len = self.remaining_plain.min(self.seg_size) as usize;
        let ct_len = plain_len + TAG_LEN;
        if self.remaining_ct < ct_len as u64 {
            return Err(CbxError::Truncated);
        }
        self.file.read_exact(&mut self.out_buf[..ct_len])?;
        let nonce = seg_nonce(self.seg_index);
        let pt = self
            .cipher
            .decrypt(Nonce::from_slice(&nonce), Payload { msg: &self.out_buf[..ct_len], aad: &[] })
            .map_err(|_| CbxError::Corrupted)?;
        if pt.len() != plain_len {
            return Err(CbxError::Corrupted);
        }
        self.out_buf[..pt.len()].copy_from_slice(&pt);
        self.hasher.update(&self.out_buf[..pt.len()]);
        self.out_valid = pt.len();
        self.out_pos = 0;
        self.remaining_plain -= pt.len() as u64;
        self.remaining_ct -= ct_len as u64;
        self.seg_index += 1;
        Ok(())
    }
}

impl Drop for DecStream {
    fn drop(&mut self) {
        // 明文段缓冲擦除（DEK 已在 begin 解包后即时擦除）
        wipe(&mut self.out_buf);
    }
}

// ------------------------- 流句柄注册表（供 FFI 使用） -------------------------

enum StreamState {
    Enc(EncStream),
    Dec(DecStream),
}

static STREAMS: LazyLock<Mutex<HashMap<u64, StreamState>>> =
    LazyLock::new(|| Mutex::new(HashMap::new()));
static NEXT_ID: AtomicU64 = AtomicU64::new(1);

fn alloc(state: StreamState) -> u64 {
    let id = NEXT_ID.fetch_add(1, Ordering::Relaxed);
    STREAMS.lock().unwrap().insert(id, state);
    id
}

/// 开始流式加密（默认 1 MiB 段）；返回流句柄。
pub fn enc_begin(session_id: u64, path: &Path, manifest: Manifest) -> Result<u64> {
    let stream = crate::session::with_vmk(session_id, |vmk| {
        EncStream::begin_default(vmk, path, manifest)
    })?;
    Ok(alloc(StreamState::Enc(stream)))
}

/// 推入明文分块。
pub fn enc_update(id: u64, data: &[u8]) -> Result<()> {
    let mut guard = STREAMS.lock().unwrap();
    match guard.get_mut(&id) {
        Some(StreamState::Enc(e)) => e.update(data),
        Some(StreamState::Dec(_)) => Err(CbxError::Malformed),
        None => Err(CbxError::BadSession),
    }
}

/// 收尾并释放加密流。
pub fn enc_finish(id: u64) -> Result<Manifest> {
    let mut guard = STREAMS.lock().unwrap();
    match guard.remove(&id) {
        Some(StreamState::Enc(e)) => e.finish(),
        Some(other) => {
            guard.insert(id, other);
            Err(CbxError::Malformed)
        }
        None => Err(CbxError::BadSession),
    }
}

/// 打开流式解密；返回 (流句柄, 清单)。
pub fn dec_begin(session_id: u64, path: &Path) -> Result<(u64, Manifest)> {
    let (stream, manifest) = crate::session::with_vmk(session_id, |vmk| {
        let s = DecStream::begin(vmk, path)?;
        let m = s.manifest().clone();
        Ok((s, m))
    })?;
    Ok((alloc(StreamState::Dec(stream)), manifest))
}

/// 拉取解密明文（Ok(0) = EOF 且校验通过）。
pub fn dec_read(id: u64, out: &mut [u8]) -> Result<usize> {
    let mut guard = STREAMS.lock().unwrap();
    match guard.get_mut(&id) {
        Some(StreamState::Dec(d)) => d.read(out),
        Some(StreamState::Enc(_)) => Err(CbxError::Malformed),
        None => Err(CbxError::BadSession),
    }
}

/// 释放流（幂等）：未收尾的加密流删除半成品文件。
pub fn close(id: u64) {
    let removed = STREAMS.lock().unwrap().remove(&id);
    if let Some(StreamState::Enc(e)) = removed {
        e.abort();
    }
}
