//! CipherShield standalone offline backup recovery.
//!
//! Reads a CBBX v1 full-vault backup, unlocks its *hardware-unbound* meta with the
//! backup's own master password (or recovery key), decrypts the vault index and
//! each original file with the same `cbx_core` primitives used by the app, and
//! writes plaintext files to a user-selected folder. The backup file is opened
//! read-only and never modified. No network, no Android, no installed app needed.

use std::collections::HashSet;
use std::fmt;
use std::fs::{self, File, OpenOptions};
use std::io::{self, Read, Seek, SeekFrom, Write};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Arc;
use std::time::{SystemTime, UNIX_EPOCH};

use cbx_core::error::CbxError;
use cbx_core::format::decrypt_object;
use cbx_core::index::decrypt_index;
use cbx_core::mem::Vmk;
use cbx_core::vault::VaultMeta;
use serde::Serialize;

pub const TOOL_NAME: &str = "CipherShield Recover";
pub const TOOL_VERSION: &str = env!("CARGO_PKG_VERSION");
pub const MANIFEST_FILE_NAME: &str = "恢复清单.json";

const CBBX_HEADER_LEN: u64 = 18;
const CBBX_TAIL_LEN: u64 = 18;
const CBBX_VERSION: u16 = 1;
const MAX_META_BYTES: u64 = 1024 * 1024;
const MAX_INDEX_BYTES: u64 = 256 * 1024 * 1024;

#[derive(Debug)]
pub enum RecoverError {
    Io(io::Error),
    Format(String),
    Unlock(String),
    Crypto(String),
    Output(String),
}

impl fmt::Display for RecoverError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            RecoverError::Io(e) => write!(f, "文件读写出错：{e}"),
            RecoverError::Format(m) => write!(f, "{m}"),
            RecoverError::Unlock(m) => write!(f, "{m}"),
            RecoverError::Crypto(m) => write!(f, "{m}"),
            RecoverError::Output(m) => write!(f, "{m}"),
        }
    }
}

impl std::error::Error for RecoverError {}

impl From<io::Error> for RecoverError {
    fn from(e: io::Error) -> Self {
        RecoverError::Io(e)
    }
}

/// 恢复取消标志。可跨线程克隆：GUI 在收到关闭请求时调用 [`CancelToken::cancel`]，
/// [`BackupPackage::decrypt_to_cancellable`] 会在每个条目开始前检查并停止，
/// 已完成的文件与恢复清单仍会保留，当前条目的 `.cbx-part` 不会残留。
#[derive(Clone, Default)]
pub struct CancelToken {
    flag: Arc<AtomicBool>,
}

impl CancelToken {
    pub fn new() -> Self {
        Self::default()
    }

    pub fn cancel(&self) {
        self.flag.store(true, Ordering::SeqCst);
    }

    /// 复用同一个 token 开始新一轮恢复前清除取消状态。
    pub fn reset(&self) {
        self.flag.store(false, Ordering::SeqCst);
    }

    pub fn is_cancelled(&self) -> bool {
        self.flag.load(Ordering::SeqCst)
    }
}

/// GUI 文本输入框的归一化策略（纯函数，便于单测）。
pub mod input_policy {
    /// 主密码 / 恢复密钥必须原样使用：首尾空格也属于口令（App 原样保存密码）。
    pub fn secret_input(raw: &str) -> &str {
        raw
    }

    /// 备份包、输出目录等路径输入忽略首尾空白。
    pub fn path_input(raw: &str) -> &str {
        raw.trim()
    }
}

fn cbx_err_text(e: &CbxError) -> String {
    match e {
        CbxError::BadPassword => "密码不正确".to_string(),
        CbxError::Duress => "胁迫密码不能用于解密真实数据".to_string(),
        CbxError::Delete => "删除密码不能用于解密备份".to_string(),
        CbxError::Corrupted => "密文认证失败（数据损坏或被改动）".to_string(),
        CbxError::ManifestMismatch => "解密后内容的 SHA-256 与文件头记录不一致".to_string(),
        CbxError::Truncated => "数据不完整（被截断）".to_string(),
        CbxError::Malformed => "格式错误".to_string(),
        CbxError::BackupTruncated => "备份包不完整（被截断）".to_string(),
        CbxError::BackupMalformed(m) => format!("备份包格式错误：{m}"),
        CbxError::HardwareRequired => "需要原机硬件密钥（硬件绑定库）".to_string(),
        CbxError::Meta(m) => format!("元数据异常：{m}"),
        other => format!("{other}"),
    }
}

fn now_unix() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_secs())
        .unwrap_or(0)
}

// ---------------------------------------------------------------------------
// CBBX v1 streaming archive reader
// ---------------------------------------------------------------------------

#[derive(Clone, Debug)]
pub struct ArchiveEntry {
    pub path: String,
    pub offset: u64,
    pub size: u64,
}

