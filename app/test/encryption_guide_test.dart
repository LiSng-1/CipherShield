import 'package:cipher_shield/ui/pages/encryption_guide_page.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('加密方式交互图解：5 步可切换并展示对应原理（v2 硬件绑定）', (WidgetTester tester) async {
    await tester.pumpWidget(const MaterialApp(home: EncryptionGuidePage()));
    await tester.pumpAndSettle();
    expect(find.text('密盾如何加密你的数据'), findsOneWidget);
    // 第 1 步（既有锚点保持）
    expect(find.text('主密码 → 主密钥'), findsOneWidget);
    expect(find.textContaining('Argon2id 使用每库独立 16B 随机盐'), findsOneWidget);
    expect(find.textContaining('只有主密码、没有 H 时无法解开 v2 密码槽'), findsOneWidget);

    // 第 2 步：主密钥 → 槽密钥 → VMK（v2：H 参与 HKDF、hardware_slot、恢复槽独立、v1 自动迁移）。
    await tester.tap(find.byKey(const ValueKey<String>('encryption.step.1')));
    await tester.pumpAndSettle();
    expect(find.text('主密钥 → 槽密钥 → VMK'), findsOneWidget);
    expect(find.textContaining('cbx/slot-key/v2'), findsOneWidget);
    expect(find.textContaining('master ‖ H'), findsWidgets);
    expect(find.textContaining('hardware_slot'), findsWidgets);
    expect(find.textContaining('cbx/vault/hardware-slot/v1:'), findsOneWidget);
    expect(find.textContaining('不能离线验证任何密码猜测'), findsOneWidget);
    expect(find.textContaining('恢复槽不依赖 H'), findsOneWidget);
    expect(find.textContaining('自动迁移为 v2'), findsOneWidget);
    // 旧 v1 兼容说明仍在：胁迫/删除 verifier 在调用 Keystore 之前短路。
    expect(
      find.textContaining('在调用 Keystore / 打开任何槽之前由纯 Rust precheck 短路'),
      findsOneWidget,
    );

    // 第 3 步（既有锚点保持）
    await tester.tap(find.byKey(const ValueKey<String>('encryption.step.2')));
    await tester.pumpAndSettle();
    expect(find.text('VMK → 每对象 DEK → 分段密文'), findsOneWidget);
    expect(find.textContaining('每个对象生成随机 objSalt 与随机 DEK'), findsOneWidget);

    // 第 4 步：索引、元数据与 Keystore（v2：hardware_slot / meta_tag canonical / 防降级）。
    await tester.tap(find.byKey(const ValueKey<String>('encryption.step.3')));
    await tester.pumpAndSettle();
    expect(find.text('索引、元数据与 Keystore'), findsWidgets);
    expect(find.text('hardware_slot'), findsOneWidget);
    expect(find.textContaining('canonical 覆盖 schema、vault_id'), findsOneWidget);
    expect(find.textContaining('与 hardware_slot(v/nonce/ct)'), findsOneWidget);
    expect(find.textContaining('旧 v1 的 canonical 保持不变'), findsOneWidget);
    expect(find.textContaining('防降级'), findsOneWidget);
    expect(
      find.textContaining('拒绝 schema=1 却带 hardware_slot 或 v2- 标记'),
      findsOneWidget,
    );
    expect(find.textContaining('硬件绑定只防'), findsOneWidget);

    // 第 5 步（既有锚点保持）
    await tester.tap(find.byKey(const ValueKey<String>('encryption.step.4')));
    await tester.pumpAndSettle();
    expect(find.text('安全删除与销毁'), findsWidgets);
    expect(find.textContaining('随机→零→随机 3 遍覆写'), findsOneWidget);
    expect(find.textContaining('Flash'), findsNothing);
    expect(find.textContaining('v2 的 hardware_slot'), findsOneWidget);

    // 5 步（key 0..4）且没有第 6 步。
    for (int i = 0; i < 5; i++) {
      expect(
        find.byKey(ValueKey<String>('encryption.step.$i')),
        findsOneWidget,
      );
    }
    expect(
      find.byKey(const ValueKey<String>('encryption.step.5')),
      findsNothing,
    );
    // 顶部标签与总结同步 v2 表述。
    expect(find.text('硬件绑定'), findsWidgets);
  });
}
