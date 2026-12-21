import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// 回归：本机回环明文 HTTP（加密视频/缩略图经 Rust loopback 流式播放）不能被
/// `usesCleartextTraffic="false"` 误杀，同时其他域名/IP 仍禁止明文。
///
/// 这里对 Android 资源做静态校验（无需构建 APK）：
/// - `AndroidManifest.xml` 的 `<application>` 仍保留 `usesCleartextTraffic="false"`，
///   并引用 `@xml/network_security_config`；
/// - `network_security_config.xml` 的 `base-config` 禁止明文，只有本机回环
///   `127.0.0.1` / `localhost` 的 domain-config 允许明文（不做全局放开）。
void main() {
  test('AndroidManifest 引用 networkSecurityConfig 且仍禁止全局明文', () {
    final File manifest = File('android/app/src/main/AndroidManifest.xml');
    expect(manifest.existsSync(), isTrue, reason: 'manifest 路径应相对 app/ 包目录');
    final String text = manifest.readAsStringSync();
    // 只取 <application ...> 开始标签（属性可能跨多行），避免误读其他组件。
    final RegExpMatch? appTag = RegExp(
      r'<application\b[^>]*>',
      multiLine: true,
    ).firstMatch(text);
    expect(appTag, isNotNull, reason: 'manifest 应包含 application 节点');
    final String tag = appTag!.group(0)!;
    expect(tag, contains('android:usesCleartextTraffic="false"'));
    expect(
      tag,
      contains('android:networkSecurityConfig="@xml/network_security_config"'),
    );
    // 不要用 tools:replace / 其他节点覆盖回环策略。
    expect(
      text,
      isNot(contains('android:usesCleartextTraffic="true"')),
      reason: '不允许全局放开明文流量',
    );
  });

  test('网络安全配置只对本机回环放行明文，base-config 保持禁止', () {
    final File config = File(
      'android/app/src/main/res/xml/network_security_config.xml',
    );
    expect(config.existsSync(), isTrue);
    final String xml = config.readAsStringSync();

    // base-config：禁止明文。
    final RegExp base = RegExp(r'<base-config\b[^>]*>');
    final RegExpMatch? baseMatch = base.firstMatch(xml);
    expect(baseMatch, isNotNull);
    expect(
      baseMatch!.group(0),
      contains('cleartextTrafficPermitted="false"'),
      reason: 'base-config 必须保持 cleartextTrafficPermitted="false"',
    );

    // 仅允许 127.0.0.1 / localhost 的回环 domain-config。
    final Iterable<RegExpMatch> domainConfigs = RegExp(
      r'<domain-config\b[^>]*>([\s\S]*?)</domain-config>',
    ).allMatches(xml);
    final List<RegExpMatch> permitted = domainConfigs
        .where(
          (RegExpMatch m) => m
              .group(0)!
              .contains('cleartextTrafficPermitted="true"'),
        )
        .toList();
    expect(permitted.length, 1, reason: '应只有一个放行明文的 domain-config');
    final String block = permitted.single.group(0)!;
    final List<String> domains = RegExp(r'<domain\b[^>]*>([^<]+)</domain>')
        .allMatches(block)
        .map((RegExpMatch m) => m.group(1)!.trim())
        .toList();
    expect(
      domains.toSet(),
      <String>{'127.0.0.1', 'localhost'},
      reason: '只放行本机回环地址，不能包含任何外部域名/IP',
    );
    // 不允许 includeSubdomains 扩大匹配面（IP/ localhost 均无需子域）。
    for (final RegExpMatch d in RegExp(
      r'<domain\b[^>]*>',
    ).allMatches(block)) {
      expect(
        d.group(0),
        isNot(contains('includeSubdomains="true"')),
        reason: '回环 domain 不需要 includeSubdomains',
      );
    }
    // 任何其他 cleartextTrafficPermitted="true"（例如误放到 base-config 或
    // 其他 domain-config）都会扩大明文范围，这里显式断言只出现一次。
    expect(
      'cleartextTrafficPermitted="true"'.allMatches(xml).length,
      1,
      reason: 'cleartext 放行只允许出现在回环 domain-config 上',
    );
  });
}
