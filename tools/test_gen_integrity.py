#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
test_gen_integrity.py — gen-integrity.py v3（CBXI3 全量覆盖）闭环测试。

覆盖：生成/密钥隔离/可复现/私钥来源优先级（--key > CBX_INTEGRITY_KEY > 默认开发密钥，含 WARNING）→
正常 verify → 关键条目篡改/删除 → 未列条目 fail-closed →
签名/公钥/版本/coverage 降级 → 必需类别/重复 ZIP 名/重复 path/非法字段 → 二遍稳定/漂移收敛 →
v1 JAR 签名产物排除。所有密钥与资产都在临时 --root 中生成，不触碰仓库真实 tools/keys 与 assets。

用法: python tools/test_gen_integrity.py
"""
import base64
import importlib.util
import json
import os
import shutil
import subprocess
import sys
import tempfile
import uuid
import warnings
import zipfile
from pathlib import Path

from Crypto.PublicKey import RSA

TOOLS = Path(__file__).resolve().parent
GEN = TOOLS / "gen-integrity.py"
MANIFEST_REL = Path("app/android/app/src/main/assets/integrity.json")
PUB_REL = Path("app/android/app/src/main/assets/integrity.pub")
KEY_REL = Path("tools/keys/integrity-dev-private.pem")

# 最小但“真实形状”的 APK 条目集（v3 全量覆盖夹具）：根级 dex/manifest/arsc/res/kotlin/META-INF 元数据等
FIXTURE = {
    "AndroidManifest.xml": b"\x03\x00\x08\x00fake-binary-manifest-" + b"m" * 128,
    "DebugProbesKt.bin": b"probes-" + b"p" * 16,
    "assets/hello.txt": "你好 integrity".encode("utf-8"),
    # 遗留 HMAC 对称密钥：在 APK 中应被排除（不入清单、不算未覆盖），仅 WARN
    "assets/integrity.key": b"legacy-hmac-secret-" + b"k" * 12,
    "classes.dex": b"dex\n035\x00" + b"d" * 200,
    "classes2.dex": b"dex\n035\x00" + b"e" * 160,
    "kotlin-tooling-metadata.json": b'{"schemaVersion":"1.0.0"}',
    "kotlin/MainKt.kotlin_metadata": b"kotlin-metadata-" + b"k" * 32,
    "lib/arm64-v8a/libcbx_core.so": b"\x7fELF-fake-cbx-core-arm64-" + b"a" * 128,
    "lib/x86_64/libcbx_core.so": b"\x7fELF-fake-cbx-core-" + b"x" * 256,
    "res/layout/main.xml": b"<LinearLayout/>" * 4,
    "resources.arsc": b"\x02\x00\x0c\x00fake-arsc-" + b"r" * 96,
    "META-INF/androidx.core_core.version": b"1.13.1\n",
    "META-INF/services/com.example.Service": b"com.example.Impl\n",
}
EXCLUDE = {"assets/integrity.json", "assets/integrity.pub", "assets/integrity.key"}
EXPECTED_PATHS = sorted((p for p in FIXTURE if p not in EXCLUDE), key=lambda p: p.encode("utf-8"))
N = len(EXPECTED_PATHS)

# 关键覆盖类别：每个都必须被篡改检测命中（P4）
TAMPER_PATHS = [
    "classes.dex",
    "classes2.dex",
    "AndroidManifest.xml",
    "resources.arsc",
    "res/layout/main.xml",
    "lib/x86_64/libcbx_core.so",
    "assets/hello.txt",
]

_SPEC = importlib.util.spec_from_file_location("gen_integrity_under_test", str(GEN))
gen = importlib.util.module_from_spec(_SPEC)
_SPEC.loader.exec_module(gen)


def run_cli(*args, expect: int, env_extra=None) -> str:
    env = dict(os.environ)
    env["PYTHONUTF8"] = "1"
    env["PYTHONIOENCODING"] = "utf-8"
    # 隔离宿主环境：默认清除 CBX_INTEGRITY_KEY，保证用例一律使用临时 --root 下的密钥；
    # 需要验证密钥优先级的用例通过 env_extra 显式注入。
    env.pop("CBX_INTEGRITY_KEY", None)
    if env_extra:
        env.update(env_extra)
    proc = subprocess.run(
        [sys.executable, str(GEN), *args],
        capture_output=True,
        text=True,
        encoding="utf-8",
        errors="replace",
        env=env,
    )
    out = proc.stdout + proc.stderr
    if proc.returncode != expect:
        raise AssertionError("CLI %r 期望退出码 %d 实得 %d\n%s" % (args, expect, proc.returncode, out))
    return out


def build_fake_apk(
    root: Path,
    out: Path,
    tamper=None,
    drop=None,
    extra=None,
    replace=None,
    embed_manifest: bool = False,
    mutate_manifest=None,
    duplicate=None,
    only=None,
) -> None:
    """
    构造假 APK（默认含全部 FIXTURE + 遗留 integrity.key）：
      - tamper: 路径或路径列表，翻转该条目末字节 1 bit
      - drop: 路径或路径列表，删除条目
      - extra: dict[path, bytes]，追加条目（可含未列 evil 条目）
      - replace: dict[path, bytes]，覆盖已有/新增条目（优先于 embed_manifest）
      - embed_manifest: 把当前源 assets 的 integrity.json + integrity.pub 写回 APK（模拟第二遍）
      - mutate_manifest: 对嵌入的清单字节做篡改（需同时 embed 公钥；除非 replace 覆盖）
      - duplicate: 路径或路径列表，同一条目名写两次（重复 ZIP 名）
      - only: 只保留 FIXTURE 中指定的路径集合（可传空集合构造空 APK）
    """
    drops = {drop} if isinstance(drop, str) else set(drop or ())
    tampers = {tamper} if isinstance(tamper, str) else set(tamper or ())
    dups = {duplicate} if isinstance(duplicate, str) else set(duplicate or ())
    entries = {}
    for name, data in FIXTURE.items():
        if only is not None and name not in only:
            continue
        entries[name] = data
    assets = root / "app" / "android" / "app" / "src" / "main" / "assets"
    if embed_manifest or mutate_manifest:
        entries["assets/integrity.json"] = (assets / "integrity.json").read_bytes()
        entries["assets/integrity.pub"] = (assets / "integrity.pub").read_bytes()
    if extra:
        entries.update(extra)
    if replace:
        entries.update(replace)
    for name in drops:
        entries.pop(name, None)
    if mutate_manifest:
        entries["assets/integrity.json"] = mutate_manifest(entries["assets/integrity.json"])

    with warnings.catch_warnings():
        # 重复 ZIP 名用例会触发 zipfile 的 UserWarning：这是被刻意构造的负向夹具
        warnings.simplefilter("ignore")
        with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED) as z:
            for name in sorted(entries):
                data = entries[name]
                if name in tampers and data:
                    data = data[:-1] + bytes([data[-1] ^ 0xFF])
                z.writestr(name, data)
                if name in dups:
                    z.writestr(name, data)


def load_manifest(data: bytes) -> dict:
    return json.loads(data.decode("utf-8"))


def dump_manifest(manifest: dict) -> bytes:
    return json.dumps(manifest, ensure_ascii=False, sort_keys=True, separators=(",", ":")).encode("utf-8")


def edit_manifest_sha(data: bytes) -> bytes:
    """改清单条目哈希但不重签。"""
    man = load_manifest(data)
    man["entries"][0]["sha256"] = "0" * 64
    return dump_manifest(man)


def drop_manifest_entry(data: bytes) -> bytes:
    """从清单删一个条目但不重签。"""
    man = load_manifest(data)
    man["entries"].pop()
    return dump_manifest(man)


def flip_signature(data: bytes) -> bytes:
    """篡改签名（翻转末字节 1 bit）。"""
    man = load_manifest(data)
    sig = bytearray(base64.b64decode(man["sig"], validate=True))
    sig[-1] ^= 0x01
    man["sig"] = base64.b64encode(bytes(sig)).decode("ascii")
    return dump_manifest(man)


def remove_signature(data: bytes) -> bytes:
    man = load_manifest(data)
    man.pop("sig", None)
    return dump_manifest(man)


def downgrade_to_v2(data: bytes) -> bytes:
    """模拟旧 v2 清单：version=2、无 coverage（sig 仍按 CBXI3 前缀签 entries）。"""
    man = load_manifest(data)
    man["version"] = 2
    man.pop("coverage", None)
    return dump_manifest(man)


def downgrade_to_hmac_v1(data: bytes) -> bytes:
    """模拟旧 HMAC v1 清单（无 sig/sig_alg/coverage）。"""
    man = load_manifest(data)
    man["version"] = 1
    man["mac_alg"] = "hmac-sha256"
    man["mac"] = "00" * 32
    man.pop("sig", None)
    man.pop("sig_alg", None)
    man.pop("coverage", None)
    return dump_manifest(man)


def make_resign(mutator):
    """构造伪造清单：改字段后用临时私钥重新签名（验证字段/覆盖审计独立于验签失败生效）。"""

    def _mutate(data: bytes) -> bytes:
        man = load_manifest(data)
        mutator(man)
        key = gen.load_or_create_private_key(KEY_REL_FOR_SIGN)
        man["sig"] = gen.sign_canonical(key, man["entries"])
        return dump_manifest(man)

    return _mutate


def make_tmp() -> Path:
    """临时测试目录（不触碰仓库真实 tools/keys 与 assets）。"""
    token = uuid.uuid4().hex[:8]
    for base in (Path(tempfile.gettempdir()), TOOLS.parent):
        d = base / ("cbx_integrity_" + token)
        try:
            os.mkdir(d)
            probe = d / "probe" / "x"
            probe.parent.mkdir()
            probe.write_text("ok")
            shutil.rmtree(d / "probe")
            return d
        except OSError:
            shutil.rmtree(d, ignore_errors=True)
    raise SystemExit("ERROR: 无法创建测试临时目录")


KEY_REL_FOR_SIGN = None  # 由 main 填充为临时 root 下的私钥路径


def main() -> int:
    global KEY_REL_FOR_SIGN
    tmp = make_tmp()
    checks = 0

    def passed(label: str) -> None:
        nonlocal checks
        checks += 1
        print("  [%02d] PASS %s" % (checks, label))

    try:
        assets = tmp / "app" / "android" / "app" / "src" / "main" / "assets"
        assets.mkdir(parents=True)
        # 源目录遗留对称密钥：应被 generate 清理，且不进入清单
        (assets / "integrity.key").write_bytes(b"legacy-source-key-" + b"s" * 8)
        man_path = tmp / MANIFEST_REL
        pub_path = tmp / PUB_REL
        key_path = tmp / KEY_REL
        KEY_REL_FOR_SIGN = key_path

        apk_a = tmp / "pass1.apk"
        build_fake_apk(tmp, apk_a)  # 第 1 轮：尚无新清单/公钥

        # ---------- 1) 首次 generate --from-apk ----------
        out = run_cli("--root", str(tmp), "generate", "--from-apk", str(apk_a), expect=0)
        assert "integrity.json 已生成" in out and "from-apk" in out, out
        assert "v3" in out and "coverage=all" in out and "%d 条目" % N in out, out
        assert "顶层分布" in out and "classes.dex=1条" in out, out
        assert str(key_path).startswith(str(tmp)), "测试私钥必须在临时目录"
        assert man_path.is_file() and pub_path.is_file() and key_path.is_file(), "generate 未产出清单/公钥/私钥"
        assert not (assets / "integrity.key").exists(), "遗留 integrity.key 未被清理"
        private_key = RSA.import_key(key_path.read_bytes())
        assert private_key.has_private() and private_key.size_in_bits() == 3072, private_key.size_in_bits()
        passed("首次 generate --from-apk：清单 + 临时目录 RSA-3072 私钥 + 公钥；清理源 assets/integrity.key")

        # ---------- 2) 清单字段/规范（v3、coverage=all、全量覆盖） ----------
        manifest = json.loads(man_path.read_text(encoding="utf-8"))
        assert manifest["version"] == 3 and manifest["alg"] == "sha256", manifest.keys()
        assert manifest["sig_alg"] == "rsassa-pkcs1v15-sha256", manifest["sig_alg"]
        assert manifest["coverage"] == "all", manifest.get("coverage")
        assert "mac" not in manifest and "mac_alg" not in manifest, manifest.keys()
        sig = base64.b64decode(manifest["sig"], validate=True)
        assert len(sig) == 384, "RSA-3072 签名应为 384 字节，实得 %d" % len(sig)
        paths = [e["path"] for e in manifest["entries"]]
        assert paths == sorted(paths, key=lambda p: p.encode("utf-8")), paths
        assert paths == EXPECTED_PATHS, (paths, EXPECTED_PATHS)
        assert set(paths) == set(FIXTURE) - EXCLUDE, paths
        for must in (
            "classes.dex",
            "classes2.dex",
            "AndroidManifest.xml",
            "resources.arsc",
            "res/layout/main.xml",
            "kotlin-tooling-metadata.json",
            "kotlin/MainKt.kotlin_metadata",
            "META-INF/androidx.core_core.version",
            "META-INF/services/com.example.Service",
            "DebugProbesKt.bin",
            "lib/arm64-v8a/libcbx_core.so",
        ):
            assert must in paths, "全量清单缺少 %s" % must
        assert not any(p in EXCLUDE for p in paths), paths
        passed("清单 v3：version=3/coverage=all/alg/sig_alg/sig(384B)；entries 恰为全部非排除条目（%d 条，含 dex/manifest/arsc/res/kotlin/META-INF 元数据）" % N)

        # ---------- 3) 公钥资产 ----------
        pub_text = pub_path.read_text(encoding="utf-8")
        assert "-----BEGIN PUBLIC KEY-----" in pub_text and "PRIVATE KEY" not in pub_text, pub_text[:80]
        pub_key = RSA.import_key(pub_text.encode("ascii"))
        assert not pub_key.has_private() and pub_key.size_in_bits() == 3072, pub_key.size_in_bits()
        assert pub_key.export_key(format="DER") == private_key.publickey().export_key(format="DER")
        for f in assets.rglob("*"):
            if f.is_file():
                assert b"PRIVATE KEY" not in f.read_bytes(), "assets 中泄漏私钥: %s" % f
        passed("assets/integrity.pub 为 SPKI PEM 公钥、与私钥匹配；assets 不含私钥")

        # ---------- 4) 可复现 ----------
        first_man = man_path.read_bytes()
        first_pub = pub_path.read_bytes()
        first_key = key_path.read_bytes()
        out = run_cli("--root", str(tmp), "generate", "--from-apk", str(apk_a), expect=0)
        assert man_path.read_bytes() == first_man, "manifest 不可复现"
        assert pub_path.read_bytes() == first_pub, "公钥资产不可复现"
        assert key_path.read_bytes() == first_key, "已有私钥被覆盖"
        passed("再次 generate --from-apk：清单/公钥字节可复现、已有私钥保持不变")

        # ---------- 4b) 私钥来源优先级：--key > CBX_INTEGRITY_KEY > 默认开发密钥 ----------
        def pub_pem_of(pem_file: Path) -> str:
            key = RSA.import_key(pem_file.read_bytes())
            return key.publickey().export_key(format="PEM").decode("ascii").strip() + "\n"

        env_key_path = tmp / "env-injected.pem"
        env_key_path.write_bytes(RSA.generate(3072).export_key(format="PEM", pkcs=8))
        out = run_cli(
            "--root", str(tmp), "generate", "--from-apk", str(apk_a), expect=0,
            env_extra={"CBX_INTEGRITY_KEY": str(env_key_path)},
        )
        assert "integrity.json 已生成" in out, out
        assert "WARNING" not in out, "显式注入密钥（CBX_INTEGRITY_KEY）不应触发开发密钥 WARNING:\n" + out
        assert pub_path.read_text(encoding="ascii") == pub_pem_of(env_key_path), \
            "generate 应使用 CBX_INTEGRITY_KEY 注入的私钥签名"
        passed("CBX_INTEGRITY_KEY 注入私钥 → 生效（不落默认开发密钥、无 WARNING）")

        cli_key_path = tmp / "cli-injected.pem"
        cli_key_path.write_bytes(RSA.generate(3072).export_key(format="PEM", pkcs=8))
        out = run_cli(
            "--root", str(tmp), "--key", str(cli_key_path), "generate", "--from-apk", str(apk_a), expect=0,
            env_extra={"CBX_INTEGRITY_KEY": str(env_key_path)},
        )
        assert pub_path.read_text(encoding="ascii") == pub_pem_of(cli_key_path), \
            "--key 应覆盖 CBX_INTEGRITY_KEY"
        passed("--key 参数优先于 CBX_INTEGRITY_KEY（同设两者时用 --key 私钥签名）")

        # 回到默认开发密钥路径：必须打印醒目 WARNING，并恢复可复现基线
        out = run_cli("--root", str(tmp), "generate", "--from-apk", str(apk_a), expect=0)
        assert "WARNING" in out, "使用默认开发密钥路径必须打印醒目 WARNING:\n" + out
        assert man_path.read_bytes() == first_man, "恢复默认密钥后清单应与首次生成一致"
        passed("默认开发密钥路径 generate → 醒目 WARNING（开发密钥仅限本地调试）且基线可复现")

        # ---------- 5) 正常二遍 APK 校验通过（P3/P16） ----------
        apk_b = tmp / "pass2.apk"
        build_fake_apk(tmp, apk_b, embed_manifest=True)
        entries_from_manifest = manifest["entries"]
        out = run_cli("--root", str(tmp), "verify", str(apk_b), expect=0)
        assert "PASS" in out and "%d 条目" % N in out and "全量覆盖" in out and "RSA 签名有效" in out, out
        # 夹具 APK 内保留遗留 assets/integrity.key：仅 WARN、被排除、不影响 PASS
        assert "WARN: APK 仍含旧 HMAC 对称密钥资产" in out, out
        passed("二遍稳定：APK B（相同条目 + 内嵌清单/公钥）→ verify PASS（%d 条目，全量覆盖，RSA 有效）" % N)

        # ---------- 6) 篡改关键条目（参数化） ----------
        for tp in TAMPER_PATHS:
            apk_bad = tmp / ("tamper-" + tp.replace("/", "_") + ".apk")
            build_fake_apk(tmp, apk_bad, embed_manifest=True, tamper=tp)
            out = run_cli("--root", str(tmp), "verify", str(apk_bad), expect=1)
            assert ("哈希/大小不符: %s" % tp) in out, out
        passed("篡改关键条目 → 均 FAIL（哈希/大小不符）：%s" % ", ".join(TAMPER_PATHS))

        # ---------- 7) 删除清单中条目 ----------
        apk_drop = tmp / "drop-classes2.apk"
        build_fake_apk(tmp, apk_drop, embed_manifest=True, drop="classes2.dex")
        out = run_cli("--root", str(tmp), "verify", str(apk_drop), expect=1)
        assert "缺失条目: classes2.dex" in out, out
        assert "哈希/大小不符" not in out, out
        passed("删除 APK 中清单条目 classes2.dex → FAIL（缺失条目: classes2.dex）")

        # ---------- 8) 未列条目 fail-closed（参数化） ----------
        for evil in ("classes3.dex", "res/layout/evil.xml", "evil.bin", "assets/evil.bin"):
            apk_evil = tmp / ("unlisted-" + evil.replace("/", "_") + ".apk")
            build_fake_apk(tmp, apk_evil, embed_manifest=True, extra={evil: b"evil-" + b"e" * 8})
            out = run_cli("--root", str(tmp), "verify", str(apk_evil), expect=1)
            assert ("未覆盖条目（fail-closed）: %s" % evil) in out, out
        passed("未列条目 fail-closed → FAIL（未覆盖条目（fail-closed））：classes3.dex / res/layout/evil.xml / evil.bin / assets/evil.bin")

        # ---------- 9) 改清单条目不重签 → FAIL（RSA 验签） ----------
        apk_forge = tmp / "forge.apk"
        build_fake_apk(tmp, apk_forge, mutate_manifest=edit_manifest_sha)
        out = run_cli("--root", str(tmp), "verify", str(apk_forge), expect=1)
        assert "清单签名校验失败" in out, out
        passed("改清单条目 sha256 不重签 → FAIL（RSA 验签失败）")

        apk_drop_entry = tmp / "drop-entry.apk"
        build_fake_apk(tmp, apk_drop_entry, mutate_manifest=drop_manifest_entry)
        out = run_cli("--root", str(tmp), "verify", str(apk_drop_entry), expect=1)
        assert "清单签名校验失败" in out, out
        passed("从清单删条目不重签 → FAIL（RSA 验签失败）")

        # ---------- 10) 签名翻转 / 缺签名 ----------
        apk_bad_sig = tmp / "bad-sig.apk"
        build_fake_apk(tmp, apk_bad_sig, mutate_manifest=flip_signature)
        out = run_cli("--root", str(tmp), "verify", str(apk_bad_sig), expect=1)
        assert "清单签名校验失败" in out, out
        passed("篡改签名（翻转 1 bit）→ FAIL（RSA 验签失败）")

        apk_no_sig = tmp / "no-sig.apk"
        build_fake_apk(tmp, apk_no_sig, mutate_manifest=remove_signature)
        out = run_cli("--root", str(tmp), "verify", str(apk_no_sig), expect=1)
        assert "清单签名校验失败" in out and "sig 字段缺失" in out, out
        passed("缺 sig 字段 → FAIL（签名缺失）")

        # ---------- 11) 版本/coverage 降级 ----------
        apk_v2 = tmp / "v2-downgrade.apk"
        build_fake_apk(tmp, apk_v2, mutate_manifest=downgrade_to_v2)
        out = run_cli("--root", str(tmp), "verify", str(apk_v2), expect=1)
        assert "清单版本/算法字段异常" in out and "version=3" in out and "coverage=all" in out, out
        passed("清单降级为 v2（version=2、无 coverage）→ FAIL（版本/算法字段异常）")

        for label, mut in (
            ("coverage 缺失", lambda m: m.pop("coverage", None)),
            ("coverage=assets-only", lambda m: m.__setitem__("coverage", "assets-only")),
        ):
            apk_cov = tmp / ("cov-" + label.replace(" ", "_").replace("=", "-") + ".apk")
            build_fake_apk(tmp, apk_cov, mutate_manifest=lambda d, f=mut: _apply_manifest_edit(d, f))
            out = run_cli("--root", str(tmp), "verify", str(apk_cov), expect=1)
            assert "清单版本/算法字段异常" in out and "coverage=all" in out, out
        passed("coverage 缺失 / 改成 assets-only → FAIL（固定字段 coverage=all 异常）")

        apk_hmac = tmp / "hmac-v1.apk"
        build_fake_apk(tmp, apk_hmac, mutate_manifest=downgrade_to_hmac_v1)
        out = run_cli("--root", str(tmp), "verify", str(apk_hmac), expect=1)
        assert "清单版本/算法字段异常" in out, out
        passed("旧 HMAC v1 清单 → FAIL（版本/算法字段异常，不兼容旧格式）")

        # ---------- 12) 公钥相关 ----------
        wrong_key = RSA.generate(3072)
        wrong_pub = tmp / "wrong-pub.pem"
        wrong_pub.write_bytes(wrong_key.publickey().export_key(format="PEM"))
        out = run_cli("--root", str(tmp), "--pub", str(wrong_pub), "verify", str(apk_b), expect=1)
        assert "清单签名校验失败" in out, out
        passed("错误公钥（--pub 指向另一 RSA-3072 公钥）→ FAIL（RSA 验签失败）")

        apk_swap_pub = tmp / "swap-pub.apk"
        build_fake_apk(tmp, apk_swap_pub, embed_manifest=True, replace={"assets/integrity.pub": wrong_pub.read_bytes()})
        out = run_cli("--root", str(tmp), "verify", str(apk_swap_pub), expect=1)
        assert "APK 内公钥与信任公钥不符" in out, out
        passed("APK 内嵌公钥被替换 → FAIL（与信任根公钥不符）")

        apk_no_pub = tmp / "no-pub.apk"
        build_fake_apk(tmp, apk_no_pub, embed_manifest=True, drop="assets/integrity.pub")
        out = run_cli("--root", str(tmp), "verify", str(apk_no_pub), expect=1)
        assert "APK 缺少公钥资产" in out, out
        passed("APK 缺 assets/integrity.pub → FAIL")

        out = run_cli("--root", str(tmp), "--pub", str(tmp / "no-such.pub"), "verify", str(apk_b), expect=2)
        assert "公钥不存在" in out, out
        passed("信任根公钥文件缺失 → ERROR（退出码 2）")

        # ---------- 13) generate 必需类别校验 ----------
        for label, kwargs, must in (
            ("缺 resources.arsc", {"drop": "resources.arsc"}, "resources.arsc"),
            ("缺 classes*.dex", {"drop": ["classes.dex", "classes2.dex"]}, "classes*.dex"),
            ("缺 AndroidManifest.xml", {"drop": "AndroidManifest.xml"}, "AndroidManifest.xml"),
            ("空 APK", {"only": set()}, "AndroidManifest.xml"),
            ("仅 assets 的 APK", {"only": {"assets/hello.txt", "assets/integrity.key"}}, "classes*.dex"),
        ):
            apk_req = tmp / ("req-" + label.replace("*", "x").replace(" ", "_") + ".apk")
            build_fake_apk(tmp, apk_req, **kwargs)
            before = man_path.read_bytes()
            out = run_cli("--root", str(tmp), "generate", "--from-apk", str(apk_req), expect=2)
            assert must in out and "必需" in out, (label, out)
            assert man_path.read_bytes() == before, "generate 失败时不得改写已有清单: %s" % label
        passed("generate 输入缺 resources.arsc / classes*.dex / AndroidManifest.xml、空 APK、仅 assets APK → 退出 2 且不写坏清单")

        # ---------- 14) 无 --from-apk / 子命令必填 ----------
        out = run_cli("--root", str(tmp), "generate", expect=2)
        assert "from-apk" in out, out
        out = run_cli("--root", str(tmp), expect=2)
        assert "usage" in out.lower() or "required" in out.lower(), out
        out = run_cli("--root", str(tmp), "generate", "--from-apk", str(tmp / "missing.apk"), expect=2)
        assert "APK 不存在" in out, out
        passed("无 --from-apk 的 generate / 无子命令 / APK 不存在 → 退出 2（v3 只能从 APK 生成）")

        # ---------- 15) 重复 ZIP 条目名 ----------
        apk_dup = tmp / "dup-zip.apk"
        build_fake_apk(tmp, apk_dup, embed_manifest=True, duplicate="classes.dex")
        out = run_cli("--root", str(tmp), "verify", str(apk_dup), expect=1)
        assert "重复 ZIP 条目名" in out and "classes.dex" in out, out
        before = man_path.read_bytes()
        out = run_cli("--root", str(tmp), "generate", "--from-apk", str(apk_dup), expect=2)
        assert "重复 ZIP 条目名" in out and "classes.dex" in out, out
        assert man_path.read_bytes() == before, "重复条目 APK 不得改写清单"
        passed("APK 含重复 ZIP 条目名（两个 classes.dex）→ verify FAIL、generate 拒绝（退出 2，不写清单）")

        # ---------- 16) 二遍漂移 → 重新 generate → 收敛 ----------
        # B'：classes.dex 与 A 不同（第 1 轮生成后源码/工具链变化），仍内嵌旧清单 M_A → verify FAIL
        apk_drift = tmp / "drift.apk"
        build_fake_apk(tmp, apk_drift, embed_manifest=True, tamper="classes.dex")
        out = run_cli("--root", str(tmp), "verify", str(apk_drift), expect=1)
        assert "哈希/大小不符: classes.dex" in out, out
        # 对 B' 重新 generate → M_B；以 B' 的条目 + M_B 构建 C → verify PASS（循环收敛）
        out = run_cli("--root", str(tmp), "generate", "--from-apk", str(apk_drift), expect=0)
        assert "%d 条目" % N in out, out
        man_b = man_path.read_bytes()
        assert man_b != first_man, "漂移后清单应变化（classes.dex 哈希不同）"
        apk_c = tmp / "converged.apk"
        build_fake_apk(tmp, apk_c, embed_manifest=True, tamper="classes.dex")
        out = run_cli("--root", str(tmp), "verify", str(apk_c), expect=0)
        assert "PASS" in out and "%d 条目" % N in out, out
        # 还原：从 A 再 generate 恢复 M_A（后续用例的基线）
        run_cli("--root", str(tmp), "generate", "--from-apk", str(apk_a), expect=0)
        assert man_path.read_bytes() == first_man, "从 A 再生成应恢复 M_A"
        passed("二遍漂移：B' 对 M_A verify FAIL（classes.dex 哈希不符）→ 对 B' 再 generate → C verify PASS（循环收敛）")

        # ---------- 17) v1 JAR 签名产物排除 ----------
        jar_sig = {
            "META-INF/MANIFEST.MF": b"Manifest-Version: 1.0\r\n\r\n",
            "META-INF/CERT.SF": b"Signature-Version: 1.0\r\n\r\n",
            "META-INF/CERT.RSA": b"\x30\x82\x00\x10fake-pkcs7",
            "META-INF/CERT.sf": b"case-insensitive",
        }
        apk_jar = tmp / "jar-sig.apk"
        build_fake_apk(tmp, apk_jar, embed_manifest=True, extra=jar_sig)
        out = run_cli("--root", str(tmp), "verify", str(apk_jar), expect=0)
        assert "PASS" in out and "%d 条目" % N in out, out
        # 同时确认非签名 META-INF 条目（services/）仍受覆盖保护：删除它 → 缺失条目
        apk_meta_drop = tmp / "meta-service-drop.apk"
        build_fake_apk(tmp, apk_meta_drop, embed_manifest=True, drop="META-INF/services/com.example.Service")
        out = run_cli("--root", str(tmp), "verify", str(apk_meta_drop), expect=1)
        assert "缺失条目: META-INF/services/com.example.Service" in out, out
        passed("v1 JAR 签名产物（MANIFEST.MF/*.SF/*.RSA，大小写不敏感）→ 被排除、不算未覆盖、verify 仍 PASS；非签名 META-INF/services/* 仍入清单")

        # ---------- 18) 清单重复 path / 非法 sha / 非法 size（合法重签后仍被字段审计拒绝） ----------
        def dup_path(man):
            man["entries"].append(dict(man["entries"][0]))

        apk_dup_path = tmp / "dup-path.apk"
        build_fake_apk(tmp, apk_dup_path, mutate_manifest=make_resign(dup_path))
        out = run_cli("--root", str(tmp), "verify", str(apk_dup_path), expect=1)
        assert "清单条目 path 重复: %s" % EXPECTED_PATHS[0] in out, out
        assert "清单签名校验失败" not in out, out
        passed("清单 entries 重复 path（合法重签）→ FAIL（清单条目 path 重复）")

        for label, mut, must in (
            ("非法 sha", lambda m: m["entries"][0].__setitem__("sha256", "zz" * 32), "sha256 必须为 64 位十六进制"),
            ("sha 长度 63", lambda m: m["entries"][0].__setitem__("sha256", "0" * 63), "sha256 必须为 64 位十六进制"),
            ("size 为 bool", lambda m: m["entries"][0].__setitem__("size", True), "size 必须为非负整数"),
            ("size 为负", lambda m: m["entries"][0].__setitem__("size", -1), "size 必须为非负整数"),
            ("path 为空", lambda m: m["entries"][0].__setitem__("path", ""), "path 非空文件路径"),
        ):
            apk_badfield = tmp / ("badfield-" + label.replace(" ", "_") + ".apk")
            build_fake_apk(tmp, apk_badfield, mutate_manifest=make_resign(mut))
            out = run_cli("--root", str(tmp), "verify", str(apk_badfield), expect=1)
            assert "清单条目字段异常" in out and must in out, (label, out)
        passed("清单非法字段（sha 非 64 hex / size 为 bool 或负数 / path 为空；合法重签）→ FAIL（清单条目字段异常）")

        # 非对象条目（不重签，验证不会崩溃）：字段异常 + 验签失败
        def add_non_object(data: bytes) -> bytes:
            man = load_manifest(data)
            man["entries"].append("not-an-object")
            return dump_manifest(man)

        apk_nonobj = tmp / "non-object-entry.apk"
        build_fake_apk(tmp, apk_nonobj, mutate_manifest=add_non_object)
        out = run_cli("--root", str(tmp), "verify", str(apk_nonobj), expect=1)
        assert "清单条目不是对象" in out and "清单签名校验失败" in out, out
        passed("清单非对象条目（未重签）→ FAIL 且不崩溃（字段异常 + 验签失败）")

        # ---------- 19) 未列/清单排除项一致性 ----------
        # 清单列出被排除条目（如 assets/integrity.key）→ FAIL（即使重签合法）
        def list_legacy_key(man):
            man["entries"].append({"path": "assets/integrity.key", "sha256": "0" * 64, "size": 1})

        apk_list_excluded = tmp / "list-excluded.apk"
        build_fake_apk(tmp, apk_list_excluded, mutate_manifest=make_resign(list_legacy_key))
        out = run_cli("--root", str(tmp), "verify", str(apk_list_excluded), expect=1)
        assert "清单列出了排除条目（不得入清单）: assets/integrity.key" in out, out
        passed("清单列出排除条目 assets/integrity.key（合法重签）→ FAIL（不得入清单）")

        # 篡改遗留 integrity.key 不影响 verify（排除项不参与哈希）
        apk_legacy_tamper = tmp / "legacy-tamper.apk"
        build_fake_apk(tmp, apk_legacy_tamper, embed_manifest=True, replace={"assets/integrity.key": b"changed"})
        out = run_cli("--root", str(tmp), "verify", str(apk_legacy_tamper), expect=0)
        assert "PASS" in out, out
        assert "WARN: APK 仍含旧 HMAC 对称密钥资产" in out, out
        passed("APK 内遗留 assets/integrity.key 被排除（篡改不影响 verify，仅 WARN）")

        # ---------- 20) 最终基线复核 ----------
        out = run_cli("--root", str(tmp), "verify", str(apk_b), expect=0)
        assert "PASS" in out and "%d 条目" % N in out, out
        passed("最终基线复核：APK B verify PASS（%d 条目）" % N)

        print("gen-integrity v3 闭环测试 %d/%d 通过" % (checks, checks))
        return 0
    finally:
        shutil.rmtree(tmp, ignore_errors=True)


def _apply_manifest_edit(data: bytes, mutator) -> bytes:
    """对清单 JSON 应用简单字段修改（不重签），用于 coverage 字段负向用例。"""
    man = load_manifest(data)
    mutator(man)
    return dump_manifest(man)


if __name__ == "__main__":
    sys.exit(main())
