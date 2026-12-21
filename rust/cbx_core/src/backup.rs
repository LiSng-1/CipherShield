//! CBBX v1 full-vault backup format.
//!
//! Header (18B): "CBBX" | version u16 | fileCount u32 | dataBytes u64
//! Items:        pathLen u16 | dataLen u64 | path(UTF-8) | data
//! Tail (18B):   "CBXE" | version u16 | fileCount u32 | dataBytes u64

use crate::error::{CbxError, Result};
use std::io::{Read, Seek, SeekFrom, Write};

pub const BACKUP_MAGIC: &[u8; 4] = b"CBBX";
pub const BACKUP_TAIL_MAGIC: &[u8; 4] = b"CBXE";
pub const BACKUP_HEADER_LEN: usize = 18;
pub const BACKUP_TAIL_LEN: usize = 18;
pub const BACKUP_VERSION: u16 = 1;

pub struct BackupWriter<W: Write + Seek> {
    w: W,
    count: u32,
    data_bytes: u64,
    finished: bool,
}

impl<W: Write + Seek> BackupWriter<W> {
    pub fn new(mut w: W) -> Result<Self> {
        w.write_all(BACKUP_MAGIC)?;
        w.write_all(&BACKUP_VERSION.to_be_bytes())?;
        w.write_all(&0u32.to_be_bytes())?;
        w.write_all(&0u64.to_be_bytes())?;
        Ok(Self {
            w,
            count: 0,
            data_bytes: 0,
            finished: false,
        })
    }

    /// Appends a streamed entry; `len` must equal the bytes readable from `r`.
    pub fn add_stream<R: Read>(&mut self, path: &str, r: &mut R, len: u64) -> Result<()> {
        if self.finished {
            return Err(CbxError::BackupMalformed("already finished".into()));
        }
        let pb = path.as_bytes();
        if pb.is_empty() || pb.len() > u16::MAX as usize {
            return Err(CbxError::BackupMalformed("bad path length".into()));
        }
        self.w.write_all(&(pb.len() as u16).to_be_bytes())?;
        self.w.write_all(&len.to_be_bytes())?;
        self.w.write_all(pb)?;
        let copied = std::io::copy(r, &mut self.w)?;
        if copied != len {
            return Err(CbxError::BackupMalformed("entry length mismatch".into()));
        }
        self.count = self.count.checked_add(1).ok_or(CbxError::BackupMalformed("too many entries".into()))?;
        self.data_bytes = self
            .data_bytes
            .checked_add(len)
            .ok_or(CbxError::BackupMalformed("size overflow".into()))?;
        Ok(())
    }

    pub fn add(&mut self, path: &str, data: &[u8]) -> Result<()> {
        self.add_stream(path, &mut &data[..], data.len() as u64)
    }

    /// Writes the 18-byte tail marker, patches the header counts in place and
    /// returns (fileCount, dataBytes).
    pub fn finish(&mut self) -> Result<(u32, u64)> {
        self.w.write_all(BACKUP_TAIL_MAGIC)?;
        self.w.write_all(&BACKUP_VERSION.to_be_bytes())?;
        self.w.write_all(&self.count.to_be_bytes())?;
        self.w.write_all(&self.data_bytes.to_be_bytes())?;
        self.w.flush()?;
        let end = self.w.stream_position()?;
        self.w.seek(SeekFrom::Start(4))?;
        self.w.write_all(&BACKUP_VERSION.to_be_bytes())?;
        self.w.write_all(&self.count.to_be_bytes())?;
        self.w.write_all(&self.data_bytes.to_be_bytes())?;
        self.w.seek(SeekFrom::Start(end))?;
        self.w.flush()?;
        self.finished = true;
        Ok((self.count, self.data_bytes))
    }

    pub fn into_inner(self) -> W {
        self.w
    }
}

pub struct BackupInfo {
    pub version: u16,
    pub file_count: u32,
    pub data_bytes: u64,
}

/// Rewrites the header counts once they are known (fixed-size in-place patch, no seeking
/// needed if caller passes separate header buffer; here we expose a helper for file writers).
pub fn patch_header<W: Write + Seek>(w: &mut W, count: u32, data_bytes: u64) -> Result<()> {
    let pos = w.stream_position()?;
    w.seek(SeekFrom::Start(4))?;
    w.write_all(&BACKUP_VERSION.to_be_bytes())?;
    w.write_all(&count.to_be_bytes())?;
    w.write_all(&data_bytes.to_be_bytes())?;
    w.seek(SeekFrom::Start(pos))?;
    Ok(())
}

pub struct BackupReader<R: Read + Seek> {
    r: R,
    info: BackupInfo,
    entries_read: u32,
    bytes_read: u64,
    data_end: u64,
}

