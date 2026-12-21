/// 第三方许可声明（合规，Step 2）。
///
/// 内嵌 SecLists 的 MIT 许可全文，通过 Flutter [LicenseRegistry] 注册；由
/// `app.dart` 的 `initState` 调用一次（[registerThirdPartyNotices] 幂等）。
/// 用户可在「设置 → 关于 → 开源许可」查看（[showLicensePage]）。
///
/// 对应 vendored 数据与来源：`tools/password_data/`、`tools/password_data/README.md`、
/// 生成物 `app/lib/security/password_blacklist.g.dart`。
library;

import 'package:flutter/foundation.dart'
    show LicenseEntryWithLineBreaks, LicenseRegistry;

/// SecLists 仓库 LICENSE 原文（MIT；Copyright (c) 2018 Daniel Miessler；
/// 1,072 B，SHA-256 `3dbdc93d5f8829de0941744841730a09c106d0732e5ae0e98ca1d77be7ded66c`）。
/// 逐字复制自 `tools/password_data/LICENSE.SecLists`，请勿改写正文。
const String kSecListsMitLicense = '''MIT License

Copyright (c) 2018 Daniel Miessler

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.''';

/// 许可列表中展示的完整条目：来源与固定快照说明 + MIT 全文。
const String kSecListsNoticeText = '''SecLists — danielmiessler/SecLists
来源：https://github.com/danielmiessler/SecLists
固定 commit：c205c36a445bff37f8e58a9ec829105cd4975c58
文件：Passwords/Common-Credentials/xato-net-10-million-passwords-10000.txt
SHA-256：c63d5e4ccc31344d662583cc39ca4bd5bd20517ff1d24501f0c4e0c22d9b722a

CipherShield 使用该公开常见口令清单（xato 10M 数据集前 10,000 条）离线生成
“弱口令骨架”黑名单，用于新建/修改主密码时的本地弱口令判定；不联网、不上传、
不展示明文条目。通过策略不等于口令不可猜，黑名单不能覆盖长尾泄露、定向字典、
其他语言或未来新泄露。

$kSecListsMitLicense''';

bool _registered = false;

/// 向 Flutter [LicenseRegistry] 注册 SecLists 许可；幂等，可重复调用。
///
/// 仅注册固定文案，不包含任何生成的口令或弱口令条目。
void registerThirdPartyNotices() {
  if (_registered) return;
  _registered = true;
  LicenseRegistry.addLicense(() async* {
    yield const LicenseEntryWithLineBreaks(<String>[
      'SecLists',
    ], kSecListsNoticeText);
  });
}
