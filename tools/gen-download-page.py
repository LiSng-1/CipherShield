#!/usr/bin/env python3
"""生成 CipherShield 静态下载页（M6）。仅使用标准库；页面零外部资源。"""
import argparse
import html
from pathlib import Path

TEMPLATE = """<!doctype html>
<html lang="zh-CN">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>密盾 CipherShield · 下载</title>
<style>
  :root {{ color-scheme: light dark; --primary:#3F5BD9; --bg:#F4F6FB; --fg:#111827; --muted:#6b7280; }}
  * {{ box-sizing: border-box; }}
  body {{ margin:0; font:16px/1.6 -apple-system,"PingFang SC","Microsoft YaHei",system-ui,sans-serif;
         background:var(--bg); color:var(--fg); display:grid; place-items:center; min-height:100vh; padding:24px; }}
  main {{ max-width:560px; width:100%; background:#fff; border-radius:24px; padding:40px 32px;
          box-shadow:0 16px 48px rgba(17,24,39,.08); }}
  .icon {{ width:72px; height:72px; border-radius:22px; display:grid; place-items:center;
           background:linear-gradient(135deg,#5B76F0,#3F5BD9); color:#fff; font-size:36px; }}
  h1 {{ margin:20px 0 4px; font-size:28px; letter-spacing:.02em; }}
  .sub {{ color:var(--muted); margin:0 0 28px; }}
  a.btn {{ display:block; text-align:center; background:var(--primary); color:#fff; text-decoration:none;
           padding:16px; border-radius:16px; font-weight:700; }}
  .meta {{ margin-top:20px; padding:16px; background:#F8FAFF; border-radius:16px; font-size:13px; color:#374151;
           word-break:break-all; font-family:ui-monospace,Consolas,monospace; }}
  .notes {{ margin-top:20px; font-size:13px; color:var(--muted); }}
  @media (prefers-color-scheme: dark) {{
    :root {{ --bg:#0f1423; --fg:#f3f4f6; }}
    main {{ background:#171d30; }}
    .meta {{ background:#101629; color:#cbd5e1; }}
  }}
</style>
</head>
<body>
<main>
  <div class="icon">🛡</div>
  <h1>密盾 CipherShield</h1>
  <p class="sub">本地加密保险箱 · Android · 零网络权限</p>
  <a class="btn" href="../ciphershield-latest.apk" download>下载最新 APK</a>
  <div class="meta">
    版本 {version}<br>
    SHA-256 {sha256}
  </div>
  <p class="notes">
    安装前请核对 SHA-256。数据仅保存在设备本地，应用不申请网络权限。<br>
    旧 CipherBox 备份请先在 PC 端用 tools/unpack-cbk.py 解密后导入。
  </p>
</main>
</body>
</html>
"""


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--version", required=True)
    ap.add_argument("--sha256", required=True)
    ap.add_argument("--out", required=True)
    args = ap.parse_args()
    out = Path(args.out)
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_text(
        TEMPLATE.format(version=html.escape(args.version), sha256=html.escape(args.sha256)),
        encoding="utf-8",
    )
    print(f"wrote {out}")


if __name__ == "__main__":
    main()