/// Read-only random-access view of a CBBX v1 archive. Parses and validates the
/// complete entry catalog up front but never loads entry payloads into memory.
pub struct Archive {
    file: File,
    file_count: u32,
    data_bytes: u64,
    backup_bytes: u64,
    entries: Vec<ArchiveEntry>,
}

fn bad_format(msg: impl Into<String>) -> RecoverError {
    RecoverError::Format(msg.into())
}

fn read_at(file: &mut File, offset: u64, dst: &mut [u8]) -> Result<(), RecoverError> {
    file.seek(SeekFrom::Start(offset))?;
    file.read_exact(dst)
        .map_err(|_| bad_format("备份包结构不完整（读取越界或被截断）"))
}

fn valid_archive_path(path: &str) -> bool {
    if path.is_empty() || path.len() > 4096 || path.contains('\0') || path.contains('\\') {
        return false;
    }
    if path.starts_with('/') || path.ends_with('/') {
        return false;
    }
    path.split('/').all(|seg| {
        !seg.is_empty()
            && seg != "."
            && seg != ".."
            && !seg.contains(':')
            && !seg.chars().any(|c| c.is_control())
    })
}

impl Archive {
    pub fn open(path: &Path) -> Result<Self, RecoverError> {
        let mut file = File::open(path).map_err(|e| {
            RecoverError::Format(format!("无法打开备份包 {}：{e}", path.display()))
        })?;
        let length = file.metadata()?.len();
        if length < CBBX_HEADER_LEN + CBBX_TAIL_LEN {
            return Err(bad_format("这不是有效的 CBBX 备份包：文件太短"));
        }
        let mut header = [0u8; 18];
        read_at(&mut file, 0, &mut header)?;
        if &header[0..4] != b"CBBX" {
            return Err(bad_format(
                "这不是有效的 CBBX 备份包（缺少 CBBX 标记）。请选择密盾“整库备份”导出的 .cbbx 文件。",
            ));
        }
        let version = u16::from_be_bytes([header[4], header[5]]);
        if version != CBBX_VERSION {
            return Err(bad_format(format!(
                "不支持的备份包版本 {version}（本工具支持 CBBX v{CBBX_VERSION}）"
            )));
        }
        let file_count = u32::from_be_bytes([header[6], header[7], header[8], header[9]]);
        let data_bytes = u64::from_be_bytes(header[10..18].try_into().unwrap());
        let mut tail = [0u8; 18];
        read_at(&mut file, length - CBBX_TAIL_LEN, &mut tail)?;
        if &tail[0..4] != b"CBXE" {
            return Err(bad_format("备份包不完整（缺少 CBXE 结尾标记，可能导出中断或被截断）"));
        }
        let tail_version = u16::from_be_bytes([tail[4], tail[5]]);
        let tail_count = u32::from_be_bytes([tail[6], tail[7], tail[8], tail[9]]);
        let tail_bytes = u64::from_be_bytes(tail[10..18].try_into().unwrap());
        if tail_version != version || tail_count != file_count || tail_bytes != data_bytes {
            return Err(bad_format("备份包头部与尾部记录不一致（可能被截断或损坏）"));
        }
        let data_end = length - CBBX_TAIL_LEN;
        let mut position = CBBX_HEADER_LEN;
        let mut entries: Vec<ArchiveEntry> = Vec::new();
        let mut seen: HashSet<String> = HashSet::new();
        let mut sum: u64 = 0;
        for _ in 0..file_count {
            if position + 10 > data_end {
                return Err(bad_format("备份包条目标题越界（可能被截断）"));
            }
            let mut head = [0u8; 10];
            read_at(&mut file, position, &mut head)?;
            let path_len = u64::from(u16::from_be_bytes([head[0], head[1]]));
            let data_len = u64::from_be_bytes(head[2..10].try_into().unwrap());
            if path_len == 0 || path_len > 65535 {
                return Err(bad_format("备份包内条目路径长度非法"));
            }
            let path_start = position + 10;
            let data_start = path_start
                .checked_add(path_len)
                .ok_or_else(|| bad_format("备份包条目位置溢出"))?;
            let entry_end = data_start
                .checked_add(data_len)
                .ok_or_else(|| bad_format("备份包条目长度溢出"))?;
            if entry_end > data_end {
                return Err(bad_format("备份包条目数据越界（文件可能被截断或篡改）"));
            }
            let mut path_buf = vec![0u8; path_len as usize];
            read_at(&mut file, path_start, &mut path_buf)?;
            let entry_path = String::from_utf8(path_buf)
                .map_err(|_| bad_format("备份包内条目路径不是合法 UTF-8"))?;
            if !valid_archive_path(&entry_path) {
                return Err(bad_format(format!(
                    "备份包内条目路径不安全或不合法：{entry_path}"
                )));
            }
            if !seen.insert(entry_path.clone()) {
                return Err(bad_format(format!("备份包内存在重复条目：{entry_path}")));
            }
            sum = sum
                .checked_add(data_len)
                .ok_or_else(|| bad_format("备份包数据总大小溢出"))?;
            entries.push(ArchiveEntry {
                path: entry_path,
                offset: data_start,
                size: data_len,
            });
            position = entry_end;
        }
        if position != data_end {
            return Err(bad_format("备份包条目结束位置与尾部记录不一致（可能有尾随数据）"));
        }
        if sum != data_bytes {
            return Err(bad_format("备份包数据字节合计与头部记录不一致"));
        }
        Ok(Self {
            file,
            file_count,
            data_bytes,
            backup_bytes: length,
            entries,
        })
    }

