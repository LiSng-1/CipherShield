//! Loopback V3 测试：HTTP keep-alive、Range/206/HEAD/OPTIONS/416 语义回归、
//! 连接关闭语义、并发请求安全、有界解密段缓存（命中/LRU/上限/清零）与微基准。
//!
//! 全局段缓存相关测试以 `GLOCK` 串行（全局池 16 MiB/16 段为所有实例共享）；
//! [`SegCache`] 逻辑测试使用独立实例，不受影响。

use cbx_core::format::{encrypt_object_with, Manifest};
use cbx_core::loopback::{self, SegCache, SEG_CACHE_MAX_BYTES, SEG_CACHE_MAX_ENTRIES};
use cbx_core::mem::{wipe, Vmk};
use cbx_core::session;
use std::io::{Read, Write};
use std::net::TcpStream;
use std::path::PathBuf;
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

/// 全局段缓存互斥（测试间串行使用全局池）。
static GLOCK: Mutex<()> = Mutex::new(());

fn glock() -> std::sync::MutexGuard<'static, ()> {
    GLOCK.lock().unwrap_or_else(|e| e.into_inner())
}

fn vmk(seed: u8) -> Vmk {
    Vmk::new([seed; 32])
}

fn temp(name: &str) -> PathBuf {
    std::env::temp_dir().join(name)
}

/// 测试服务器：Drop 时自动 stop（幂等）/ close 会话 / 删临时文件。
struct Server {
    h: u64,
    port: u16,
    token: String,
    path: PathBuf,
}

impl Server {
    fn start(seed: u8, name: &str, plain: &[u8], seg: u32) -> Self {
        let k = vmk(seed);
        let mut out = Vec::new();
        encrypt_object_with(
            &k,
            &mut &plain[..],
            &mut out,
            Manifest::new(name, "video/mp4"),
            seg,
            1_700_000_000,
        )
        .unwrap();
        let path = temp(name);
        std::fs::write(&path, &out).unwrap();
        let h = session::open(vmk(seed));
        let (port, token) = loopback::start(h, path.to_str().unwrap(), "video/mp4").unwrap();
        Self { h, port, token, path }
    }
}

impl Drop for Server {
    fn drop(&mut self) {
        loopback::stop(self.port);
        session::close(self.h);
        let _ = std::fs::remove_file(&self.path);
    }
}

fn connect(port: u16) -> TcpStream {
    let s = TcpStream::connect(("127.0.0.1", port)).unwrap();
    s.set_read_timeout(Some(Duration::from_secs(10))).unwrap();
    s.set_write_timeout(Some(Duration::from_secs(10))).unwrap();
    s
}

struct Resp {
    head: String,
    body: Vec<u8>,
}

fn content_length(head: &str) -> usize {
    head.lines()
        .find(|l| l.to_ascii_lowercase().starts_with("content-length:"))
        .and_then(|l| l.split(':').nth(1))
        .and_then(|v| v.trim().parse::<usize>().ok())
        .unwrap_or(0)
}

/// 读一个完整响应；`expect_body` 为 false 时（HEAD/204/416）不读 body。
fn read_resp(s: &mut TcpStream, expect_body: bool) -> Resp {
    let mut buf = Vec::new();
    let mut tmp = [0u8; 2048];
    let split = loop {
        if let Some(p) = buf.windows(4).position(|w| w == b"\r\n\r\n") {
            break p;
        }
        let n = s.read(&mut tmp).expect("read head failed");
        assert!(n > 0, "EOF before head complete");
        buf.extend_from_slice(&tmp[..n]);
    };
    let head = String::from_utf8_lossy(&buf[..split]).to_string();
    let mut body = buf[split + 4..].to_vec();
    if expect_body {
        let cl = content_length(&head);
        while body.len() < cl {
            let n = s.read(&mut tmp).expect("read body failed");
            assert!(n > 0, "EOF before body complete");
            body.extend_from_slice(&tmp[..n]);
        }
        body.truncate(cl);
    }
    Resp { head, body }
}

fn req(s: &mut TcpStream, line: &str) {
    write!(s, "{line}\r\nHost: x\r\n\r\n").unwrap();
}

fn range_req(s: &mut TcpStream, token: &str, range: &str) {
    write!(s, "GET /{token} HTTP/1.1\r\nHost: x\r\nRange: {range}\r\n\r\n").unwrap();
}

