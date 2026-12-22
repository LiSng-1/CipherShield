#!/usr/bin/env python3
"""合并 i18n 提取分片（app/lib/l10n/parts/*.{zh,en}.arb）进主 arb。

背景：多个提取子代理并发写各自的 parts 分片（避免并发写主 arb 冲突），
由本脚本在全部分片就绪后一次性合并，再跑 `flutter gen-l10n`。

用法（仓库根目录）：
  python tools/merge-l10n-parts.py            # 合并 + 校验 + 报告
  python tools/merge-l10n-parts.py --check    # 只校验（不写）：分片格式/中英 key 一致性

行为：
  - 遍历 parts/ 下 *.zh.arb 与 *.en.arb（独立 JSON，schema 同主 arb）
  - 非 @@locale 条目并入 app_zh.arb / app_en.arb；**已存在的 key 跳过并报告**
    （不覆盖主 arb；同名 key 冲突说明分片间撞名，需人工裁决）
  - 合并后校验：主 arb 中英 key 集合完全一致（@@/@ 前缀条目按语言侧对等）
  - 分片文件保留（不删除），供追溯；确认无误后可手动清理 parts/
退出码：0 成功；1 校验失败（key 不一致 / 分片缺 en / JSON 非法）
"""
import json
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
L10N = ROOT / "app" / "lib" / "l10n"
PARTS = L10N / "parts"
CHECK_ONLY = "--check" in sys.argv[1:]


def load(path: Path) -> dict:
    try:
        return json.loads(path.read_text(encoding="utf-8"))
    except json.JSONDecodeError as ex:
        print(f"FAIL: JSON 非法 {path.name}: {ex}", file=sys.stderr)
        sys.exit(1)


def user_keys(d: dict) -> set:
    return {k for k in d if not k.startswith("@")}


def main() -> int:
    if not PARTS.is_dir():
        print(f"FAIL: 分片目录不存在 {PARTS}", file=sys.stderr)
        return 1

    zh_parts = sorted(PARTS.glob("*.zh.arb"))
    en_parts = sorted(PARTS.glob("*.en.arb"))
    if not zh_parts:
        print("FAIL: 未找到任何 *.zh.arb 分片", file=sys.stderr)
        return 1

    # 中英分片文件名对等（<name>.zh.arb ↔ <name>.en.arb）
    zh_names = {p.name[: -len(".zh.arb")] for p in zh_parts}
    en_names = {p.name[: -len(".en.arb")] for p in en_parts}
    if zh_names != en_names:
        print(f"FAIL: 分片文件不对等 only_zh={sorted(zh_names - en_names)} "
              f"only_en={sorted(en_names - zh_names)}", file=sys.stderr)
        return 1

    errors = []
    for p in zh_parts + en_parts:
        d = load(p)
        expect = "zh" if p.name.endswith(".zh.arb") else "en"
        if d.get("@@locale") != expect:
            errors.append(f"{p.name}: @@locale 应为 {expect}，实际 {d.get('@@locale')!r}")
        # 每个用户 key 必须有 @key description
        for k in user_keys(d):
            meta = d.get(f"@{k}")
            if not (isinstance(meta, dict) and meta.get("description")):
                errors.append(f"{p.name}: key {k} 缺 @description")
        # 中英 key 集合一致（分片内）
    for name in sorted(zh_names):
        z = load(PARTS / f"{name}.zh.arb")
        e = load(PARTS / f"{name}.en.arb")
        zk, ek = user_keys(z), user_keys(e)
        if zk != ek:
            errors.append(f"分片 {name}: key 不一致 only_zh={sorted(zk - ek)} "
                          f"only_en={sorted(ek - zk)}")

    if errors:
        print("FAIL: 分片校验未通过：", file=sys.stderr)
        for e in errors:
            print(f"  - {e}", file=sys.stderr)
        return 1

    total_zh = sum(len(user_keys(load(p))) for p in zh_parts)
    print(f"分片校验通过：{len(zh_names)} 片，共 {total_zh} 个用户 key")

    if CHECK_ONLY:
        return 0

    # 合并进主 arb（已存在 key 跳过并报告）
    for loc, parts in (("zh", zh_parts), ("en", en_parts)):
        main_path = L10N / f"app_{loc}.arb"
        data = load(main_path)
        merged = 0
        for p in parts:
            for k, v in load(p).items():
                if k == "@@locale":
                    continue
                if k in data:
                    print(f"  DUP[{loc}] {k}（来自 {p.name}，跳过，不覆盖主 arb）")
                    continue
                data[k] = v
                merged += 1
        if not CHECK_ONLY:
            main_path.write_text(
                json.dumps(data, ensure_ascii=False, indent=2) + "\n",
                encoding="utf-8",
            )
        print(f"app_{loc}.arb: 合并 {merged} 条")

    # 主 arb 中英 key 集合一致性终检
    zh = user_keys(load(L10N / "app_zh.arb"))
    en = user_keys(load(L10N / "app_en.arb"))
    if zh != en:
        print(f"FAIL: 主 arb key 不一致 only_zh={sorted(zh - en)} "
              f"only_en={sorted(en - zh)}", file=sys.stderr)
        return 1
    print(f"主 arb 一致：共 {len(zh)} 个 key。下一步：cd app && flutter gen-l10n")
    return 0


if __name__ == "__main__":
    sys.exit(main())
