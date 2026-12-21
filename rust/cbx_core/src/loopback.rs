//! Loopback HTTP 解密代理：127.0.0.1 随机端口 + 128-bit 路径 token，
//! 按 Range 请求流式解密 CBOX 分段并吐给本机视频播放器（明文不落盘、不经 Dart）。
//!
//! V3 轻量优化（保持 FFI 签名 / CBOX 格式 / Range 安全语义不变）：
//! - **HTTP keep-alive**：同一 TCP 连接连续处理多个请求；HTTP/1.1 默认保持，
//!   `Connection: close` 请求或 HTTP/1.0 未显式 `Connection: keep-alive` 时按原语义关闭。
//!   Range/206/HEAD/OPTIONS/416/403/405 语义完全不变（安全边界）。
//! - **accept 阻塞 + 停止唤醒**：去掉 15ms 非阻塞轮询睡眠；`stop` 以本地唤醒连接
//!   立即解除 `accept` 阻塞，停止/清理即时性优于轮询。
//! - **有界解密段 LRU 缓存**（全局 16 MiB / 16 段）：命中免 open+seek+解密；
//!   淘汰/停止/丢弃时 best-effort 清零（[`crate::mem::wipe`] volatile 写零）；
//!   **明文绝不写盘**（缓存仅驻 Rust 堆）。

use crate::error::{CbxError, Result};
use crate::format::{Header, Manifest, HEADER_LEN, TAG_LEN, TRAILER_MAGIC, TRAILER_SUFFIX_LEN, WRAPPED_DEK_LEN};
use crate::kdf::hkdf32;
use crate::mem::wipe;
use crate::util::random_array;
use aes_gcm::aead::{Aead, Payload};
use aes_gcm::{Aes256Gcm, KeyInit, Nonce};
use sha2::{Digest, Sha256};
use std::collections::HashMap;
use std::fs::File;
use std::io::{Read, Seek, SeekFrom, Write};
use std::net::{Shutdown, SocketAddr, TcpListener, TcpStream};
use std::path::PathBuf;
use std::sync::atomic::{AtomicBool, AtomicU64, AtomicUsize, Ordering};
use std::sync::{Arc, LazyLock, Mutex};
use std::time::{Duration, Instant};
use zeroize::Zeroizing;

/// 单请求头上限（保护解析）。
const MAX_REQ_HEAD: usize = 16384;
/// 单服务并发连接上限：accept 后按原子计数占用名额，超限立刻关闭连接
/// （不 spawn 线程、不读请求），防止空闲/慢速连接耗尽线程与内存。
pub const MAX_CONCURRENT_CONNECTIONS: usize = 64;
/// 单个请求头从首字节起的读取总时限：超时即关闭连接（防慢速 header 攻击）。
pub const HEADER_READ_TIMEOUT: Duration = Duration::from_secs(3);
/// keep-alive 连接在相邻请求之间的空闲等待上限。
pub const IDLE_READ_TIMEOUT: Duration = Duration::from_secs(5);
/// socket 写出超时（stop 会用 shutdown 立即唤醒阻塞中的写）。
const WRITE_TIMEOUT: Duration = Duration::from_secs(20);
/// 解密段缓存总字节上限：16 MiB。
pub const SEG_CACHE_MAX_BYTES: usize = 16 * 1024 * 1024;
/// 解密段缓存条目上限：16 段（默认 1 MiB 段时与字节上限一致）。
pub const SEG_CACHE_MAX_ENTRIES: usize = 16;

// ------------------------- 有界解密段 LRU 缓存 -------------------------

/// 缓存条目：解密后的明文段。**Drop 即 best-effort 清零**（volatile 写零）。
struct SegEntry {
    data: Vec<u8>,
    used: u64,
}

impl Drop for SegEntry {
    fn drop(&mut self) {
        wipe(&mut self.data);
    }
}

/// 缓存统计（诊断/测试用）。
#[derive(Clone, Copy, Debug)]
pub struct SegCacheStats {
    pub entries: usize,
    pub bytes: usize,
    /// 累计被清零的明文字节数（淘汰/清除/超限丢弃）。
    pub wiped_bytes: u64,
    pub hits: u64,
    pub misses: u64,
}

/// 有界解密段 LRU 缓存：key = (对象 id, 段号)。
/// 明文只驻留内存、绝不写盘；条目移除即清零（[`SegEntry::drop`] 兜底 + 显式记账）。
pub struct SegCache {
    map: HashMap<(u64, u64), SegEntry>,
    clock: u64,
    bytes: usize,
    max_bytes: usize,
    max_entries: usize,
    wiped_bytes: u64,
    hits: u64,
    misses: u64,
}