// ------------------------- keep-alive + Range/206 语义回归 -------------------------

#[test]
fn keepalive_two_requests_one_connection() {
    let _g = glock();
    let plain: Vec<u8> = (0..12_000u32).map(|i| (i % 251) as u8).collect();
    let srv = Server::start(60, "lb_ka1.cbox", &plain, 4096);
    let mut s = connect(srv.port);

    // 请求 1：Range 0-99
    range_req(&mut s, &srv.token, "bytes=0-99");
    let r1 = read_resp(&mut s, true);
    assert!(r1.head.starts_with("HTTP/1.1 206 Partial Content"), "{}", r1.head);
    assert!(r1.head.contains("Content-Range: bytes 0-99/12000"), "{}", r1.head);
    assert!(r1.head.contains("Connection: keep-alive"), "{}", r1.head);
    assert_eq!(r1.body, plain[0..100]);

    // 请求 2：同一 TCP 连接，跨段 Range 5000-5199
    range_req(&mut s, &srv.token, "bytes=5000-5199");
    let r2 = read_resp(&mut s, true);
    assert!(r2.head.starts_with("HTTP/1.1 206 Partial Content"), "{}", r2.head);
    assert!(r2.head.contains("Content-Range: bytes 5000-5199/12000"), "{}", r2.head);
    assert_eq!(r2.body, plain[5000..5200]);

    // 请求 3：同一连接 full GET（200 语义不变）
    req(&mut s, &format!("GET /{} HTTP/1.1", srv.token));
    let r3 = read_resp(&mut s, true);
    assert!(r3.head.starts_with("HTTP/1.1 200 OK"), "{}", r3.head);
    assert!(r3.head.contains("Content-Length: 12000"), "{}", r3.head);
    assert!(r3.head.contains("video/mp4"), "{}", r3.head);
    assert_eq!(r3.body, plain[..]);
}

#[test]
fn keepalive_options_head_416_semantics() {
    let _g = glock();
    let plain: Vec<u8> = (0..9_000u32).map(|i| (i % 241) as u8).collect();
    let srv = Server::start(61, "lb_ka2.cbox", &plain, 4096);
    let mut s = connect(srv.port);

    // OPTIONS（同连接后续还要用：204 语义不变）
    req(&mut s, &format!("OPTIONS /{} HTTP/1.1", srv.token));
    let r = read_resp(&mut s, false);
    assert!(r.head.starts_with("HTTP/1.1 204 No Content"), "{}", r.head);
    assert!(r.head.contains("Allow: GET, HEAD, OPTIONS"), "{}", r.head);
    assert!(r.head.contains("Accept-Ranges: bytes"), "{}", r.head);

    // HEAD：headers only（同连接；HEAD 语义回归：无 body、Content-Length 为对象大小）
    req(&mut s, &format!("HEAD /{} HTTP/1.1", srv.token));
    let r = read_resp(&mut s, false);
    assert!(r.head.starts_with("HTTP/1.1 200 OK"), "{}", r.head);
    assert!(r.head.contains("Content-Length: 9000"), "{}", r.head);
    assert!(r.body.is_empty(), "HEAD 响应应无 body");

    // 416：越界 Range（同连接）
    range_req(&mut s, &srv.token, "bytes=99999999-");
    let r = read_resp(&mut s, false);
    assert!(r.head.starts_with("HTTP/1.1 416 Range Not Satisfiable"), "{}", r.head);
    assert!(r.head.contains("Content-Range: bytes */9000"), "{}", r.head);
    assert!(r.head.contains("Content-Length: 0"), "{}", r.head);

    // 416 之后连接仍可继续（keep-alive 不受错误状态影响）
    range_req(&mut s, &srv.token, "bytes=100-199");
    let r = read_resp(&mut s, true);
    assert!(r.head.starts_with("HTTP/1.1 206 Partial Content"), "{}", r.head);
    assert_eq!(r.body, plain[100..200]);

    // 403（错 token）后连接关闭（安全边界：不给试探者复用机会）
    let mut s2 = connect(srv.port);
    req(&mut s2, "GET /deadbeef HTTP/1.1");
    let r = read_resp(&mut s2, false);
    assert!(r.head.starts_with("HTTP/1.1 403"), "{}", r.head);
    let mut b = [0u8; 8];
    assert_eq!(s2.read(&mut b).unwrap(), 0, "403 后应关闭连接");

    // 405：非 GET/HEAD/OPTIONS 方法（token 正确）→ 关闭连接
    let mut s3 = connect(srv.port);
    req(&mut s3, &format!("POST /{} HTTP/1.1", srv.token));
    let r = read_resp(&mut s3, false);
    assert!(r.head.starts_with("HTTP/1.1 405"), "{}", r.head);
    assert_eq!(s3.read(&mut b).unwrap(), 0, "405 后应关闭连接");
}