    pub fn file_count(&self) -> u32 {
        self.file_count
    }

    pub fn data_bytes(&self) -> u64 {
        self.data_bytes
    }

    pub fn backup_bytes(&self) -> u64 {
        self.backup_bytes
    }

    pub fn entry(&self, path: &str) -> Option<&ArchiveEntry> {
        self.entries.iter().find(|e| e.path == path)
    }

    pub fn read_entry_bytes(&self, path: &str, max_bytes: u64) -> Result<Option<Vec<u8>>, RecoverError> {
        let Some(entry) = self.entry(path) else {
            return Ok(None);
        };
        if entry.size > max_bytes {
            return Err(bad_format(format!(
                "备份包内 {path} 过大（{} 字节，超过允许的 {max_bytes} 字节）",
                entry.size
            )));
        }
        let mut file = self.file.try_clone()?;
        file.seek(SeekFrom::Start(entry.offset))?;
        let mut buf = vec![0u8; entry.size as usize];
        file.read_exact(&mut buf)
            .map_err(|_| bad_format(format!("读取备份包条目 {path} 时数据不完整")))?;
        Ok(Some(buf))
    }

    fn entry_reader(&self, entry: &ArchiveEntry) -> Result<EntryReader, RecoverError> {
        Ok(EntryReader {
            file: self.file.try_clone()?,
            start: entry.offset,
            len: entry.size,
            pos: 0,
        })
    }
}

struct EntryReader {
    file: File,
    start: u64,
    len: u64,
    pos: u64,
}

impl Read for EntryReader {
    fn read(&mut self, buf: &mut [u8]) -> io::Result<usize> {
        if self.pos >= self.len || buf.is_empty() {
            return Ok(0);
        }
        let want = ((self.len - self.pos) as usize).min(buf.len());
        self.file.seek(SeekFrom::Start(self.start.saturating_add(self.pos)))?;
        let n = self.file.read(&mut buf[..want])?;
        self.pos = self.pos.saturating_add(n as u64);
        Ok(n)
    }
}

impl Seek for EntryReader {
    fn seek(&mut self, style: SeekFrom) -> io::Result<u64> {
        let next: i128 = match style {
            SeekFrom::Start(n) => n as i128,
            SeekFrom::Current(n) => self.pos as i128 + n as i128,
            SeekFrom::End(n) => self.len as i128 + n as i128,
        };
        if next < 0 || next > u64::MAX as i128 {
            return Err(io::Error::new(
                io::ErrorKind::InvalidInput,
                "invalid seek to a negative or overflowing position",
            ));
        }
        self.pos = next as u64;
        Ok(self.pos)
    }
}

// ---------------------------------------------------------------------------
// Backup inspection / unlock
// ---------------------------------------------------------------------------

#[derive(Clone, Debug, Serialize)]
pub struct BackupSummary {
    pub file_count: u32,
    pub data_bytes: u64,
    pub backup_bytes: u64,
    pub schema: u32,
    /// 内嵌硬件绑定（schema 2 / hardware_slot）：独立工具不能用主密码解密，
    /// 但 recovery_slot 不依赖 H，仍可用该备份的恢复密钥解出 VMK。
    pub hardware_bound: bool,
    pub has_recovery_slot: bool,
    pub kdf_m_kib: u32,
    pub kdf_t: u32,
    pub kdf_p: u32,
}

pub struct BackupPackage {
    archive: Archive,
    meta: VaultMeta,
    summary: BackupSummary,
}