impl SegCache {
    /// 创建缓存：`max_bytes` 字节上限 + `max_entries` 条目上限（双限制先到先淘汰）。
    pub fn new(max_bytes: usize, max_entries: usize) -> Self {
        Self {
            map: HashMap::new(),
            clock: 0,
            bytes: 0,
            max_bytes,
            max_entries,
            wiped_bytes: 0,
            hits: 0,
            misses: 0,
        }
    }

    /// 命中返回明文段副本（调用方以 [`Zeroizing`] 管理副本生命周期）并更新 LRU；
    /// 未命中返回 `None`。复制 ~1 MiB 相对解密成本可忽略，换取锁外零拷贝写 socket。
    pub fn get(&mut self, obj: u64, idx: u64) -> Option<Vec<u8>> {
        if let Some(e) = self.map.get_mut(&(obj, idx)) {
            self.clock += 1;
            e.used = self.clock;
            self.hits += 1;
            Some(e.data.clone())
        } else {
            self.misses += 1;
            None
        }
    }

    /// 插入/替换一段明文；按 LRU 淘汰直到不超 `max_bytes` / `max_entries`。
    /// 单段超过 `max_bytes` 时**不缓存**并立即清零（严格有界防御）。
    pub fn insert(&mut self, obj: u64, idx: u64, data: Vec<u8>) {
        let key = (obj, idx);
        // 同 key 覆盖：旧值先移除（Drop 清零 + 记账）。
        if let Some(old) = self.map.remove(&key) {
            self.bytes -= old.data.len();
            self.wiped_bytes += old.data.len() as u64;
        }
        let len = data.len();
        if len > self.max_bytes {
            // 单段超限：不入缓存，显式清零后丢弃。
            let mut data = data;
            wipe(&mut data);
            self.wiped_bytes += len as u64;
            return;
        }
        while !self.map.is_empty()
            && (self.map.len() >= self.max_entries || self.bytes + len > self.max_bytes)
        {
            let victim = self.map.iter().min_by_key(|(_, e)| e.used).map(|(k, _)| *k);
            match victim {
                Some(k) => {
                    if let Some(e) = self.map.remove(&k) {
                        self.bytes -= e.data.len();
                        self.wiped_bytes += e.data.len() as u64;
                    }
                }
                None => break,
            }
        }
        self.clock += 1;
        self.bytes += len;
        self.map.insert(key, SegEntry { data, used: self.clock });
    }

    /// 清除指定对象的全部段（逐段清零），返回清除段数。
    pub fn clear_object(&mut self, obj: u64) -> usize {
        let keys: Vec<(u64, u64)> = self.map.keys().filter(|(o, _)| *o == obj).copied().collect();
        let n = keys.len();
        for k in keys {
            if let Some(e) = self.map.remove(&k) {
                self.bytes -= e.data.len();
                self.wiped_bytes += e.data.len() as u64;
            }
        }
        n
    }

    /// 清空全部缓存（逐段清零）。
    pub fn clear_all(&mut self) {
        for (_, e) in self.map.drain() {
            self.wiped_bytes += e.data.len() as u64;
            // e.drop -> wipe
            drop(e);
        }
        self.bytes = 0;
    }

    /// 指定对象当前驻留段数。
    pub fn entries_of(&self, obj: u64) -> usize {
        self.map.keys().filter(|(o, _)| *o == obj).count()
    }

    /// 当前统计。
    pub fn stats(&self) -> SegCacheStats {
        SegCacheStats {
            entries: self.map.len(),
            bytes: self.bytes,
            wiped_bytes: self.wiped_bytes,
            hits: self.hits,
            misses: self.misses,
        }
    }
}

/// 全局解密段缓存（所有 loopback 实例共享 16 MiB / 16 段硬上限）。
static SEG_CACHE: LazyLock<Mutex<SegCache>> =
    LazyLock::new(|| Mutex::new(SegCache::new(SEG_CACHE_MAX_BYTES, SEG_CACHE_MAX_ENTRIES)));

/// 缓存命中查询（全局池）。
pub fn cache_get(obj: u64, idx: u64) -> Option<Vec<u8>> {
    SEG_CACHE.lock().unwrap().get(obj, idx)
}

/// 缓存插入（全局池；淘汰时清零）。
pub fn cache_insert(obj: u64, idx: u64, data: Vec<u8>) {
    SEG_CACHE.lock().unwrap().insert(obj, idx, data);
}

/// 清除指定对象的缓存段（停止/失效时调用）。
pub fn cache_clear_object(obj: u64) -> usize {
    SEG_CACHE.lock().unwrap().clear_object(obj)
}

