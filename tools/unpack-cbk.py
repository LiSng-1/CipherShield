#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
unpack-cbk.py — 密匣 CipherBox .cbk 备份包拆包工具（CBBK v2 / 兼容 v1）

用法:
    python unpack-cbk.py <backup.cbk>                      # 只列文件表（不写盘）
    python unpack-cbk.py <backup.cbk> <输出目录>            # 拆包（提取密文文件）
    python unpack-cbk.py <backup.cbk> <输出目录> --verify   # 拆包 + 完整性校验

格式（小端序）:
    头 10B : "CBBK" + version(u16) + fileCount(u32)
    每项   : pathLen(u16) + dataLen(u64) + path(UTF-8) + data(dataLen 字节)
    v2 尾  : "CBBK" + version(u16) + fileCount(u32) + dataBytes(u64)  ← 仅 v2 有；用于识别截断

⚠️ 拆出来的都是【密文】（.cobj 加密对象 / index.enc / vault.meta 等），
   不能直接查看内容；看明文请在 App 内「恢复备份」，或另行做离线解密。
"""
import os
import struct
import sys

MAGIC = b"CBBK"
FOOTER_SIZE = 18
# 合法的库内相对路径前缀（防路径穿越 / 防写盘到容器外）
def safe_rel_path(p: str) -> str:
    p = p.replace("\\", "/").lstrip("/")
    parts = [x for x in p.split("/") if x not in ("", ".")]
    if any(x == ".." for x in parts):
        raise ValueError("非法路径（含 ..）: %r" % p)
    return "/".join(parts)

def human(n):
    for u in ("B", "KB", "MB", "GB"):
        if n < 1024 or u == "GB":
            return "%.1f %s" % (n, u) if u != "B" else "%d B" % n
        n /= 1024.0

def read_header(f):
    h = f.read(10)
    if len(h) < 10 or h[:4] != MAGIC:
        raise ValueError("不是 CBBK 备份包（魔数不符）")
    ver, count = struct.unpack("<HI", h[4:10])
    if ver not in (1, 2):
        raise ValueError("不支持的备份版本: %d" % ver)
    return ver, count

def main():
    if len(sys.argv) < 2:
        print(__doc__)
        sys.exit(1)
    src = sys.argv[1]
    outdir = sys.argv[2] if len(sys.argv) > 2 and not sys.argv[2].startswith("--") else None
    do_verify = "--verify" in sys.argv

    total = os.path.getsize(src)
    with open(src, "rb") as f:
        ver, count = read_header(f)
        print("备份包: %s  (%.1f MB)" % (src, total / 1048576))
        print("格式:   CBBK v%d,  声明文件数 %d" % (ver, count))
        print("-" * 74)

        exported = 0
        data_bytes = 0
        truncated = False
        for i in range(count):
            hdr = f.read(10)
            if len(hdr) < 10:
                print("!! 第 %d 项: 头部读不到 → 备份在此处被截断" % (i + 1))
                truncated = True
                break
            plen, dlen = struct.unpack("<HQ", hdr)
            path = f.read(plen).decode("utf-8", "strict")
            safe = safe_rel_path(path)
            pos = f.tell()
            if pos + dlen > total:
                print("!! 第 %d 项 %s: 数据越界（声明 %d B，剩余仅 %d B）→ 备份截断"
                      % (i + 1, path, dlen, max(0, total - pos)))
                truncated = True
                break
            if outdir:
                dst = os.path.join(outdir, *safe.split("/"))
                os.makedirs(os.path.dirname(dst), exist_ok=True)
                with open(dst, "wb") as o:
                    left = dlen
                    while left > 0:
                        chunk = f.read(min(1 << 20, left))
                        if not chunk:
                            break
                        o.write(chunk)
                        left -= len(chunk)
                exported += 1
            else:
                print("[%3d] %-58s %10s" % (i + 1, path, human(dlen)))
            f.seek(pos + dlen)
            data_bytes += dlen

        # 尾部结束标记（仅 v2）
        if ver == 2 and not truncated:
            foot = f.read(FOOTER_SIZE)
            if len(foot) < FOOTER_SIZE:
                print("!! 尾部结束标记缺失 → 备份截断")
                truncated = True
            else:
                fmagic = foot[:4]
                fver, fcount, fbytes = struct.unpack("<HIQ", foot[4:18])
                if fmagic != MAGIC or fver != 2:
                    print("!! 尾部标记损坏 → 备份不可信")
                    truncated = True
                elif fcount != count or fbytes != data_bytes:
                    print("!! 尾部对账失败: 标记 count=%d bytes=%d ≠ 实际 count=%d bytes=%d"
                          % (fcount, fbytes, count, data_bytes))
                    truncated = True
                else:
                    print("-" * 74)
                    print("✓ 完整性校验通过（v2 尾部标记与头部/实际数据对账一致）")
        elif ver == 1:
            print("(v1 备份无尾部标记，无法用标记校验截断)")

        print("-" * 74)
        print("数据合计: %s（%d 字节），有效项 %d/%d"
              % (human(data_bytes), data_bytes, exported if outdir else count - (1 if truncated else 0), count))
        if outdir:
            print("已拆包到: %s（%d 个文件）" % (os.path.abspath(outdir), exported))
            print("注意: 拆出的均为密文（.cobj/.enc/.meta 等），明文需在 App 恢复或离线解密。")
        if truncated:
            sys.exit(2)

if __name__ == "__main__":
    main()