impl BackupPackage {
    pub fn open(path: &Path) -> Result<Self, RecoverError> {
        let archive = Archive::open(path)?;
        let meta_bytes = archive
            .read_entry_bytes("vault.meta", MAX_META_BYTES)?
            .ok_or_else(|| bad_format("备份包缺少 vault.meta，不是密盾整库备份"))?;
        let meta_text = std::str::from_utf8(&meta_bytes)
            .map_err(|_| bad_format("备份包内的 vault.meta 不是合法 UTF-8"))?;
        let meta = VaultMeta::from_json_lenient(meta_text)
            .map_err(|e| RecoverError::Format(format!("备份包内 vault.meta 元数据异常：{e}")))?;
        let summary = BackupSummary {
            file_count: archive.file_count(),
            data_bytes: archive.data_bytes(),
            backup_bytes: archive.backup_bytes(),
            schema: meta.schema,
            hardware_bound: meta.hardware_slot.is_some(),
            has_recovery_slot: meta.recovery_slot.is_some() && meta.recovery_salt.is_some(),
            kdf_m_kib: meta.kdf.m_kib,
            kdf_t: meta.kdf.t,
            kdf_p: meta.kdf.p,
        };
        Ok(Self {
            archive,
            meta,
            summary,
        })
    }

    pub fn summary(&self) -> &BackupSummary {
        &self.summary
    }

    pub fn archive(&self) -> &Archive {
        &self.archive
    }

    /// Verify the backup's original master password (the password set when this
    /// backup was created, not the password of any current app vault).
    pub fn unlock_password(&self, password: &str) -> Result<Vmk, RecoverError> {
        if password.is_empty() {
            return Err(RecoverError::Unlock("请输入这份备份创建时的主密码".into()));
        }
        if self.summary.hardware_bound {
            return Err(RecoverError::Unlock(
                "这份备份内嵌了硬件绑定元数据，主密码需要原手机的硬件密钥才能解开；\
                 本工具无法做到。请尝试用该备份的恢复密钥，或在原设备/原 App 中恢复后\
                 重新导出硬件解绑备份。"
                    .into(),
            ));
        }
        match self.meta.unlock(password) {
            Ok(vmk) => Ok(vmk),
            Err(CbxError::BadPassword) => Err(RecoverError::Unlock(
                "主密码不正确。请输入创建这份备份时使用的旧主密码（不是当前新建保险库的密码）。"
                    .into(),
            )),
            Err(CbxError::Duress) => Err(RecoverError::Unlock(
                "输入的是胁迫密码，不能解密真实数据。请输入该备份的主密码，或使用恢复密钥。"
                    .into(),
            )),
            Err(CbxError::Delete) => Err(RecoverError::Unlock(
                "输入的是删除密码，不能解密备份。请输入该备份的主密码，或使用恢复密钥。"
                    .into(),
            )),
            Err(e) => Err(RecoverError::Unlock(format!(
                "无法用主密码打开这份备份：{}",
                cbx_err_text(&e)
            ))),
        }
    }

    /// Unlock the VMK through the backup's recovery-key slot. This works for both
    /// hardware-unbound and legacy hardware-bound backups because the recovery slot
    /// wraps the VMK without the device hardware secret.
    pub fn unlock_recovery(&self, recovery_key: &str) -> Result<Vmk, RecoverError> {
        if recovery_key.trim().is_empty() {
            return Err(RecoverError::Unlock("请输入这份备份的恢复密钥".into()));
        }
        if !self.summary.has_recovery_slot {
            return Err(RecoverError::Unlock(
                "这份备份没有保留恢复密钥槽，无法用恢复密钥解密；请改用备份的主密码。".into(),
            ));
        }
        match self.meta.unlock_with_recovery(recovery_key) {
            Ok(vmk) => Ok(vmk),
            Err(CbxError::BadPassword) => Err(RecoverError::Unlock(
                "恢复密钥不正确。请输入该备份创建时保存的恢复密钥（忽略短横线/空格，大小写不敏感）。"
                    .into(),
            )),
            Err(e) => Err(RecoverError::Unlock(format!(
                "无法用恢复密钥打开这份备份：{}",
                cbx_err_text(&e)
            ))),
        }
    }

    /// Decrypt the index and return a read-only listing of its entries.
    pub fn list(&self, vmk: &Vmk) -> Result<BackupListing, RecoverError> {
        // An untouched/empty vault has vault.meta but no index.enc. That is a valid
        // backup with zero recoverable files. If index.enc exists, it must decrypt.
        let Some(index_ct) = self.archive.read_entry_bytes("index.enc", MAX_INDEX_BYTES)? else {
            return Ok(BackupListing {
                entries: Vec::new(),
                albums: Vec::new(),
            });
        };
        let plain = decrypt_index(vmk, &index_ct).map_err(|e| {
            RecoverError::Crypto(format!(
                "无法解密备份索引：{}（密码/恢复密钥与备份不匹配，或数据已损坏）",
                cbx_err_text(&e)
            ))
        })?;
        parse_listing(&self.archive, &plain)
    }