/// 指定对象当前驻留段数（诊断/测试用）。
pub fn cache_entries_of(obj: u64) -> usize {
    SEG_CACHE.lock().unwrap().entries_of(obj)
}

/// 全局缓存统计（诊断/测试用）。
pub fn cache_stats() -> SegCacheStats {
    SEG_CACHE.lock().unwrap().stats()
}

// ------------------------- 对象状态 -------------------------

struct ObjState {
    path: PathBuf,
    seg_size: u32,
    header: [u8; HEADER_LEN],
    trailer_nonce: [u8; 8],
    trailer_ct: Vec<u8>,
    manifest: Manifest,
    dek: Zeroizing<[u8; 32]>,
    mime: String,
    /// 缓存用对象 id：SHA-256(DEK) 前 8 字节（密码学绑定，文件替换/换钥即不同）。
    obj_id: u64,
}

fn guess_mime(path: &str, given: &str) -> String {
    if !given.is_empty() && given != "application/octet-stream" {
        return given.to_string();
    }
    let ext = path.rsplit('.').next().unwrap_or("").to_ascii_lowercase();
    match ext.as_str() {
        "mp4" | "m4v" => "video/mp4",
        "webm" => "video/webm",
        "mkv" => "video/x-matroska",
        "mov" => "video/quicktime",
        "3gp" => "video/3gpp",
        "avi" => "video/x-msvideo",
        "jpg" | "jpeg" => "image/jpeg",
        "png" => "image/png",
        _ => "application/octet-stream",
    }
    .to_string()
}

fn load_state(vmk: &[u8; 32], path: &str, mime: &str) -> Result<ObjState> {
    let mut f = File::open(path)?;
    let mut header = [0u8; HEADER_LEN];
    f.read_exact(&mut header).map_err(|_| CbxError::Truncated)?;
    let h = Header::from_bytes(&header)?;
    let mut wrapped = [0u8; WRAPPED_DEK_LEN];
    f.read_exact(&mut wrapped).map_err(|_| CbxError::Truncated)?;

    let mut kek = hkdf32(&h.obj_salt, vmk, b"cbx/obj-kek/v1");
    let wrap_cipher = Aes256Gcm::new_from_slice(&kek).map_err(|_| CbxError::Corrupted)?;
    wipe(&mut kek);
    let mut dek_vec = wrap_cipher
        .decrypt(
            Nonce::from_slice(&h.wrap_nonce),
            Payload { msg: &wrapped, aad: &header },
        )
        .map_err(|_| CbxError::Corrupted)?;
    if dek_vec.len() != 32 {
        wipe(&mut dek_vec);
        return Err(CbxError::Corrupted);
    }
    let mut dek = [0u8; 32];
    dek.copy_from_slice(&dek_vec);
    wipe(&mut dek_vec);
    let dek = Zeroizing::new(dek);
    // 对象缓存 id：绑定 DEK（同文件同钥共享缓存；文件替换/换钥不串数据）。
    let obj_hash = Sha256::digest(dek.as_slice());
    let mut obj_id_bytes = [0u8; 8];
    obj_id_bytes.copy_from_slice(&obj_hash[..8]);
    let obj_id = u64::from_be_bytes(obj_id_bytes);

    let file_len = f.seek(SeekFrom::End(0))?;
    if file_len < (HEADER_LEN + WRAPPED_DEK_LEN + TRAILER_SUFFIX_LEN) as u64 {
        return Err(CbxError::Truncated);
    }
    f.seek(SeekFrom::Start(file_len - TRAILER_SUFFIX_LEN as u64))?;
    let mut suffix = [0u8; TRAILER_SUFFIX_LEN];
    f.read_exact(&mut suffix)?;
    if &suffix[4..8] != TRAILER_MAGIC {
        return Err(CbxError::Truncated);
    }
    let ct_len = u32::from_be_bytes([suffix[0], suffix[1], suffix[2], suffix[3]]) as usize;
    if ct_len == 0 || ct_len > 64 * 1024 {
        return Err(CbxError::Malformed);
    }
    let trailer_start = file_len
        .checked_sub((ct_len + TRAILER_SUFFIX_LEN) as u64)
        .ok_or(CbxError::Truncated)?;
    if trailer_start < (HEADER_LEN + WRAPPED_DEK_LEN) as u64 {
        return Err(CbxError::Truncated);
    }
    f.seek(SeekFrom::Start(trailer_start))?;
    let mut trailer_ct = vec![0u8; ct_len];
    f.read_exact(&mut trailer_ct)?;

    let mut aad_input = Vec::with_capacity(HEADER_LEN + WRAPPED_DEK_LEN);
    aad_input.extend_from_slice(&header);
    aad_input.extend_from_slice(&wrapped);
    let aad = Sha256::digest(&aad_input);
    let mut t_nonce = [0xFFu8; 12];
    t_nonce[4..12].copy_from_slice(&h.trailer_nonce);
    let data_cipher = Aes256Gcm::new_from_slice(&*dek).map_err(|_| CbxError::Corrupted)?;
    let manifest_json = data_cipher
        .decrypt(Nonce::from_slice(&t_nonce), Payload { msg: &trailer_ct, aad: &aad })
        .map_err(|_| CbxError::Corrupted)?;
    let manifest: Manifest = serde_json::from_slice(&manifest_json).map_err(|_| CbxError::Corrupted)?;

    let seg = h.seg_size as u64;
    let expected_segs: u64 = if manifest.size == 0 { 0 } else { (manifest.size + seg - 1) / seg };
    if manifest.seg_count as u64 != expected_segs {
        return Err(CbxError::Corrupted);
    }
    let body_len = trailer_start - (HEADER_LEN + WRAPPED_DEK_LEN) as u64;
    if body_len < manifest.size + expected_segs * TAG_LEN as u64 {
        return Err(CbxError::Truncated);
    }

    Ok(ObjState {
        path: path.into(),
        seg_size: h.seg_size,
        header,
        trailer_nonce: h.trailer_nonce,
        trailer_ct,
        manifest,
        dek,
        mime: guess_mime(path, mime),
        obj_id,
    })
}