#[test]
fn connection_close_request_closes() {
    let _g = glock();
    let plain: Vec<u8> = (0..5_000u32).map(|i| (i % 253) as u8).collect();
    let srv = Server::start(62, "lb_ka3.cbox", &plain, 4096);
    let mut s = connect(srv.port);

    write!(s, "GET /{} HTTP/1.1\r\nHost: x\r\nConnection: close\r\n\r\n", srv.token).unwrap();
    let r = read_resp(&mut s, true);
    assert!(r.head.starts_with("HTTP/1.1 200 OK"), "{}", r.head);
    assert!(r.head.contains("Connection: close"), "{}", r.head);
    assert_eq!(r.body, plain[..]);
    // 响应完成即服务端关闭：再读为 EOF
    let mut b = [0u8; 8];
    assert_eq!(s.read(&mut b).unwrap(), 0, "Connection: close 请求后连接应关闭");
}

#[test]
fn http10_default_close_keepalive_optin() {
    let _g = glock();
    let plain: Vec<u8> = (0..3_000u32).map(|i| (i % 250) as u8).collect();
    let srv = Server::start(63, "lb_ka4.cbox", &plain, 4096);

    // HTTP/1.0 无 Connection 头：默认关闭
    let mut s = connect(srv.port);
    req(&mut s, &format!("GET /{} HTTP/1.0", srv.token));
    let r = read_resp(&mut s, true);
    assert!(r.head.contains("Connection: close"), "{}", r.head);
    let mut b = [0u8; 8];
    assert_eq!(s.read(&mut b).unwrap(), 0, "HTTP/1.0 默认应关闭");

    // HTTP/1.0 + Connection: keep-alive：保持并可发第二请求
    let mut s2 = connect(srv.port);
    write!(s2, "GET /{} HTTP/1.0\r\nHost: x\r\nConnection: keep-alive\r\n\r\n", srv.token).unwrap();
    let r = read_resp(&mut s2, true);
    assert!(r.head.contains("Connection: keep-alive"), "{}", r.head);
    assert_eq!(r.body, plain[..]);
    write!(s2, "GET /{} HTTP/1.0\r\nHost: x\r\nConnection: keep-alive\r\nRange: bytes=0-99\r\n\r\n", srv.token).unwrap();
    let r2 = read_resp(&mut s2, true);
    assert!(r2.head.starts_with("HTTP/1.1 206"), "{}", r2.head);
    assert_eq!(r2.body, plain[0..100]);
}

// ------------------------- 并发请求安全 -------------------------

#[test]
fn concurrent_requests_are_safe() {
    let _g = glock();
    let plain: Arc<Vec<u8>> = Arc::new((0..200_000u32).map(|i| (i % 247) as u8).collect());
    let srv = Server::start(64, "lb_conc.cbox", &plain, 8192);
    let token = Arc::new(srv.token.clone());
    let port = srv.port;

    let handles: Vec<_> = (0..8usize)
        .map(|t| {
            let plain = plain.clone();
            let token = token.clone();
            std::thread::spawn(move || {
                for k in 0..4usize {
                    let start = ((t * 4 + k) * 5_137) % (plain.len() - 1_000);
                    let end = start + 999;
                    let mut s = connect(port);
                    write!(
                        s,
                        "GET /{token} HTTP/1.1\r\nHost: x\r\nRange: bytes={start}-{end}\r\nConnection: close\r\n\r\n"
                    )
                    .unwrap();
                    let r = read_resp(&mut s, true);
                    assert!(r.head.starts_with("HTTP/1.1 206"), "{}", r.head);
                    assert_eq!(&r.body[..], &plain[start..=end], "并发请求数据不一致 @ {start}-{end}");
                }
            })
        })
        .collect();
    for h in handles {
        h.join().unwrap();
    }
}