    /// Decrypt every recoverable original file into `output_dir` and write a
    /// restore report. The output directory must be new or empty.
    pub fn decrypt_to(
        &self,
        vmk: &Vmk,
        output_dir: &Path,
        options: &ExtractOptions,
        on_event: &mut dyn FnMut(RecoverEvent),
    ) -> Result<RecoveryReport, RecoverError> {
        self.decrypt_to_cancellable(vmk, output_dir, options, &CancelToken::new(), on_event)
    }

    /// Same as [`BackupPackage::decrypt_to`], but stops at the next entry boundary
    /// once `cancel` is set. Files already recovered are kept, no `.cbx-part` is
    /// left behind, and the restore manifest is still written with
    /// `cancelled: true` so the user can see what was completed.
    pub fn decrypt_to_cancellable(
        &self,
        vmk: &Vmk,
        output_dir: &Path,
        options: &ExtractOptions,
        cancel: &CancelToken,
        on_event: &mut dyn FnMut(RecoverEvent),
    ) -> Result<RecoveryReport, RecoverError> {
        let listing = self.list(vmk)?;
        prepare_output_dir(output_dir)?;

        let total = listing.entries.len();
        let planned = listing
            .entries
            .iter()
            .filter(|e| options.include_recycled || !e.recycled)
            .count();
        on_event(RecoverEvent::Started {
            total_entries: total,
            to_recover: planned,
        });

        let mut report = RecoveryReport {
            tool: TOOL_NAME.to_string(),
            tool_version: TOOL_VERSION.to_string(),
            generated_at_unix: now_unix(),
            backup_file_count: self.summary.file_count,
            backup_data_bytes: self.summary.data_bytes,
            entries_total: total,
            recovered: 0,
            failed: 0,
            skipped: 0,
            cancelled: false,
            files: Vec::new(),
            failures: Vec::new(),
            albums: listing.albums.clone(),
        };
        let mut used_names: HashSet<String> = HashSet::new();

        for (zero_idx, entry) in listing.entries.iter().enumerate() {
            let ordinal = zero_idx + 1;
            // 取消检查放在条目边界：当前条目要么已完整落盘并校验，要么已在
            // recover_one 内失败并清理 .cbx-part，此时不会有临时明文残留。
            if cancel.is_cancelled() {
                report.cancelled = true;
                break;
            }
            if entry.recycled && !options.include_recycled {
                report.skipped += 1;
                on_event(RecoverEvent::EntryFinished {
                    index: ordinal,
                    total,
                    name: entry.file_name.clone(),
                    ok: true,
                    message: Some("已跳过（回收站项目）".into()),
                });
                continue;
            }
            on_event(RecoverEvent::EntryStarted {
                index: ordinal,
                total,
                name: entry.file_name.clone(),
            });
            match self.recover_one(vmk, entry, output_dir, &mut used_names) {
                Ok(saved) => {
                    report.recovered += 1;
                    on_event(RecoverEvent::EntryFinished {
                        index: ordinal,
                        total,
                        name: entry.file_name.clone(),
                        ok: true,
                        message: None,
                    });
                    report.files.push(saved);
                }
                Err(reason) => {
                    report.failed += 1;
                    on_event(RecoverEvent::EntryFinished {
                        index: ordinal,
                        total,
                        name: entry.file_name.clone(),
                        ok: false,
                        message: Some(reason.clone()),
                    });
                    report.failures.push(FailureInfo {
                        id: entry.id.clone(),
                        file_name: entry.file_name.clone(),
                        reason,
                    });
                }
            }
        }

        // The report is written even when individual files failed, so users can
        // see exactly what was recovered. Manifest name is fixed at output root.
        let manifest_path = output_dir.join(MANIFEST_FILE_NAME);
        let manifest_json = serde_json::to_vec_pretty(&report)
            .map_err(|e| RecoverError::Output(format!("生成恢复清单失败：{e}")))?;
        fs::write(&manifest_path, manifest_json)?;
        on_event(RecoverEvent::Finished {
            recovered: report.recovered,
            failed: report.failed,
            skipped: report.skipped,
        });
        Ok(report)
    }

