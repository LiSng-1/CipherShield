#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""离线生成 CipherShield 常见弱口令骨架黑名单（纯标准库、不联网）。

设计依据：docs/plans/02-主密码准入-设计评审.md §2.3。
- 原始数据固定 vendored 在 tools/password_data/；
- 本脚本只读本地文件，校验 SHA-256 / 行数 / 许可证哈希；
- 按 weak-skeleton-v1 归一化、去重、过滤长度 <3、按 ASCII 码点排序；
- 输出 app/lib/security/password_blacklist.g.dart（排序 const List + 头部说明）。

用法（仓库根目录，任意 Python 3.8+）：
    python tools/gen_password_blacklist.py            # 重新生成
    python tools/gen_password_blacklist.py --check    # 只校验，不写盘；不一致非零退出
"""

from __future__ import annotations

import argparse
import hashlib
import sys
from pathlib import Path

# ---------------------------------------------------------------------------
# 固定来源与哈希（与设计评审 §2.3.1 一致；改源必须同步评审与 README）
# ---------------------------------------------------------------------------
SOURCE_COMMIT = "c205c36a445bff37f8e58a9ec829105cd4975c58"
SOURCE_URL = (
    "https://raw.githubusercontent.com/danielmiessler/SecLists/"
    f"{SOURCE_COMMIT}/Passwords/Common-Credentials/"
    "xato-net-10-million-passwords-10000.txt"
)
LICENSE_URL = (
    f"https://raw.githubusercontent.com/danielmiessler/SecLists/{SOURCE_COMMIT}/LICENSE"
)
SOURCE_SHA256 = "c63d5e4ccc31344d662583cc39ca4bd5bd20517ff1d24501f0c4e0c22d9b722a"
LICENSE_SHA256 = "3dbdc93d5f8829de0941744841730a09c106d0732e5ae0e98ca1d77be7ded66c"
SOURCE_LINE_COUNT = 9999

NORMALIZER_VERSION = "weak-skeleton-v1"

# 期望的生成物统计（若实现偏差导致不符，先核查映射，不要直接改这里的期望）
EXPECTED_SKELETON_COUNT = 9832
EXPECTED_TOTAL_CHARS = 65411
EXPECTED_MAX_LENGTH = 16
EXPECTED_FIRST = "0000"
EXPECTED_LAST = "yyyyyyyy"

REPO_ROOT = Path(__file__).resolve().parent.parent
DATA_DIR = REPO_ROOT / "tools" / "password_data"
SOURCE_FILE = DATA_DIR / "xato-net-10-million-passwords-10000.txt"
LICENSE_FILE = DATA_DIR / "LICENSE.SecLists"
OUTPUT_FILE = REPO_ROOT / "app" / "lib" / "security" / "password_blacklist.g.dart"

# ---------------------------------------------------------------------------
# weak-skeleton-v1：与 app/lib/security/password_policy.dart 的 _weakSkeleton 一致
# ---------------------------------------------------------------------------
_LEET_TO_DIGIT = {
    "@": "4",
    "$": "5",
    "!": "1",
    "|": "1",
}
_LETTER_TO_DIGIT = {
    "a": "4",
    "b": "8",
    "e": "3",
    "g": "9",
    "i": "1",
    "l": "1",
    "o": "0",
    "s": "5",
    "t": "7",
    "z": "2",
}


def fold_width(text: str) -> str:
    """全角 ASCII（U+FF01–U+FF5E）折叠为半角；U+3000 折叠为空格。其余不动。"""
    out = []
    for ch in text:
        cp = ord(ch)
        if 0xFF01 <= cp <= 0xFF5E:
            out.append(chr(cp - 0xFEE0))
        elif cp == 0x3000:
            out.append(" ")
        else:
            out.append(ch)
    return "".join(out)


def _is_dropped_symbol(cp: int) -> bool:
    """分隔符/标点/空白（丢弃，不进骨架）。"""
    return (
        cp <= 0x20
        or cp == 0x7F
        or 0x21 <= cp <= 0x2F
        or 0x3A <= cp <= 0x40
        or 0x5B <= cp <= 0x60
        or 0x7B <= cp <= 0x7E
        or 0x2000 <= cp <= 0x206F
        or 0x3000 <= cp <= 0x303F
    )


def weak_skeleton(password: str) -> tuple[str, list[bool]]:
    """返回 (弱口令骨架, 等长 strippable 标记)。

    仅用于黑名单匹配；绝不作为实际密码、Argon2 输入或持久化内容。
    """
    folded = fold_width(password).lower()
    skeleton: list[str] = []
    strippable: list[bool] = []
    for ch in folded:
        cp = ord(ch)
        if ch in _LEET_TO_DIGIT:
            skeleton.append(_LEET_TO_DIGIT[ch])
            strippable.append(True)
        elif ch in _LETTER_TO_DIGIT:
            skeleton.append(_LETTER_TO_DIGIT[ch])
            strippable.append(False)
        elif 0x30 <= cp <= 0x39:
            skeleton.append(ch)
            strippable.append(True)
        elif _is_dropped_symbol(cp):
            continue
        else:
            skeleton.append(ch)
            strippable.append(False)
    return "".join(skeleton), strippable


def build_skeletons(raw_text: str) -> list[str]:
    """原始行 → 归一化骨架：去重、过滤长度 <3、按 ASCII 码点排序。"""
    unique: set[str] = set()
    for line in raw_text.splitlines():
        if not line:
            continue
        sk, _ = weak_skeleton(line)
        if len(sk) >= 3:
            unique.add(sk)
    return sorted(unique)


# ---------------------------------------------------------------------------
# 生成 Dart 源码
# ---------------------------------------------------------------------------
def render_dart(skeletons: list[str]) -> str:
    total_chars = sum(len(s) for s in skeletons)
    content_digest = hashlib.sha256("\n".join(skeletons).encode("ascii")).hexdigest()
    lines: list[str] = []
    lines += [
        "// GENERATED FILE - DO NOT EDIT.",
        "// 由 tools/gen_password_blacklist.py 从 vendored 原始数据离线生成；请勿手改。",
        "//",
        "// 来源: danielmiessler/SecLists",
        "//   Passwords/Common-Credentials/xato-net-10-million-passwords-10000.txt",
        f"//   固定 commit: {SOURCE_COMMIT}",
        f"//   源文件 URL: {SOURCE_URL}",
        f"//   源文件 SHA-256: {SOURCE_SHA256}",
        f"//   源文件: {SOURCE_LINE_COUNT} 条非空行（76,497 B）",
        f"// 许可: MIT（SecLists 仓库 LICENSE，Copyright (c) 2018 Daniel Miessler）",
        f"//   许可证 SHA-256: {LICENSE_SHA256}",
        "//   许可证原文: tools/password_data/LICENSE.SecLists",
        "//   第三方许可声明: app/lib/security/third_party_notices.dart",
        f"// 归一化: {NORMALIZER_VERSION}（全角折叠/小写/有限 leet/去分隔符/字母→数字骨架）",
        "//   算法与条目说明: tools/password_data/README.md",
        f"// 条目: {len(skeletons)} 条（去重、过滤骨架长度 <3、按 ASCII 码点升序）",
        f"// 字符统计: 总字符 {total_chars}，最长 {max(len(s) for s in skeletons)}，"
        f"首条 {skeletons[0]!r}，末条 {skeletons[-1]!r}",
        f"// 条目内容 SHA-256（以 \\n 连接）: {content_digest}",
        "// 重新生成: python tools/gen_password_blacklist.py",
        "// 校验:     python tools/gen_password_blacklist.py --check",
        "//",
        "// 仅用于本地弱口令判定（精确 + 弱核心首尾剥离），不会上传/联网/展示；",
        "// 不能覆盖长尾泄露、定向字典、其他语言或新泄露，通过策略不等于不可猜。",
        "",
        "/// 排序后的 ASCII 弱口令骨架（const，随源码编译，首次使用即就绪）。",
        "///",
        "/// 运行时由 password_policy.dart 以同步二分查找；不保存原始明文弱口令。",
        "const List<String> kCommonPasswordSkeletons = <String>[",
    ]
    for s in skeletons:
        lines.append(f"  '{s}',")
    lines += ["];", ""]
    return "\n".join(lines)


def _sha256_file(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def _fail(message: str) -> "None":
    print(f"ERROR: {message}", file=sys.stderr)
    raise SystemExit(1)


def load_and_validate() -> list[str]:
    for path, expected, label in (
        (SOURCE_FILE, SOURCE_SHA256, "弱口令源文件"),
        (LICENSE_FILE, LICENSE_SHA256, "SecLists LICENSE"),
    ):
        if not path.is_file():
            _fail(f"缺少 {label}: {path}（应 vendored 在 tools/password_data/）")
        actual = _sha256_file(path)
        if actual != expected:
            _fail(f"{label} SHA-256 不符: {actual} != {expected}")

    raw_bytes = SOURCE_FILE.read_bytes()
    try:
        raw_text = raw_bytes.decode("ascii")
    except UnicodeDecodeError as exc:
        _fail(f"弱口令源文件应全为 ASCII: {exc}")
    non_empty = [ln for ln in raw_text.splitlines() if ln]
    if len(non_empty) != SOURCE_LINE_COUNT:
        _fail(f"源文件非空行数不符: {len(non_empty)} != {SOURCE_LINE_COUNT}")

    skeletons = build_skeletons(raw_text)
    if len(skeletons) != len(set(skeletons)):
        _fail("生成结果存在重复骨架")
    if skeletons != sorted(skeletons):
        _fail("生成结果未按 ASCII 码点排序")
    if any(not s.isascii() for s in skeletons):
        _fail("生成结果应为纯 ASCII 骨架")
    if len(skeletons) != EXPECTED_SKELETON_COUNT:
        _fail(f"骨架条目数不符: {len(skeletons)} != {EXPECTED_SKELETON_COUNT}")
    total_chars = sum(len(s) for s in skeletons)
    if total_chars != EXPECTED_TOTAL_CHARS:
        _fail(f"骨架总字符数不符: {total_chars} != {EXPECTED_TOTAL_CHARS}")
    if max(len(s) for s in skeletons) != EXPECTED_MAX_LENGTH:
        _fail(f"最长骨架长度不符: {max(len(s) for s in skeletons)} != {EXPECTED_MAX_LENGTH}")
    if skeletons[0] != EXPECTED_FIRST or skeletons[-1] != EXPECTED_LAST:
        _fail(f"首末骨架不符: {skeletons[0]!r} / {skeletons[-1]!r}")
    return skeletons


def summarize(skeletons: list[str]) -> str:
    content_digest = hashlib.sha256("\n".join(skeletons).encode("ascii")).hexdigest()
    return (
        f"source_sha256={SOURCE_SHA256}\n"
        f"license_sha256={LICENSE_SHA256}\n"
        f"source_lines={SOURCE_LINE_COUNT}\n"
        f"normalizer={NORMALIZER_VERSION}\n"
        f"entries={len(skeletons)}\n"
        f"total_chars={sum(len(s) for s in skeletons)}\n"
        f"max_len={max(len(s) for s in skeletons)}\n"
        f"first={skeletons[0]!r} last={skeletons[-1]!r}\n"
        f"content_sha256={content_digest}"
    )


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        description="离线生成/校验 CipherShield 常见弱口令骨架黑名单（不联网）。"
    )
    parser.add_argument(
        "--check",
        action="store_true",
        help="只重算并与现有生成文件逐字节比较；不写盘，不一致非零退出。",
    )
    args = parser.parse_args(argv)

    skeletons = load_and_validate()
    rendered = render_dart(skeletons).encode("utf-8")
    rendered_sha256 = hashlib.sha256(rendered).hexdigest()

    if args.check:
        if not OUTPUT_FILE.is_file():
            _fail(f"缺少生成文件: {OUTPUT_FILE}（先运行 python tools/gen_password_blacklist.py）")
        existing = OUTPUT_FILE.read_bytes()
        if existing != rendered:
            _fail(
                "password_blacklist.g.dart 与 vendored 源/生成器不一致；"
                "请运行 python tools/gen_password_blacklist.py 重新生成并审阅 diff。"
            )
        print("OK: password_blacklist.g.dart 与 vendored 源及生成器逐字节一致")
        print(summarize(skeletons))
        print(f"generated_sha256={rendered_sha256}")
        print(f"output_bytes={len(rendered)}")
        return 0

    OUTPUT_FILE.parent.mkdir(parents=True, exist_ok=True)
    OUTPUT_FILE.write_bytes(rendered)
    print(f"已生成 {OUTPUT_FILE.relative_to(REPO_ROOT)}（{len(rendered)} B）")
    print(summarize(skeletons))
    print(f"generated_sha256={rendered_sha256}")
    min_len = min(len(s) for s in skeletons)
    print(f"min_len={min_len}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