// ------------------------- 解密段缓存：命中 / 未命中 / LRU -------------------------

#[test]
fn seg_cache_hit_miss_lru_eviction() {
    // 独立实例：4 条目上限
    let mut c = SegCache::new(4 * 1024 * 1024, 4);
    for i in 0..4u64 {
        c.insert(1, i, vec![i as u8; 100]);
    }
    // 命中：返回正确段并刷新 LRU
    assert_eq!(c.get(1, 0).unwrap(), vec![0u8; 100]);
    let st = c.stats();
    assert_eq!(st.hits, 1);
    assert_eq!(st.misses, 0);
    // 未命中
    assert!(c.get(1, 99).is_none());
    assert_eq!(c.stats().misses, 1);

    // 插入第 5 段触发 LRU 淘汰：idx 1 是最久未用（idx 0 刚被 get 刷新）
    c.insert(1, 4, vec![4u8; 100]);
    assert!(c.get(1, 1).is_none(), "LRU 应淘汰 idx 1");
    assert!(c.get(1, 0).is_some(), "idx 0 刚访问过不应淘汰");
    assert!(c.get(1, 2).is_some());
    assert!(c.get(1, 3).is_some());
    assert!(c.get(1, 4).is_some());
    assert_eq!(c.stats().entries, 4, "条目数恒不超上限");

    // 字节上限淘汰：250 B 上限、每段 100 B → 至多驻留 2 段
    let mut c2 = SegCache::new(250, 100);
    c2.insert(7, 0, vec![1u8; 100]);
    c2.insert(7, 1, vec![2u8; 100]);
    c2.insert(7, 2, vec![3u8; 100]);
    let st = c2.stats();
    assert!(st.bytes <= 250, "字节上限被突破: {}", st.bytes);
    assert!(c2.get(7, 0).is_none(), "字节上限淘汰最旧段");
    assert!(c2.get(7, 2).is_some());

    // 对象维度互不串扰
    let mut c3 = SegCache::new(1024 * 1024, 8);
    c3.insert(1, 0, vec![1u8; 16]);
    c3.insert(2, 0, vec![2u8; 16]);
    assert_eq!(c3.get(1, 0).unwrap(), vec![1u8; 16]);
    assert_eq!(c3.get(2, 0).unwrap(), vec![2u8; 16]);
    assert_eq!(c3.entries_of(1), 1);
    assert_eq!(c3.clear_object(1), 1);
    assert!(c3.get(1, 0).is_none());
    assert!(c3.get(2, 0).is_some(), "clear_object 不应波及其他对象");
}

#[test]
fn seg_cache_never_exceeds_bound() {
    // 默认上限：40 段 × 1 MiB 插入后严格 ≤ 16 MiB / 16 段
    let mut c = SegCache::new(SEG_CACHE_MAX_BYTES, SEG_CACHE_MAX_ENTRIES);
    for i in 0..40u64 {
        c.insert(3, i, vec![(i % 256) as u8; 1024 * 1024]);
        let st = c.stats();
        assert!(st.bytes <= SEG_CACHE_MAX_BYTES, "插入 {i} 段后字节超上限: {}", st.bytes);
        assert!(st.entries <= SEG_CACHE_MAX_ENTRIES, "插入 {i} 段后条目超上限: {}", st.entries);
    }
    let st = c.stats();
    assert_eq!(st.entries, SEG_CACHE_MAX_ENTRIES);
    assert_eq!(st.bytes, SEG_CACHE_MAX_BYTES);

    // 单段超过字节上限：拒绝缓存并立即清零（严格有界防御）
    let mut c2 = SegCache::new(1024, 100);
    c2.insert(9, 0, vec![7u8; 2048]);
    assert_eq!(c2.stats().entries, 0, "超限段不得驻留");
    assert_eq!(c2.stats().bytes, 0);
    assert_eq!(c2.stats().wiped_bytes, 2048, "被拒绝的超限段也必须清零");
}

// ------------------------- 解密段缓存：清零（best-effort zeroize） -------------------------