    fn recover_one(
        &self,
        vmk: &Vmk,
        entry: &EntryInfo,
        output_dir: &Path,
        used_names: &mut HashSet<String>,
    ) -> Result<RecoveredFile, String> {
        let Some(object_path) = entry.object_path.as_deref() else {
            return Err("索引中的条目 id 不合法，无法定位密文对象".into());
        };
        let Some(archive_entry) = self.archive.entry(object_path) else {
            return Err(format!("备份包中缺少对象文件 {object_path}"));
        };
        let folder = output_folder_for(entry);
        let dir = output_dir.join(folder);
        fs::create_dir_all(&dir).map_err(|e| format!("无法创建输出目录 {}：{e}", dir.display()))?;
        let (base_name, final_path) = unique_output_path(&dir, &entry.file_name, &entry.id, used_names);
        let temp_path = dir.join(format!(".{base_name}.cbx-part"));
        let _ = fs::remove_file(&temp_path);

        let result: Result<(), String> = (|| {
            let mut reader = self
                .archive
                .entry_reader(archive_entry)
                .map_err(|e| format!("读取对象 {object_path} 失败：{e}"))?;
            let output = OpenOptions::new()
                .write(true)
                .create_new(true)
                .open(&temp_path)
                .map_err(|e| format!("无法创建临时输出文件：{e}"))?;
            let mut writer = io::BufWriter::with_capacity(1024 * 1024, output);
            let decrypted = decrypt_object(vmk, &mut reader, &mut writer)
                .map_err(|e| format!("解密失败：{}", cbx_err_text(&e)))?;
            writer
                .flush()
                .map_err(|e| format!("写入输出文件失败：{e}"))?;
            drop(writer);

            // Cross-check the authenticated manifest against the vault index.
            if entry.plain_size > 0 && decrypted.manifest.size != entry.plain_size {
                return Err(format!(
                    "解密结果大小（{}）与索引记录（{}）不一致",
                    decrypted.manifest.size, entry.plain_size
                ));
            }
            if !entry.plain_sha256.is_empty()
                && !decrypted.manifest.plain_sha256.eq_ignore_ascii_case(&entry.plain_sha256)
            {
                return Err("解密结果的 SHA-256 与索引记录不一致".into());
            }
            fs::rename(&temp_path, &final_path)
                .map_err(|e| format!("保存解密文件失败：{e}"))?;
            Ok(())
        })();
        if let Err(message) = result {
            let _ = fs::remove_file(&temp_path);
            return Err(message);
        }
        let saved_as = format!("{folder}/{base_name}");
        Ok(RecoveredFile {
            id: entry.id.clone(),
            kind: entry.kind.clone(),
            file_name: entry.file_name.clone(),
            saved_as,
            plain_size: entry.plain_size,
            plain_sha256: entry.plain_sha256.clone(),
            verified: true,
            recycled: entry.recycled,
            taken_at: entry.taken_at,
            favorite: entry.favorite,
            note: entry.note.clone(),
            album_ids: entry.album_ids.clone(),
            width: entry.width,
            height: entry.height,
            duration_ms: entry.duration_ms,
        })
    }
}

// ---------------------------------------------------------------------------
// Index parsing / output naming / reports
// ---------------------------------------------------------------------------

#[derive(Clone, Debug, Serialize)]
pub struct EntryInfo {
    pub id: String,
    pub kind: String,
    pub file_name: String,
    pub rel_path: Option<String>,
    pub plain_size: u64,
    pub plain_sha256: String,
    pub taken_at: i64,
    pub imported_at: i64,
    pub favorite: bool,
    pub recycled: bool,
    pub note: String,
    pub album_ids: Vec<String>,
    pub width: u64,
    pub height: u64,
    pub duration_ms: Option<u64>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub object_path: Option<String>,
    pub has_object: bool,
}

#[derive(Clone, Debug, Serialize)]
pub struct AlbumInfo {
    pub id: String,
    pub name: String,
}

#[derive(Clone, Debug, Serialize)]
pub struct BackupListing {
    pub entries: Vec<EntryInfo>,
    pub albums: Vec<AlbumInfo>,
}

#[derive(Clone, Debug, Serialize)]
pub struct RecoveredFile {
    pub id: String,
    pub kind: String,
    pub file_name: String,
    pub saved_as: String,
    pub plain_size: u64,
    pub plain_sha256: String,
    pub verified: bool,
    pub recycled: bool,
    pub taken_at: i64,
    pub favorite: bool,
    pub note: String,
    pub album_ids: Vec<String>,
    pub width: u64,
    pub height: u64,
    pub duration_ms: Option<u64>,
}

#[derive(Clone, Debug, Serialize)]
pub struct FailureInfo {
    pub id: String,
    pub file_name: String,
    pub reason: String,
}

#[derive(Clone, Debug, Serialize)]
pub struct RecoveryReport {
    pub tool: String,
    pub tool_version: String,
    pub generated_at_unix: u64,
    pub backup_file_count: u32,
    pub backup_data_bytes: u64,
    pub entries_total: usize,
    pub recovered: usize,
    pub failed: usize,
    pub skipped: usize,
    /// 用户/调用方在完成全部条目前请求取消；此时 recovered/failed/skipped
    /// 只统计已经处理过的条目，其余条目未处理。
    pub cancelled: bool,
    pub files: Vec<RecoveredFile>,
    pub failures: Vec<FailureInfo>,
    pub albums: Vec<AlbumInfo>,
}

#[derive(Clone, Debug)]
pub struct ExtractOptions {
    /// 默认恢复所有条目（包括回收站，输出到「回收站」子目录）；false 则跳过回收站。
    pub include_recycled: bool,
}