// ------------------------- 服务器生命周期 -------------------------

/// 连接统计（诊断/测试用）。
#[derive(Clone, Copy, Debug)]
pub struct ConnStats {
    pub active: usize,
    pub rejected: u64,
    pub max: usize,
}

/// 一个服务的共享控制块：accept 线程与所有 handler 线程共用。
struct ServerShared {
    /// 停止位：stop 置位后 accept/handler 都不再产出数据。
    stop: Arc<AtomicBool>,
    /// 活动连接名额（accept 抢占，handler 退出归还）。
    active: AtomicUsize,
    /// 超限被快速关闭的连接累计数。
    rejected: AtomicU64,
    /// 活动连接的唤醒副本：stop 时 shutdown 解除阻塞的 read/write。
    conns: Mutex<HashMap<u64, TcpStream>>,
    next_conn: AtomicU64,
    /// handler 线程句柄（accept 线程追加；stop 先 join accept 再 join 它们）。
    handlers: Mutex<Vec<std::thread::JoinHandle<()>>>,
    /// accept 线程句柄。
    accept: Mutex<Option<std::thread::JoinHandle<()>>>,
}

impl ServerShared {
    fn new() -> Self {
        Self {
            stop: Arc::new(AtomicBool::new(false)),
            active: AtomicUsize::new(0),
            rejected: AtomicU64::new(0),
            conns: Mutex::new(HashMap::new()),
            next_conn: AtomicU64::new(0),
            handlers: Mutex::new(Vec::new()),
            accept: Mutex::new(None),
        }
    }
}

struct ServerCtl {
    shared: Arc<ServerShared>,
    obj_id: u64,
    session_id: u64,
}

static SERVERS: LazyLock<Mutex<HashMap<u16, ServerCtl>>> = LazyLock::new(|| Mutex::new(HashMap::new()));

/// 尝试占用一个连接名额（CAS 循环，超限返回 false）。
fn try_acquire_slot(active: &AtomicUsize) -> bool {
    let mut cur = active.load(Ordering::Acquire);
    loop {
        if cur >= MAX_CONCURRENT_CONNECTIONS {
            return false;
        }
        match active.compare_exchange_weak(cur, cur + 1, Ordering::AcqRel, Ordering::Acquire) {
            Ok(_) => return true,
            Err(now) => cur = now,
        }
    }
}

/// handler 退出守卫：注销连接唤醒副本并归还并发名额。
struct ConnGuard {
    shared: Arc<ServerShared>,
    id: u64,
}

impl Drop for ConnGuard {
    fn drop(&mut self) {
        self.shared.conns.lock().unwrap().remove(&self.id);
        self.shared.active.fetch_sub(1, Ordering::AcqRel);
    }
}