#[test]
fn seg_cache_zeroize_on_evict_and_clear() {
    // 清零原语有效性：volatile 写零后内容为全零
    let mut buf = [1u8; 32];
    wipe(&mut buf);
    assert_eq!(buf, [0u8; 32]);

    // 淘汰清零：3 段 × 300 B、上限 2 段 → 被淘汰段清零记账
    let mut c = SegCache::new(1024 * 1024, 2);
    c.insert(5, 0, vec![1u8; 300]);
    c.insert(5, 1, vec![2u8; 300]);
    c.insert(5, 2, vec![3u8; 300]);
    assert_eq!(c.stats().entries, 2);
    assert_eq!(c.stats().wiped_bytes, 300, "LRU 淘汰段应清零 300 B");

    // clear_object 只清该对象并记账（独立实例，宽上限避免与淘汰路径混杂）
    let mut c = SegCache::new(1024 * 1024, 8);
    c.insert(5, 0, vec![1u8; 300]);
    c.insert(5, 1, vec![2u8; 300]);
    c.insert(6, 0, vec![9u8; 300]);
    let before = c.stats().wiped_bytes;
    assert_eq!(c.clear_object(5), 2);
    assert_eq!(c.stats().wiped_bytes - before, 600, "clear_object 清零 2 段 × 300 B");
    assert_eq!(c.entries_of(5), 0);
    assert_eq!(c.entries_of(6), 1);

    // clear_all：剩余段全部清零；本实例累计 = 全部插入明文 900 B
    let before = c.stats().wiped_bytes;
    c.clear_all();
    let st = c.stats();
    assert_eq!(st.entries, 0);
    assert_eq!(st.bytes, 0);
    assert_eq!(st.wiped_bytes - before, 300, "clear_all 清零剩余 300 B");
    assert_eq!(st.wiped_bytes, 900, "3 段 × 300 B 全部被清零");
}

#[test]
fn stop_server_zeroizes_object_cache() {
    let _g = glock();
    let plain: Vec<u8> = (0..20_000u32).map(|i| (i % 249) as u8).collect();
    let srv = Server::start(65, "lb_wipe.cbox", &plain, 4096);
    let obj = loopback::server_obj_id(srv.port).unwrap();

    // 请求产生缓存条目（段 0 与段 2）
    let mut s = connect(srv.port);
    range_req(&mut s, &srv.token, "bytes=0-99");
    read_resp(&mut s, true);
    range_req(&mut s, &srv.token, "bytes=9000-9099");
    read_resp(&mut s, true);
    assert!(loopback::cache_entries_of(obj) >= 2, "请求后应有缓存段驻留");

    // 停止服务：该对象驻留明文段立即清零
    assert!(loopback::stop(srv.port));
    assert_eq!(loopback::cache_entries_of(obj), 0, "停止后缓存段应全部清零");
    // 幂等
    assert!(!loopback::stop(srv.port));
}

// ------------------------- 微基准：冷 seek vs 缓存命中 -------------------------

#[test]
fn bench_cold_vs_cached_seek() {
    let _g = glock();
    // 2.5 MiB / 1 MiB 段（3 段）
    let plain: Vec<u8> = (0..2_500_000u32).map(|i| (i % 251) as u8).collect();
    let srv = Server::start(66, "lb_bench.cbox", &plain, 1024 * 1024);
    let obj = loopback::server_obj_id(srv.port).unwrap();

    // 冷：每次清该对象缓存后 seek 到段 1（open+seek+解密）
    let mut cold = Vec::new();
    for _ in 0..5 {
        loopback::cache_clear_object(obj);
        let mut s = connect(srv.port);
        let t0 = Instant::now();
        range_req(&mut s, &srv.token, "bytes=1500000-1500099");
        let r = read_resp(&mut s, true);
        cold.push(t0.elapsed());
        assert_eq!(r.body, plain[1500000..1500100]);
    }
    // 热：同一段重复回拖（缓存命中免 open+seek+解密）
    let mut hot = Vec::new();
    for _ in 0..20 {
        let mut s = connect(srv.port);
        let t0 = Instant::now();
        range_req(&mut s, &srv.token, "bytes=1500000-1500099");
        let r = read_resp(&mut s, true);
        hot.push(t0.elapsed());
        assert_eq!(r.body, plain[1500000..1500100]);
    }
    let avg = |v: &[Duration]| v.iter().sum::<Duration>() / (v.len() as u32);
    println!(
        "[bench] cold seek (miss): {:?} / cached seek (hit): {:?}",
        avg(&cold),
        avg(&hot)
    );
}