fn read_u16(b: &[u8], o: usize) -> u16 {
    u16::from_be_bytes([b[o], b[o + 1]])
}
fn read_u32(b: &[u8], o: usize) -> u32 {
    u32::from_be_bytes([b[o], b[o + 1], b[o + 2], b[o + 3]])
}
fn read_u64(b: &[u8], o: usize) -> u64 {
    u64::from_be_bytes(b[o..o + 8].try_into().unwrap())
}

impl<R: Read + Seek> BackupReader<R> {
    /// Opens a CBBX stream. Validates the 18-byte tail marker BEFORE walking entries;
    /// any missing/mismatched tail is reported as `backup truncated`.
    pub fn open(mut r: R) -> Result<Self> {
        let len = r.seek(SeekFrom::End(0))?;
        if len < (BACKUP_HEADER_LEN + BACKUP_TAIL_LEN) as u64 {
            return Err(CbxError::BackupTruncated);
        }
        r.seek(SeekFrom::Start(0))?;
        let mut header = [0u8; BACKUP_HEADER_LEN];
        r.read_exact(&mut header)?;
        if &header[0..4] != BACKUP_MAGIC {
            return Err(CbxError::BackupMalformed("bad magic".into()));
        }
        let h_ver = read_u16(&header, 4);
        let h_count = read_u32(&header, 6);
        let h_bytes = read_u64(&header, 10);
        if h_ver != BACKUP_VERSION {
            return Err(CbxError::BackupMalformed("bad version".into()));
        }

        r.seek(SeekFrom::End(-(BACKUP_TAIL_LEN as i64)))?;
        let mut tail = [0u8; BACKUP_TAIL_LEN];
        r.read_exact(&mut tail)?;
        if &tail[0..4] != BACKUP_TAIL_MAGIC {
            return Err(CbxError::BackupTruncated);
        }
        let t_ver = read_u16(&tail, 4);
        let t_count = read_u32(&tail, 6);
        let t_bytes = read_u64(&tail, 10);
        if t_ver != h_ver || t_count != h_count || t_bytes != h_bytes {
            return Err(CbxError::BackupTruncated);
        }

        let data_end = len - BACKUP_TAIL_LEN as u64;
        let mut data_start = BACKUP_HEADER_LEN as u64;
        if h_count > 0 && data_end < data_start {
            return Err(CbxError::BackupTruncated);
        }
        // basic size sanity
        data_start += 0;
        let _ = data_start;
        r.seek(SeekFrom::Start(BACKUP_HEADER_LEN as u64))?;
        Ok(Self {
            r,
            info: BackupInfo {
                version: h_ver,
                file_count: h_count,
                data_bytes: h_bytes,
            },
            entries_read: 0,
            bytes_read: 0,
            data_end,
        })
    }

    pub fn info(&self) -> &BackupInfo {
        &self.info
    }

    /// Returns the next entry path and a reader over its data bytes.
    /// The caller must fully consume (or skip) the entry data before calling again.
    pub fn next_entry(&mut self) -> Result<Option<(String, Vec<u8>)>> {
        if self.entries_read >= self.info.file_count {
            return Ok(None);
        }
        let mut len_buf = [0u8; 10];
        self.r.read_exact(&mut len_buf).map_err(|_| CbxError::BackupTruncated)?;
        let path_len = read_u16(&len_buf, 0) as usize;
        let data_len = read_u64(&len_buf, 2);
        if path_len == 0 {
            return Err(CbxError::BackupMalformed("empty path".into()));
        }
        let mut path_buf = vec![0u8; path_len];
        self.r.read_exact(&mut path_buf).map_err(|_| CbxError::BackupTruncated)?;
        let path = String::from_utf8(path_buf).map_err(|_| CbxError::BackupMalformed("bad path utf8".into()))?;
        let pos = self.r.stream_position()?;
        if pos.checked_add(data_len).map_or(true, |end| end > self.data_end) {
            return Err(CbxError::BackupTruncated);
        }
        let mut data = vec![0u8; data_len as usize];
        self.r.read_exact(&mut data).map_err(|_| CbxError::BackupTruncated)?;
        self.entries_read += 1;
        self.bytes_read = self.bytes_read.checked_add(data_len).ok_or(CbxError::BackupMalformed("size overflow".into()))?;
        if self.bytes_read > self.info.data_bytes {
            return Err(CbxError::BackupTruncated);
        }
        Ok(Some((path, data)))
    }

    /// Verifies entry count, byte totals and exact position after the last entry.
    pub fn finish(mut self) -> Result<BackupInfo> {
        if self.entries_read != self.info.file_count || self.bytes_read != self.info.data_bytes {
            return Err(CbxError::BackupTruncated);
        }
        let pos = self.r.stream_position()?;
        if pos != self.data_end {
            return Err(CbxError::BackupMalformed("trailing bytes before tail".into()));
        }
        Ok(self.info)
    }
}