fn accept_loop(listener: TcpListener, st: Arc<ObjState>, token: String, shared: Arc<ServerShared>) {
    // 阻塞 accept：无轮询睡眠，首请求零等待；stop() 以唤醒连接立即解除阻塞。
    while !shared.stop.load(Ordering::Acquire) {
        match listener.accept() {
            Ok((stream, _)) => {
                if shared.stop.load(Ordering::Acquire) {
                    let _ = stream.shutdown(Shutdown::Both);
                    break;
                }
                // 连接上限：超限立刻关闭，不 spawn 线程、不读请求。
                if !try_acquire_slot(&shared.active) {
                    shared.rejected.fetch_add(1, Ordering::Relaxed);
                    let _ = stream.shutdown(Shutdown::Both);
                    drop(stream);
                    continue;
                }
                let id = shared.next_conn.fetch_add(1, Ordering::Relaxed);
                // 唤醒副本：stop 时 shutdown 它即可中断该连接上的阻塞 read/write。
                match stream.try_clone() {
                    Ok(wake_copy) => {
                        shared.conns.lock().unwrap().insert(id, wake_copy);
                    }
                    Err(_) => {
                        shared.active.fetch_sub(1, Ordering::AcqRel);
                        drop(stream);
                        continue;
                    }
                }
                let st = st.clone();
                let tk = token.clone();
                let sh = shared.clone();
                let spawned = std::thread::Builder::new()
                    .name("cbx-loopback-conn".into())
                    .spawn(move || {
                        let _guard = ConnGuard { shared: sh.clone(), id };
                        let stop = sh.stop.clone();
                        let _ = handle_conn(stream, st, tk, stop);
                    });
                match spawned {
                    Ok(h) => {
                        let mut hs = shared.handlers.lock().unwrap();
                        // 顺手回收早已结束的线程句柄，避免长寿命服务句柄无限累积。
                        hs.retain(|h| !h.is_finished());
                        hs.push(h);
                    }
                    Err(_) => {
                        shared.conns.lock().unwrap().remove(&id);
                        shared.active.fetch_sub(1, Ordering::AcqRel);
                    }
                }
            }
            Err(ref e) if e.kind() == std::io::ErrorKind::Interrupted => continue,
            Err(_) => break,
        }
    }
}

pub fn start(handle: u64, path: &str, mime: &str) -> Result<(u16, String)> {
    let st = crate::session::with_vmk(handle, |vmk| load_state(vmk.as_bytes(), path, mime))?;
    let listener = TcpListener::bind("127.0.0.1:0")?;
    let port = listener.local_addr()?.port();
    let token = hex::encode(random_array::<16>()?);
    let obj_id = st.obj_id;
    let shared = Arc::new(ServerShared::new());
    let st = Arc::new(st);
    let token2 = token.clone();
    let accept_shared = shared.clone();
    let accept = std::thread::Builder::new()
        .name("cbx-loopback-accept".into())
        .spawn(move || accept_loop(listener, st, token2, accept_shared))
        .map_err(CbxError::Io)?;
    *shared.accept.lock().unwrap() = Some(accept);
    SERVERS.lock().unwrap().insert(
        port,
        ServerCtl { shared: shared.clone(), obj_id, session_id: handle },
    );
    // 服务归属其会话：cbx_close / session::close 会停止该会话启动的全部服务。
    if !crate::session::register_loopback(handle, port) {
        // 会话在 start 过程中被并发关闭：立即停止刚启动的服务。
        stop(port);
        return Err(CbxError::BadSession);
    }
    Ok((port, token))
}

/// 停止服务：置停止位、shutdown 唤醒全部在途连接、唤醒 accept 线程并 join
/// accept 与所有 handler，最后清零该对象的解密段缓存返回。
/// 返回后不会再有任何明文写出或回填全局段缓存。
pub fn stop(port: u16) -> bool {
    let ctl = SERVERS.lock().unwrap().remove(&port);
    match ctl {
        Some(ctl) => {
            stop_ctl(port, ctl);
            true
        }
        None => false,
    }
}

fn stop_ctl(port: u16, ctl: ServerCtl) {
    ctl.shared.stop.store(true, Ordering::Release);
    // 唤醒阻塞在 read/write 的 handler：shutdown 作用于共享同一 socket 的副本。
    {
        let conns = ctl.shared.conns.lock().unwrap();
        for s in conns.values() {
            let _ = s.shutdown(Shutdown::Both);
        }
    }
    // 唤醒阻塞中的 accept（stop 后本地短连接入队即解除阻塞）。
    wake(port);
    // 先 join accept：此后不会再 spawn 新的 handler。
    let accept = ctl.shared.accept.lock().unwrap().take();
    if let Some(h) = accept {
        let _ = h.join();
    }
    let handlers: Vec<_> = std::mem::take(&mut *ctl.shared.handlers.lock().unwrap());
    for h in handlers {
        let _ = h.join();
    }
    // join 完成后已无在途 handler：清理该对象的段缓存，停止后无明文回流。
    let _ = cache_clear_object(ctl.obj_id);
    if ctl.session_id != 0 {
        crate::session::unregister_loopback(ctl.session_id, port);
    }
}