impl Default for ExtractOptions {
    fn default() -> Self {
        Self {
            include_recycled: true,
        }
    }
}

pub enum RecoverEvent {
    Started {
        total_entries: usize,
        to_recover: usize,
    },
    EntryStarted {
        index: usize,
        total: usize,
        name: String,
    },
    EntryFinished {
        index: usize,
        total: usize,
        name: String,
        ok: bool,
        message: Option<String>,
    },
    Finished {
        recovered: usize,
        failed: usize,
        skipped: usize,
    },
}

fn object_path_for(id: &str) -> Option<String> {
    if id.is_empty() || id.len() > 128 {
        return None;
    }
    if !id
        .chars()
        .all(|c| c.is_ascii_alphanumeric() || c == '_' || c == '-')
    {
        return None;
    }
    Some(format!("objects/{id}.cbox"))
}

fn u64_field(value: &serde_json::Value, key: &str) -> u64 {
    value.get(key).and_then(|v| v.as_u64()).unwrap_or(0)
}

fn i64_field(value: &serde_json::Value, key: &str) -> i64 {
    value.get(key).and_then(|v| v.as_i64()).unwrap_or(0)
}

fn parse_listing(archive: &Archive, index_plain: &[u8]) -> Result<BackupListing, RecoverError> {
    let root: serde_json::Value = serde_json::from_slice(index_plain)
        .map_err(|_| bad_format("解密后的索引不是合法 JSON（备份可能已损坏）"))?;
    let raw_entries = root
        .get("entries")
        .and_then(|v| v.as_array())
        .ok_or_else(|| bad_format("索引缺少 entries 数组"))?;
    let mut entries: Vec<EntryInfo> = Vec::with_capacity(raw_entries.len());
    for raw in raw_entries {
        let id = raw
            .get("id")
            .and_then(|v| v.as_str())
            .unwrap_or("")
            .to_string();
        let kind = raw
            .get("kind")
            .and_then(|v| v.as_str())
            .unwrap_or("file")
            .to_string();
        let file_name = raw
            .get("fileName")
            .and_then(|v| v.as_str())
            .unwrap_or("")
            .to_string();
        let album_ids: Vec<String> = raw
            .get("albumIds")
            .and_then(|v| v.as_array())
            .map(|a| {
                a.iter()
                    .filter_map(|x| x.as_str().map(|s| s.to_string()))
                    .collect()
            })
            .unwrap_or_default();
        let object_path = object_path_for(&id);
        let object_entry = object_path.as_deref().and_then(|p| archive.entry(p));
        entries.push(EntryInfo {
            id,
            kind,
            file_name,
            rel_path: raw
                .get("relPath")
                .and_then(|v| v.as_str())
                .map(|s| s.to_string()),
            plain_size: u64_field(raw, "plainSize"),
            plain_sha256: raw
                .get("plainSha256")
                .and_then(|v| v.as_str())
                .unwrap_or("")
                .to_string(),
            taken_at: i64_field(raw, "takenAt"),
            imported_at: i64_field(raw, "importedAt"),
            favorite: raw.get("favorite").and_then(|v| v.as_bool()).unwrap_or(false),
            recycled: raw.get("recycledAt").map(|v| !v.is_null()).unwrap_or(false),
            note: raw
                .get("note")
                .and_then(|v| v.as_str())
                .unwrap_or("")
                .to_string(),
            album_ids,
            width: u64_field(raw, "width"),
            height: u64_field(raw, "height"),
            duration_ms: raw.get("durationMs").and_then(|v| v.as_u64()),
            has_object: object_entry.is_some(),
            object_path,
        });
    }
    let albums = root
        .get("albums")
        .and_then(|v| v.as_array())
        .map(|arr| {
            arr.iter()
                .filter_map(|a| {
                    Some(AlbumInfo {
                        id: a.get("id")?.as_str()?.to_string(),
                        name: a
                            .get("name")
                            .and_then(|v| v.as_str())
                            .unwrap_or("未命名相簿")
                            .to_string(),
                    })
                })
                .collect()
        })
        .unwrap_or_default();
    Ok(BackupListing { entries, albums })
}

fn output_folder_for(entry: &EntryInfo) -> &'static str {
    if entry.recycled {
        return "回收站";
    }
    match entry.kind.as_str() {
        "image" => "图片",
        "video" => "视频",
        _ => "文件",
    }
}

