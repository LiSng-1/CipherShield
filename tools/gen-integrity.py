#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
gen-integrity.py — APK 完整性清单生成与校验工具（v3 全量覆盖 + RSA 签名，docs/02 §7.8）

清单 v3（CBXI3）契约：entries 必须等于“APK 内全部非目录 ZIP 条目”减去固定排除集
（清单自身、随包公钥、遗留 HMAC 密钥、v1 JAR 签名产物）。除这些外全部入清单：
根级 classes*.dex、AndroidManifest.xml、resources.arsc、res/**、kotlin/**、META-INF/**
（非签名元数据）、DebugProbesKt.bin、kotlin-tooling-metadata.json、lib/**、assets/**。
未列入清单的非排除条目 fail-closed（verify 直接失败；运行时严格模式记入 mismatches
`__unlisted__:<path>`）。APK 必须含 AndroidManifest.xml、resources.arsc 与至少一个
根级 classes*.dex；清单同样必须覆盖它们。

用法:
    python tools/gen-integrity.py generate --from-apk X.apk   # 唯一生成入口：从已构建 APK 提取最终字节
    python tools/gen-integrity.py verify X.apk                # 信任根公钥验签 + 逐条哈希 + 未列/必需类别审计

    全局选项（写在子命令前）: --root <repo>  --key <RSA 私钥 PEM>  --pub <verify 信任根公钥>
    子命令必填：不再支持无参 generate，也不再扫描源目录（v3 只能从真实 APK 产物生成）。

构建顺序（release 封闭循环，推荐直接 `bash tools/build-apk.sh --release`）:
    1) tools/build-rust-android.sh                 # 三 ABI libcbx_core.so → jniLibs
    2) tools/build-release-apk.sh                  # 构建 → generate --from-apk → 再构建 → verify/gate（漂移自动重试）
    3) check-release-apk.sh 的门禁同时核对 APK 实际签名证书与 tools/release-cert.sha256
    第 1 轮 APK 仅作中间产物：generate 从其最终字节生成清单并写入源 assets/；
    第 2 轮把新清单打进 APK；verify 通过才说明“最终 APK 内嵌清单 == 源清单 == 校验通过的清单”。

密钥:
    - 私钥路径优先级（generate 签名用）: --key 参数 > 环境变量 CBX_INTEGRITY_KEY
      > 默认 tools/keys/integrity-dev-private.pem。
      使用默认路径或自动生成新密钥时打印醒目 WARNING：开发密钥仅限本地调试，
      发布必须以 CBX_INTEGRITY_KEY（或 --key）注入维护者私钥。
    - 私钥（dev，gitignore，绝不提交/随包）: tools/keys/integrity-dev-private.pem
      RSA-3072，PKCS#8 PEM；不存在时 generate 自动生成（自动生成同样打印 WARNING）。
      发布前应换发布密钥（CBX_INTEGRITY_KEY / --key 注入）。
    - 公钥（随包，非秘密，须提交）: app/android/app/src/main/assets/integrity.pub
      SubjectPublicKeyInfo PEM（-----BEGIN PUBLIC KEY-----）；每次 generate 从私钥导出覆写。
    - 旧 HMAC 对称钥 assets/integrity.key 不再生成/使用：generate 清理源目录中的遗留文件，
      verify 对 APK 中仍存在的遗留 integrity.key 告警且不将其纳入清单。

清单 JSON（version 3；键排序、compact、无时间戳、entries 按 path 的 UTF-8 字节升序）:
    {"alg":"sha256","coverage":"all",
     "entries":[{"path":"AndroidManifest.xml","sha256":"<hex>","size":123}, ...],
     "sig":"<base64(RSA PKCS#1 v1.5 SHA-256 signature)>","sig_alg":"rsassa-pkcs1v15-sha256","version":3}

签名规范字节（与 IntegrityChecker.kt 逐字节一致，UTF-8）:
    b"CBXI3\\n" + 每条（按 path 的 UTF-8 字节升序）: f"{path}\\x00{sha256}\\x00{size}\\n" 的 UTF-8 拼接
    - sha256 为清单里保存的十六进制字符串（生成器输出小写），size 为十进制整数；
      文件之间无额外分隔，整体无 BOM、无结尾多余换行（每条自带 \\n）。
    - 只覆盖 entries；version=3 / alg=sha256 / sig_alg=rsassa-pkcs1v15-sha256 / coverage=all
      是强制匹配的固定格式字段（verify 端精确校验后才认签名）。
    - 签名 = RSASSA-PKCS1-v1_5(SHA-256(规范字节))，等价 Java "SHA256withRSA"；
      Python 用 pycryptodome 的 pkcs1_15 + SHA256。PKCS#1 v1.5 确定性签名 → 同样输入字节可复现。
    - version 3 前缀 "CBXI3\\n" 与 v2 的 "CBXI2\\n"、旧 HMAC v1 的 "CBXI1\\n" 明确不同；
      v3 同时引入“全量覆盖 + 未列 fail-closed + 重复条目拒绝”契约，旧 v2 清单必须重新 generate。

退出码: 0 通过 / 1 校验失败（内容、格式、覆盖、重复条目）/ 2 参数或环境问题（缺 APK/公钥、
缺 --from-apk、APK 缺必需类别、重复 ZIP 名等）。
"""
import argparse
import base64
import binascii
import hashlib
import json
import os
import re
import sys
import zipfile
from pathlib import Path

try:
    from Crypto.Hash import SHA256
    from Crypto.PublicKey import RSA
    from Crypto.Signature import pkcs1_15
except ImportError as _ex:  # pragma: no cover - 缺依赖时给出可执行提示
    raise SystemExit("ERROR: 需要 pycryptodome（python -m pip install pycryptodome）: %s" % _ex)

SIG_PREFIX = b"CBXI3\n"
MANIFEST_NAME = "assets/integrity.json"
PUB_NAME = "assets/integrity.pub"
LEGACY_KEY_NAME = "assets/integrity.key"
# 清单自身 / 随包公钥 / 遗留对称钥不参与哈希（否则鸡生蛋；遗留 key 不应再随包）
EXCLUDE = {MANIFEST_NAME, PUB_NAME, LEGACY_KEY_NAME}
# v1 JAR 签名产物（MANIFEST.MF / *.SF / *.RSA / *.DSA / *.EC）：由 APK 签名方案覆盖，不入清单。
# 当前 v1 未启用，实际不存在；仅作为固定排除集的一部分锁定行为。
JAR_SIG_RE = re.compile(r"^META-INF/(?:MANIFEST\.MF|[^/]+\.(?:SF|RSA|DSA|EC))$", re.IGNORECASE)
DEX_RE = re.compile(r"^classes[0-9]*\.dex$")
REQUIRED_ROOT = ("AndroidManifest.xml", "resources.arsc")
HEX64_RE = re.compile(r"^[0-9a-fA-F]{64}$")
MANIFEST_VERSION = 3
COVERAGE = "all"
DIGEST_ALG = "sha256"
SIG_ALG = "rsassa-pkcs1v15-sha256"
RSA_KEY_BITS = 3072
RSA_MIN_KEY_BITS = 3072


def repo_root() -> Path:
    return Path(__file__).resolve().parent.parent


def assets_dir_of(root: Path) -> Path:
    return root / "app" / "android" / "app" / "src" / "main" / "assets"


def is_excluded(name: str) -> bool:
    """固定排除集：清单/公钥/遗留 HMAC 密钥 + v1 JAR 签名产物。"""
    return name in EXCLUDE or JAR_SIG_RE.match(name) is not None


def load_or_create_private_key(key_path: Path):
    """读取 RSA 私钥（PEM/DER）；不存在则生成 RSA-3072 私钥并落盘（gitignore，绝不随包）。"""
    if key_path.exists():
        try:
            key = RSA.import_key(key_path.read_bytes())
        except (ValueError, IndexError, TypeError) as ex:
            raise SystemExit(
                "ERROR: 无法解析 RSA 私钥 %s: %s（若为旧 HMAC 对称钥文件，请删除后重跑 generate）"
                % (key_path, ex)
            )
        if not key.has_private():
            raise SystemExit("ERROR: 不是 RSA 私钥: %s" % key_path)
        if key.size_in_bits() < RSA_MIN_KEY_BITS:
            raise SystemExit(
                "ERROR: RSA 私钥过短: %s（%d bit < %d bit）"
                % (key_path, key.size_in_bits(), RSA_MIN_KEY_BITS)
            )
        return key
    key_path.parent.mkdir(parents=True, exist_ok=True)
    key = RSA.generate(RSA_KEY_BITS)
    key_path.write_bytes(key.export_key(format="PEM", pkcs=8, passphrase=None, protection=None))
    try:
        key_path.chmod(0o600)
    except OSError:
        pass  # Windows 无 POSIX 权限位
    warn_dev_key("自动生成了新的 RSA-%d 开发私钥（勿提交、勿随包）" % key.size_in_bits(), key_path)
    print("已生成 RSA-%d 开发私钥: %s（勿提交、勿随包）" % (key.size_in_bits(), key_path))
    return key


def warn_dev_key(reason: str, key_path: Path) -> None:
    """醒目 WARNING：开发密钥仅限本地调试；发布必须注入维护者密钥（CBX_INTEGRITY_KEY / --key）。"""
    bar = "=" * 78
    print(bar)
    print("WARNING: %s" % reason)
    print("         当前私钥: %s" % key_path)
    print("         开发密钥仅限本地调试使用；发布构建必须通过环境变量 CBX_INTEGRITY_KEY（或 --key）")
    print("         注入维护者私钥，否则已安装设备的信任根将是一把公开的开发密钥。")
    print(bar)


def public_key_pem(private_key) -> str:
    """从私钥导出 SubjectPublicKeyInfo PEM 公钥（随包资产内容；无秘密）。"""
    pem = private_key.publickey().export_key(format="PEM").decode("ascii").strip()
    return pem + "\n"


def read_public_key_bytes(raw: bytes):
    """解析 SPKI PEM/DER 公钥；拒绝私钥。失败抛 ValueError。"""
    try:
        key = RSA.import_key(raw)
    except (ValueError, IndexError, TypeError) as ex:
        raise ValueError("无法解析 RSA 公钥: %s" % ex)
    if key.has_private():
        raise ValueError("公钥位置包含的是私钥")
    return key


def read_public_key(path: Path):
    return read_public_key_bytes(path.read_bytes())


def sha256_stream(fp) -> str:
    d = hashlib.sha256()
    while True:
        chunk = fp.read(1024 * 1024)
        if not chunk:
            break
        d.update(chunk)
    return d.hexdigest()


def make_entry(path: str, digest: str, size: int) -> dict:
    return {"path": path, "sha256": digest, "size": int(size)}


def _sort_entries(entries):
    """按 path 的 UTF-8 字节（无符号字典序）升序；Kotlin 侧用同一比较。"""
    return sorted(entries, key=lambda e: str(e["path"]).encode("utf-8"))


def _duplicate_names(names) -> list:
    """返回重复出现的名称（保持首次重复的顺序，去重）。"""
    seen = set()
    dups = []
    for n in names:
        if n in seen and n not in dups:
            dups.append(n)
        seen.add(n)
    return dups


def apk_non_dir_names(apk: Path) -> list:
    """APK 内全部非目录 ZIP 条目名（保留重复，按中央目录顺序）。"""
    with zipfile.ZipFile(apk) as z:
        return [i.filename for i in z.infolist() if not i.filename.endswith("/")]


def scan_apk(apk: Path) -> list:
    """
    全量扫描已构建 APK：所有非目录、非排除条目 → 哈希/大小（字节与打包产物一致）。

    - 重复 ZIP 条目名 → ValueError（解析歧义，拒绝生成/校验）。
    - 不做必需类别审计（见 required_problems）；不读取/不依赖旧清单。
    """
    entries = []
    with zipfile.ZipFile(apk) as z:
        infos = [i for i in z.infolist() if not i.filename.endswith("/")]
        dups = _duplicate_names([i.filename for i in infos])
        if dups:
            raise ValueError("APK 含重复 ZIP 条目名: %s" % ", ".join(dups))
        for info in infos:
            name = info.filename
            if is_excluded(name):
                continue
            with z.open(info) as fp:
                entries.append(make_entry(name, sha256_stream(fp), info.file_size))
    return _sort_entries(entries)


def required_problems(apk_names, entries) -> list:
    """
    必需类别审计：APK 与清单都必须包含 AndroidManifest.xml、resources.arsc 与
    至少一个根级 classes*.dex。返回问题列表（空 = 满足）。
    """
    problems = []
    apk_set = set(apk_names)
    listed = set()
    for e in entries:
        if isinstance(e, dict) and isinstance(e.get("path"), str):
            listed.add(e["path"])

    for req in REQUIRED_ROOT:
        if req not in apk_set:
            problems.append("APK 缺少必需条目: %s" % req)
    if not any(DEX_RE.match(n) for n in apk_names):
        problems.append("APK 缺少必需条目: classes*.dex（根级 dex）")
    for req in REQUIRED_ROOT:
        if req not in listed:
            problems.append("清单缺少必需条目: %s" % req)
    if not any(DEX_RE.match(p) for p in listed):
        problems.append("清单缺少必需条目: classes*.dex（根级 dex）")
    return problems


def coverage_problems(apk_names, entries) -> list:
    """
    覆盖审计（fail-closed）：
      - APK 内非目录条目、不在清单、且不属于固定排除集 → “未覆盖条目（fail-closed）”
      - 清单列出的 path 属于排除集（不得入清单）→ 问题
    “清单列出但 APK 缺失”由逐条哈希阶段报“缺失条目”，此处不重复。
    """
    problems = []
    listed_list = []
    for e in entries:
        if isinstance(e, dict) and isinstance(e.get("path"), str):
            listed_list.append(e["path"])
    listed = set(listed_list)
    for name in apk_names:
        if name not in listed and not is_excluded(name):
            problems.append("未覆盖条目（fail-closed）: %s" % name)
    for p in listed_list:
        if is_excluded(p):
            problems.append("清单列出了排除条目（不得入清单）: %s" % p)
    return problems


def canonical_bytes(entries) -> bytes:
    """
    签名规范字节（与 IntegrityChecker.kt 逐字节一致，UTF-8）:
        b"CBXI3\\n" + 每条（按 path 的 UTF-8 字节升序）: f"{path}\\x00{sha256}\\x00{size}\\n"
    """
    buf = bytearray(SIG_PREFIX)
    for e in _sort_entries(entries):
        line = "%s\x00%s\x00%d\n" % (e["path"], e["sha256"], int(e["size"]))
        buf.extend(line.encode("utf-8"))
    return bytes(buf)


def sign_canonical(private_key, entries) -> str:
    """RSASSA-PKCS1-v1_5 + SHA-256 over canonical_bytes，返回标准 Base64 字符串。"""
    digest = SHA256.new(canonical_bytes(entries))
    signature = pkcs1_15.new(private_key).sign(digest)
    return base64.b64encode(signature).decode("ascii")


def verify_canonical(public_key, entries, sig_b64: str) -> bool:
    """用 RSA 公钥验证 canonical_bytes 的 PKCS#1 v1.5 SHA-256 签名；不符抛 ValueError。"""
    sig = base64.b64decode(sig_b64.encode("ascii"), validate=True)
    if not sig:
        raise ValueError("签名为空")
    digest = SHA256.new(canonical_bytes(entries))
    pkcs1_15.new(public_key).verify(digest, sig)
    return True


def build_manifest(private_key, entries) -> dict:
    entries = _sort_entries(entries)
    return {
        "version": MANIFEST_VERSION,
        "alg": DIGEST_ALG,
        "sig_alg": SIG_ALG,
        "coverage": COVERAGE,
        "sig": sign_canonical(private_key, entries),
        "entries": entries,
    }


def canonical_json(obj) -> str:
    return json.dumps(obj, ensure_ascii=False, sort_keys=True, separators=(",", ":"))


def _top_level_distribution(entries) -> str:
    dist = {}
    for e in entries:
        p = e["path"]
        top = p.split("/", 1)[0] if "/" in p else p
        c, b = dist.get(top, (0, 0))
        dist[top] = (c + 1, b + e["size"])
    return ", ".join("%s=%d条/%dB" % (k, v[0], v[1]) for k, v in sorted(dist.items()))


def cmd_generate(root: Path, key_path: Path, from_apk: Path) -> int:
    """v3 唯一生成入口：必须 --from-apk；扫描全量条目 → 必需审计 → RSA 签名 → 写源 assets。"""
    if from_apk is None:
        print(
            "ERROR: generate 必须带 --from-apk <APK>（v3 全量清单只能从真实构建产物生成，"
            "源目录扫描模式已移除）",
            file=sys.stderr,
        )
        return 2
    if not from_apk.is_file():
        print("ERROR: APK 不存在: %s" % from_apk, file=sys.stderr)
        return 2
    try:
        apk_names = apk_non_dir_names(from_apk)
        entries = scan_apk(from_apk)
    except zipfile.BadZipFile as ex:
        print("ERROR: 不是合法 zip/APK: %s（%s）" % (from_apk, ex), file=sys.stderr)
        return 2
    except ValueError as ex:
        print("ERROR: %s" % ex, file=sys.stderr)
        return 2

    req = required_problems(apk_names, entries)
    if req:
        for p in req:
            print("ERROR: %s" % p, file=sys.stderr)
        print(
            "ERROR: APK 缺少必需类别（AndroidManifest.xml / resources.arsc / 根级 classes*.dex），"
            "拒绝生成全量清单: %s" % from_apk,
            file=sys.stderr,
        )
        return 2
    if not entries:
        print("ERROR: 未扫描到任何条目: %s" % from_apk, file=sys.stderr)
        return 2

    private_key = load_or_create_private_key(key_path)
    manifest = build_manifest(private_key, entries)
    out_dir = assets_dir_of(root)
    out_dir.mkdir(parents=True, exist_ok=True)
    out_json = out_dir / "integrity.json"
    out_pub = out_dir / "integrity.pub"
    # 固定 UTF-8 + LF 写字节：跨平台字节可复现，不受文本模式换行转换影响
    out_json.write_bytes((canonical_json(manifest) + "\n").encode("utf-8"))
    out_pub.write_bytes(public_key_pem(private_key).encode("ascii"))

    # 旧 HMAC 对称密钥不再随包：清理源 assets 里的遗留文件（不入清单）
    legacy = out_dir / "integrity.key"
    if legacy.exists():
        legacy.unlink()
        print("已移除遗留 HMAC 对称密钥资产: %s" % legacy)

    total = sum(e["size"] for e in entries)
    print(
        "integrity.json 已生成（from-apk，v%d，coverage=%s）: %d 条目 / %d 字节（待哈希总字节）"
        % (MANIFEST_VERSION, COVERAGE, len(entries), total)
    )
    print("顶层分布: %s" % _top_level_distribution(entries))
    print("来源 APK: %s" % from_apk)
    print("输出: %s（%d 字节）" % (out_json, out_json.stat().st_size))
    print("公钥: %s（RSA-%d，%s；私钥不随包）" % (out_pub, private_key.size_in_bits(), SIG_ALG))
    return 0


def cmd_verify(apk: Path, pub_path: Path) -> int:
    """校验 APK：重复名 → 固定字段 → 条目不变量 → RSA 验签 → 内嵌公钥 → 逐条哈希 → 覆盖/必需审计。"""
    if not apk.is_file():
        print("ERROR: APK 不存在: %s" % apk, file=sys.stderr)
        return 2
    if not pub_path.is_file():
        print("ERROR: 公钥不存在: %s（先跑 generate --from-apk 生成 assets/integrity.pub）" % pub_path, file=sys.stderr)
        return 2
    try:
        trusted_key = read_public_key(pub_path)
    except ValueError as ex:
        print("ERROR: %s: %s" % (ex, pub_path), file=sys.stderr)
        return 2
    trusted_der = trusted_key.export_key(format="DER")

    problems = []
    checked = 0
    try:
        with zipfile.ZipFile(apk) as z:
            apk_names = [i.filename for i in z.infolist() if not i.filename.endswith("/")]

            # 1) 重复 ZIP 条目名：解析歧义，直接记问题（fail-closed）
            dups = _duplicate_names(apk_names)
            if dups:
                problems.append("APK 含重复 ZIP 条目名: %s" % ", ".join(dups))

            # 2) 读清单：缺失/非 UTF-8/非 JSON 对象 → 直接 FAIL（不继续）
            try:
                manifest = json.loads(z.read(MANIFEST_NAME).decode("utf-8"))
            except KeyError:
                print("FAIL: %s 缺少 %s" % (apk, MANIFEST_NAME))
                return 1
            except (UnicodeDecodeError, json.JSONDecodeError) as ex:
                print("FAIL: %s 清单不是合法 UTF-8 JSON: %s" % (apk, ex))
                return 1
            if not isinstance(manifest, dict):
                print("FAIL: %s 清单顶层不是 JSON 对象" % apk)
                return 1

            # 3) 固定字段：version=3 / alg / sig_alg / coverage=all（签名前精确匹配）
            if (
                manifest.get("version") != MANIFEST_VERSION
                or manifest.get("alg") != DIGEST_ALG
                or manifest.get("sig_alg") != SIG_ALG
                or manifest.get("coverage") != COVERAGE
            ):
                problems.append(
                    "清单版本/算法字段异常（需要 version=%d, alg=%s, sig_alg=%s, coverage=%s；"
                    "旧 v2 或 HMAC v1 清单需重新 generate --from-apk）"
                    % (MANIFEST_VERSION, DIGEST_ALG, SIG_ALG, COVERAGE)
                )

            # 4) entries 基本形状
            entries = manifest.get("entries")
            if not isinstance(entries, list):
                problems.append("清单 entries 字段异常（不是数组）")
                entries = []

            # 5) 条目字段合法性 + path 唯一（在验签前做，非法项不会让校验崩溃）
            seen_paths = set()
            dup_paths = []
            for idx, e in enumerate(entries):
                if not isinstance(e, dict):
                    problems.append("清单条目不是对象（#%d）: %r" % (idx, e))
                    continue
                p = e.get("path")
                want_hash = e.get("sha256")
                want_size = e.get("size")
                bad = []
                if not isinstance(p, str) or not p or p.endswith("/"):
                    bad.append("path 非空文件路径")
                if not isinstance(want_hash, str) or not HEX64_RE.match(want_hash):
                    bad.append("sha256 必须为 64 位十六进制")
                if (
                    not isinstance(want_size, int)
                    or isinstance(want_size, bool)
                    or want_size < 0
                ):
                    bad.append("size 必须为非负整数")
                if bad:
                    problems.append("清单条目字段异常（#%d：%s）: %r" % (idx, "；".join(bad), e))
                    continue
                if p in seen_paths:
                    if p not in dup_paths:
                        dup_paths.append(p)
                seen_paths.add(p)
            for p in dup_paths:
                problems.append("清单条目 path 重复: %s" % p)

            # 6) 清单签名：必须用信任根公钥验证通过（只覆盖 entries 的规范字节；非法条目按原样参与规范字节）
            sig_b64 = manifest.get("sig")
            try:
                if not isinstance(sig_b64, str) or not sig_b64:
                    raise ValueError("sig 字段缺失")
                verify_canonical(trusted_key, entries, sig_b64)
            except (
                ValueError,
                TypeError,
                KeyError,
                AttributeError,
                binascii.Error,
                OverflowError,
                UnicodeError,
            ) as ex:
                problems.append("清单签名校验失败（清单被改或签名密钥不对）: %s" % ex)

            # 7) APK 内嵌公钥必须与信任根一致（运行时用的就是这把随包公钥）
            try:
                embedded_raw = z.read(PUB_NAME)
            except KeyError:
                problems.append("APK 缺少公钥资产: %s" % PUB_NAME)
            else:
                try:
                    embedded_key = read_public_key_bytes(embedded_raw)
                    if embedded_key.export_key(format="DER") != trusted_der:
                        problems.append("APK 内公钥与信任公钥不符: %s" % PUB_NAME)
                except ValueError as ex:
                    problems.append("APK 内公钥无效: %s（%s）" % (PUB_NAME, ex))

            if LEGACY_KEY_NAME in z.namelist():
                print("WARN: APK 仍含旧 HMAC 对称密钥资产（不应随包，请清理源 assets/）: %s" % LEGACY_KEY_NAME)

            # 8) 逐条重算哈希并比对（仅字段合法的条目）
            listed = set()
            for e in entries:
                if not isinstance(e, dict):
                    continue
                p = e.get("path")
                want_hash = e.get("sha256")
                want_size = e.get("size")
                if (
                    not isinstance(p, str)
                    or not p
                    or not isinstance(want_hash, str)
                    or not HEX64_RE.match(want_hash)
                    or not isinstance(want_size, int)
                    or isinstance(want_size, bool)
                    or want_size < 0
                ):
                    continue
                listed.add(p)
                try:
                    info = z.getinfo(p)
                except KeyError:
                    problems.append("缺失条目: %s" % p)
                    continue
                with z.open(info) as fp:
                    got = sha256_stream(fp)
                checked += 1
                if got.lower() != want_hash.lower() or info.file_size != want_size:
                    problems.append("哈希/大小不符: %s" % p)

            # 9) 覆盖审计：未列条目 fail-closed；清单不得列出排除条目
            problems.extend(coverage_problems(apk_names, entries))

            # 10) 必需类别审计：APK 与清单都必须含 manifest / arsc / 根级 classes*.dex
            problems.extend(required_problems(apk_names, entries))
    except zipfile.BadZipFile as ex:
        print("FAIL: 不是合法 zip/APK: %s" % ex)
        return 1

    if problems:
        for p in problems:
            print("FAIL: %s" % p)
        print("verify: %s 不通过（%d checked / %d problems）" % (apk, checked, len(problems)))
        return 1
    print(
        "PASS: %s integrity 校验通过（%d 条目，全量覆盖，RSA 签名有效）" % (apk, checked)
    )
    return 0


def main(argv=None) -> int:
    ap = argparse.ArgumentParser(
        description="APK 完整性清单生成/校验（v3 全量覆盖 + RSA-3072 签名，docs/02 §7.8）"
    )
    ap.add_argument("--root", type=Path, default=None, help="仓库根目录（默认自动推断）")
    ap.add_argument(
        "--key",
        type=Path,
        default=None,
        help="RSA 私钥 PEM 路径（仅 generate 使用）。优先级：--key > 环境变量 CBX_INTEGRITY_KEY"
        " > 默认 tools/keys/integrity-dev-private.pem（默认路径为开发密钥，仅限本地调试）",
    )
    ap.add_argument("--pub", "--pubkey", dest="pub", type=Path, default=None, help="verify 的信任根公钥路径（默认 <root>/app/android/app/src/main/assets/integrity.pub）")
    sub = ap.add_subparsers(dest="cmd", required=True, metavar="{generate,verify}")
    g = sub.add_parser(
        "generate",
        help="从已构建 APK 全量生成 assets/integrity.json + assets/integrity.pub 并 RSA 签名（唯一入口）",
    )
    g.add_argument(
        "--from-apk",
        type=Path,
        default=None,
        required=True,
        help="必填：从已构建 APK 提取全部非排除条目的最终字节哈希（v3 不再扫描源目录）",
    )
    v = sub.add_parser("verify", help="用信任根公钥验签、逐条校验并审计覆盖（失败非零退出）")
    v.add_argument("apk", type=Path)
    args = ap.parse_args(argv)

    root = args.root if args.root is not None else repo_root()
    # 私钥路径优先级：--key 参数 > 环境变量 CBX_INTEGRITY_KEY > 默认 tools/keys/integrity-dev-private.pem
    env_key = os.environ.get("CBX_INTEGRITY_KEY", "").strip()
    if args.key is not None:
        key_path, key_source = args.key, "--key"
    elif env_key:
        key_path, key_source = Path(env_key), "CBX_INTEGRITY_KEY"
    else:
        key_path, key_source = root / "tools" / "keys" / "integrity-dev-private.pem", "default"
    pub_path = args.pub if args.pub is not None else assets_dir_of(root) / "integrity.pub"

    if args.cmd == "verify":
        return cmd_verify(args.apk, pub_path)
    if args.cmd == "generate":
        if key_source == "default":
            warn_dev_key("未指定 --key / CBX_INTEGRITY_KEY，使用默认开发私钥路径", key_path)
        return cmd_generate(root, key_path, args.from_apk)
    return 2


if __name__ == "__main__":
    sys.exit(main())