/// 停止全部服务并清空段缓存（best-effort 清零）。
pub fn stop_all() {
    let g: Vec<(u16, ServerCtl)> = SERVERS.lock().unwrap().drain().collect();
    for (port, ctl) in g {
        // 逐个置停止位、shutdown、唤醒 accept 并 join 线程，确保线程退出。
        stop_ctl(port, ctl);
    }
    SEG_CACHE.lock().unwrap().clear_all();
}

/// 连接统计（诊断/测试用）：当前活动连接、累计拒绝数与并发上限。
pub fn server_conn_stats(port: u16) -> Option<ConnStats> {
    let shared = SERVERS.lock().unwrap().get(&port).map(|c| c.shared.clone())?;
    Some(ConnStats {
        active: shared.active.load(Ordering::Acquire),
        rejected: shared.rejected.load(Ordering::Relaxed),
        max: MAX_CONCURRENT_CONNECTIONS,
    })
}

/// 指定端口服务器的对象缓存 id（诊断/测试用）。
pub fn server_obj_id(port: u16) -> Option<u64> {
    SERVERS.lock().unwrap().get(&port).map(|c| c.obj_id)
}

/// 唤醒阻塞中的 accept（stop 后本地短连接入队即解除阻塞）。
fn wake(port: u16) {
    let addr = SocketAddr::from(([127, 0, 0, 1], port));
    if let Ok(s) = TcpStream::connect_timeout(&addr, Duration::from_millis(200)) {
        drop(s);
    }
}

// ------------------------- HTTP 处理 -------------------------

enum ReqRead {
    Req(String),
    TooLarge,
    Closed,
}

/// 从连接/挂起缓冲中读出一个完整请求头（含 `\r\n\r\n`）；
/// pipelining 剩余字节留在 `pending` 供下一请求使用。
/// 首字节到达后整个请求头的读取总时限为 [`HEADER_READ_TIMEOUT`]；
/// 请求之间的空闲等待上限为 [`IDLE_READ_TIMEOUT`]；`stop` 置位立即放弃。
fn read_one_request(stream: &mut TcpStream, pending: &mut Vec<u8>, stop: &AtomicBool) -> ReqRead {
    let mut buf = [0u8; 1024];
    let mut deadline: Option<Instant> = None;
    loop {
        if stop.load(Ordering::Acquire) {
            return ReqRead::Closed;
        }
        if let Some(pos) = pending.windows(4).position(|w| w == b"\r\n\r\n") {
            if pos + 4 > MAX_REQ_HEAD {
                return ReqRead::TooLarge;
            }
            let head: Vec<u8> = pending.drain(..pos + 4).collect();
            return ReqRead::Req(String::from_utf8_lossy(&head).into_owned());
        }
        if pending.len() >= MAX_REQ_HEAD {
            return ReqRead::TooLarge;
        }
        let now = Instant::now();
        let wait = match deadline {
            None => IDLE_READ_TIMEOUT,
            Some(d) => {
                if now >= d {
                    return ReqRead::Closed;
                }
                (d - now).min(IDLE_READ_TIMEOUT)
            }
        };
        if stream
            .set_read_timeout(Some(wait.max(Duration::from_millis(1))))
            .is_err()
        {
            return ReqRead::Closed;
        }
        match stream.read(&mut buf) {
            Ok(0) => return ReqRead::Closed,
            Ok(n) => {
                if deadline.is_none() {
                    // 首字节到达即启动整个请求头的总时限（防慢速滴水发送）。
                    deadline = Some(Instant::now() + HEADER_READ_TIMEOUT);
                }
                pending.extend_from_slice(&buf[..n]);
            }
            Err(ref e) if e.kind() == std::io::ErrorKind::TimedOut => return ReqRead::Closed,
            Err(ref e) if e.kind() == std::io::ErrorKind::WouldBlock => return ReqRead::Closed,
            Err(ref e) if e.kind() == std::io::ErrorKind::Interrupted => continue,
            Err(_) => return ReqRead::Closed,
        }
    }
}

/// HTTP/1.1 默认 keep-alive；HTTP/1.0 需显式 `Connection: keep-alive`；
/// `Connection: close` 一律关闭（与 RFC 7230 §6.3 一致）。
fn wants_keep_alive(version: &str, conn_hdr: &str) -> bool {
    let c = conn_hdr.to_ascii_lowercase();
    if c.split(',').any(|t| t.trim() == "close") {
        return false;
    }
    if version.contains("1.0") {
        return c.split(',').any(|t| t.trim() == "keep-alive");
    }
    true
}