fn prepare_output_dir(output_dir: &Path) -> Result<(), RecoverError> {
    if output_dir.exists() {
        if !output_dir.is_dir() {
            return Err(RecoverError::Output(format!(
                "输出路径不是文件夹：{}",
                output_dir.display()
            )));
        }
        let mut iter = fs::read_dir(output_dir)?;
        if iter.next().is_some() {
            return Err(RecoverError::Output(format!(
                "输出文件夹必须是新建或空的文件夹：{}（为避免覆盖现有明文，请另选一个新目录）",
                output_dir.display()
            )));
        }
    } else {
        fs::create_dir_all(output_dir).map_err(|e| {
            RecoverError::Output(format!("无法创建输出文件夹 {}：{e}", output_dir.display()))
        })?;
    }
    Ok(())
}

/// Sanitize an entry file name into a single safe path component (never a path).
/// Applies Windows restrictions on all platforms for consistent behavior.
pub fn sanitize_file_name(name: &str, fallback_id: &str) -> String {
    let mut out = String::with_capacity(name.len());
    for ch in name.chars() {
        let c = match ch {
            '/' | '\\' | '<' | '>' | ':' | '"' | '|' | '?' | '*' => '_',
            c if c.is_control() => '_',
            c => c,
        };
        out.push(c);
    }
    let mut cleaned = out
        .trim()
        .trim_start_matches('.')
        .trim_end_matches(['.', ' '])
        .to_string();
    if cleaned.is_empty() || cleaned == "." || cleaned == ".." {
        let short: String = fallback_id.chars().take(8).collect();
        cleaned = format!("未命名_{short}");
    }
    let stem_upper = cleaned
        .split('.')
        .next()
        .unwrap_or("")
        .trim()
        .to_ascii_uppercase();
    const RESERVED: [&str; 22] = [
        "CON", "PRN", "AUX", "NUL", "COM1", "COM2", "COM3", "COM4", "COM5", "COM6",
        "COM7", "COM8", "COM9", "LPT1", "LPT2", "LPT3", "LPT4", "LPT5", "LPT6", "LPT7",
        "LPT8", "LPT9",
    ];
    if RESERVED.contains(&stem_upper.as_str()) {
        cleaned = format!("_{cleaned}");
    }
    if cleaned.chars().count() > 180 {
        let extension: String = Path::new(&cleaned)
            .extension()
            .and_then(|e| e.to_str())
            .map(|e| format!(".{e}"))
            .unwrap_or_default();
        let ext: String = extension.chars().take(24).collect();
        let stem: String = cleaned.chars().take(180usize.saturating_sub(ext.chars().count())).collect();
        cleaned = format!("{}{}", stem.trim_end_matches(['.', ' ']), ext);
        if cleaned.is_empty() || cleaned == "." {
            cleaned = "未命名文件".to_string();
        }
    }
    cleaned
}

fn unique_output_path(
    dir: &Path,
    file_name: &str,
    id: &str,
    used_lower: &mut HashSet<String>,
) -> (String, PathBuf) {
    let base = sanitize_file_name(file_name, id);
    let (stem, extension) = split_name(&base);
    let mut n = 1usize;
    loop {
        let candidate = if n == 1 {
            base.clone()
        } else if extension.is_empty() {
            format!("{stem} ({n})")
        } else {
            format!("{stem} ({n}).{extension}")
        };
        let key = candidate.to_lowercase();
        if used_lower.insert(key) {
            let path = dir.join(&candidate);
            return (candidate, path);
        }
        n += 1;
    }
}

fn split_name(name: &str) -> (String, String) {
    match name.rfind('.') {
        Some(i) if i > 0 && i + 1 < name.len() => {
            (name[..i].to_string(), name[i + 1..].to_string())
        }
        _ => (name.to_string(), String::new()),
    }
}

/// Human-readable formatted list for CLI `list` command.
pub fn format_listing(listing: &BackupListing) -> String {
    let mut out = String::new();
    out.push_str(&format!("共 {} 项（相簿 {} 个）\n", listing.entries.len(), listing.albums.len()));
    for (i, e) in listing.entries.iter().enumerate() {
        let kind = match e.kind.as_str() {
            "image" => "图片",
            "video" => "视频",
            _ => "文件",
        };
        out.push_str(&format!(
            "{:>3}. [{}] {}{} — {} 字节{}\n",
            i + 1,
            kind,
            if e.file_name.is_empty() { "(未命名)" } else { &e.file_name },
            if e.recycled { "（回收站）" } else { "" },
            e.plain_size,
            if e.has_object { "" } else { " [对象缺失]" }
        ));
    }
    out
}

/// Format bytes as a human-readable size (binary units).
pub fn fmt_bytes(bytes: u64) -> String {
    if bytes < 1024 {
        format!("{bytes} B")
    } else if bytes < 1024 * 1024 {
        format!("{:.1} KB", bytes as f64 / 1024.0)
    } else if bytes < 1024 * 1024 * 1024 {
        format!("{:.1} MB", bytes as f64 / 1024.0 / 1024.0)
    } else {
        format!("{:.2} GB", bytes as f64 / 1024.0 / 1024.0 / 1024.0)
    }
}