fn handle_conn(mut stream: TcpStream, st: Arc<ObjState>, token: String, stop: Arc<AtomicBool>) -> Result<()> {
    let _ = stream.set_write_timeout(Some(WRITE_TIMEOUT));
    if stop.load(Ordering::Acquire) {
        let _ = stream.shutdown(Shutdown::Both);
        return Ok(());
    }
    let expect_path = format!("/{token}");
    let mut pending: Vec<u8> = Vec::new();
    // keep-alive 连接级文件句柄：miss 段时懒打开并复用（命中免 open+seek）。
    let mut file: Option<File> = None;

    loop {
        if stop.load(Ordering::Acquire) {
            break;
        }
        let text = match read_one_request(&mut stream, &mut pending, &stop) {
            ReqRead::Req(t) => t,
            ReqRead::TooLarge => {
                let _ = write_simple(&mut stream, 400, "Bad Request", b"", false);
                break;
            }
            ReqRead::Closed => break,
        };
        if stop.load(Ordering::Acquire) {
            break;
        }
        let mut lines = text.split("\r\n");
        let first = lines.next().unwrap_or("");
        let mut parts = first.split_whitespace();
        let method = parts.next().unwrap_or("");
        let target = parts.next().unwrap_or("");
        let version = parts.next().unwrap_or("");
        let path_only = target.split('?').next().unwrap_or("");
        if path_only != expect_path {
            // 安全边界：token 不符即 403 并关闭连接，不给试探者复用机会。
            let _ = write_simple(&mut stream, 403, "Forbidden", b"", false);
            break;
        }
        // 收集 Connection 头（可能多行）。
        let mut conn_hdr = String::new();
        let mut range: Option<(u64, u64)> = None;
        for l in lines {
            let lower = l.to_ascii_lowercase();
            if let Some(rest) = lower.strip_prefix("connection:") {
                conn_hdr.push_str(rest);
                conn_hdr.push(',');
            }
            if let Some(rest) = lower.strip_prefix("range:") {
                range = parse_range(rest.trim(), st.manifest.size);
            }
        }
        let keep = wants_keep_alive(version, &conn_hdr) && !stop.load(Ordering::Acquire);
        let conn_word = if keep { "keep-alive" } else { "close" };

        if method == "OPTIONS" {
            if stop.load(Ordering::Acquire) {
                break;
            }
            let head = format!(
                "HTTP/1.1 204 No Content\r\nAllow: GET, HEAD, OPTIONS\r\nAccept-Ranges: bytes\r\nConnection: {conn_word}\r\n\r\n"
            );
            let _ = stream.write_all(head.as_bytes());
            if !keep {
                break;
            }
            continue;
        }
        if method != "GET" && method != "HEAD" {
            let _ = write_simple(&mut stream, 405, "Method Not Allowed", b"", false);
            break;
        }
        let total = st.manifest.size;
        let had_range = text.to_ascii_lowercase().contains("range:");
        let (start, end) = match range {
            Some((s, e)) => (s, e),
            None => {
                if had_range {
                    let head = format!(
                        "HTTP/1.1 416 Range Not Satisfiable\r\nContent-Range: bytes */{total}\r\nConnection: {conn_word}\r\nContent-Length: 0\r\n\r\n"
                    );
                    let _ = stream.write_all(head.as_bytes());
                    if !keep {
                        break;
                    }
                    continue;
                }
                if total == 0 {
                    (0, 0)
                } else {
                    (0, total - 1)
                }
            }
        };
        let len = if total == 0 { 0 } else { end - start + 1 };
        let status = if range.is_some() { "206 Partial Content" } else { "200 OK" };
        let mut head = format!(
            "HTTP/1.1 {status}\r\nContent-Type: {}\r\nAccept-Ranges: bytes\r\nContent-Length: {len}\r\nConnection: {conn_word}\r\n",
            st.mime
        );
        if range.is_some() {
            head.push_str(&format!("Content-Range: bytes {start}-{end}/{total}\r\n"));
        }
        head.push_str("\r\n");
        if stop.load(Ordering::Acquire) {
            break;
        }
        stream.write_all(head.as_bytes())?;
        if method == "HEAD" || len == 0 {
            let _ = stream.flush();
            if !keep {
                break;
            }
            continue;
        }

        // 分段输出：命中段缓存免 open+seek+解密；miss 段按需解密并入缓存。
        // 停止位一旦置位立即结束：不再解密/写出明文，也不回填全局段缓存。
        let seg = st.seg_size as u64;
        let first_seg = start / seg;
        let last_seg = end / seg;
        let cipher = Aes256Gcm::new_from_slice(&*st.dek).map_err(|_| CbxError::Corrupted)?;
        for i in first_seg..=last_seg {
            if stop.load(Ordering::Acquire) {
                return Ok(());
            }
            let Some(pt) = segment_plain(&st, &mut file, &cipher, i, &stop)? else {
                return Ok(());
            };
            let plain_len = pt.len() as u64;
            let seg_start = i * seg;
            let lo = start.max(seg_start) - seg_start;
            let hi = end.min(seg_start + plain_len - 1) - seg_start;
            let chunk = &pt[lo as usize..=hi as usize];
            if stream.write_all(chunk).is_err() {
                return Ok(());
            }
        }
        let _ = stream.flush();
        if !keep {
            break;
        }
    }
    let _ = stream.shutdown(Shutdown::Both);
    Ok(())
}

/// 取一段明文：先查缓存（命中免 open+seek+解密），miss 时读盘解密并插入缓存。
/// 返回 [`Zeroizing`] 包装的明文段副本（用毕即清零）；缓存内副本由缓存淘汰/停止时清零。
/// 停止位已置位时返回 `Ok(None)`，且绝不再把解出的明文回填全局段缓存。
fn segment_plain(
    st: &ObjState,
    file: &mut Option<File>,
    cipher: &Aes256Gcm,
    i: u64,
    stop: &AtomicBool,
) -> Result<Option<Zeroizing<Vec<u8>>>> {
    if stop.load(Ordering::Acquire) {
        return Ok(None);
    }
    if let Some(hit) = cache_get(st.obj_id, i) {
        if stop.load(Ordering::Acquire) {
            return Ok(None);
        }
        return Ok(Some(Zeroizing::new(hit)));
    }
    let total = st.manifest.size;
    let seg = st.seg_size as u64;
    let plain_len = ((total - i * seg).min(seg)) as usize;
    let ct_len = plain_len + TAG_LEN;
    if file.is_none() {
        *file = Some(File::open(&st.path)?);
    }
    let f = file.as_mut().unwrap();
    let offset = (HEADER_LEN + WRAPPED_DEK_LEN) as u64 + i * (seg + TAG_LEN as u64);
    f.seek(SeekFrom::Start(offset))?;
    let mut scratch = vec![0u8; ct_len];
    f.read_exact(&mut scratch)?;
    let mut nonce = [0u8; 12];
    nonce[4..12].copy_from_slice(&i.to_be_bytes());
    let pt = cipher
        .decrypt(Nonce::from_slice(&nonce), Payload { msg: &scratch, aad: &[] })
        .map_err(|_| CbxError::Corrupted)?;
    if pt.len() != plain_len {
        return Err(CbxError::Corrupted);
    }
    if stop.load(Ordering::Acquire) {
        // 停止后不再回填全局段缓存（明文随 Zeroizing 释放清零）。
        return Ok(None);
    }
    cache_insert(st.obj_id, i, pt.clone());
    Ok(Some(Zeroizing::new(pt)))
}

fn write_simple(stream: &mut TcpStream, code: u16, reason: &str, body: &[u8], keep: bool) -> std::io::Result<()> {
    let conn_word = if keep { "keep-alive" } else { "close" };
    let head = format!(
        "HTTP/1.1 {code} {reason}\r\nContent-Type: text/plain\r\nContent-Length: {}\r\nConnection: {conn_word}\r\n\r\n",
        body.len()
    );
    stream.write_all(head.as_bytes())?;
    stream.write_all(body)?;
    stream.flush()
}

fn parse_range(v: &str, total: u64) -> Option<(u64, u64)> {
    let s = v.trim().strip_prefix("bytes=")?;
    let (a, b) = s.split_once('-')?;
    if a.is_empty() {
        // suffix range: bytes=-N
        let n: u64 = b.trim().parse().ok()?;
        if n == 0 || total == 0 {
            return None;
        }
        return Some((total.saturating_sub(n), total - 1));
    }
    let start: u64 = a.trim().parse().ok()?;
    if start >= total {
        return None;
    }
    let end = if b.trim().is_empty() {
        total - 1
    } else {
        b.trim().parse::<u64>().ok()?.min(total - 1)
    };
    if end < start {
        None
    } else {
        Some((start, end))
    }
}

// 供 lib 引用以避免未使用字段告警并保留诊断用字段
#[allow(dead_code)]
fn _state_debug(_s: &ObjState) -> usize {
    _s.trailer_ct.len() + _s.trailer_nonce.len() + _s.header.len()
}
