import 'package:cipher_shield/bridge/ime_bridge.dart';
import 'package:cipher_shield/security/ime_guard.dart';
import 'package:cipher_shield/ui/widgets/secret_field.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  group('shouldBlockIme（第三方输入法判定）', () {
    test('系统自带输入法放行', () {
      expect(
        shouldBlockIme(
          const ImeInfo(
            id: 'com.android.input/.LatinIME',
            label: '系统输入法',
            isSystem: true,
          ),
        ),
        isFalse,
      );
    });

    test('确认第三方输入法拦截', () {
      expect(
        shouldBlockIme(
          const ImeInfo(
            id: 'com.foo.ime/.Ime',
            label: '某某输入法',
            isSystem: false,
          ),
        ),
        isTrue,
      );
    });

    test('无法判定（isSystem=null）放行，防误伤', () {
      expect(
        shouldBlockIme(
          const ImeInfo(id: 'com.unknown.ime/.Ime', isSystem: null),
        ),
        isFalse,
      );
    });

    test('通道缺失/桌面/测试环境（info=null）放行', () {
      expect(shouldBlockIme(null), isFalse);
    });

    test('多条策略互不越界：非 null 且 isSystem==false 是唯一拦截条件', () {
      expect(shouldBlockIme(const ImeInfo(id: '', isSystem: false)), isTrue);
      expect(shouldBlockIme(const ImeInfo(id: '', isSystem: true)), isFalse);
      expect(shouldBlockIme(const ImeInfo(id: '', isSystem: null)), isFalse);
    });
  });

  group('ImeInfo.fromMap', () {
    test('完整字段解析', () {
      final ImeInfo info = ImeInfo.fromMap(const <Object?, Object?>{
        'id': 'com.android.input/.LatinIME',
        'label': 'Gboard',
        'isSystem': false,
      });
      expect(info.id, 'com.android.input/.LatinIME');
      expect(info.label, 'Gboard');
      expect(info.isSystem, isFalse);
    });

    test('缺字段/未知 isSystem 安全降级', () {
      final ImeInfo info = ImeInfo.fromMap(const <Object?, Object?>{'id': 'x'});
      expect(info.id, 'x');
      expect(info.label, isNull);
      expect(info.isSystem, isNull);
      // 未知不拦截
      expect(shouldBlockIme(info), isFalse);
    });
  });

  group('ImeGuard 非阻断（2026-12-18 真机回归）', () {
    const MethodChannel ime = MethodChannel('cbx/ime');

    testWidgets('第三方输入法激活时仍渲染密码框，不再显示旧阻断面板', (WidgetTester tester) async {
      final TestDefaultBinaryMessenger messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(ime, (MethodCall call) async {
        switch (call.method) {
          case 'currentIme':
            return <String, Object?>{
              'id': 'com.example.thirdparty.ime/.PluginService',
              'label': '第三方输入法',
              'isSystem': false,
            };
          case 'switchToSystemIme':
            return false;
          case 'showImePicker':
            return true;
          case 'openImeSettings':
            return true;
        }
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(ime, null));
      await tester.pumpWidget(
        const ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: ImeGuard(child: TextField(key: ValueKey<String>('pw'))),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byKey(const ValueKey<String>('pw')), findsOneWidget);
      expect(find.text('密码输入需使用手机自带输入法'), findsNothing);
    });

    testWidgets('SecretField 密码框使用标准 text 输入类型（MIUI 安全键盘可自动接管）', (
      WidgetTester tester,
    ) async {
      final TextEditingController c = TextEditingController();
      addTearDown(c.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SecretField(controller: c, hint: '主密码'),
          ),
        ),
      );
      final TextField tf = tester.widget<TextField>(find.byType(TextField));
      expect(tf.keyboardType, TextInputType.text);
      expect(tf.obscureText, isTrue);
      expect(tf.enableSuggestions, isFalse);
      expect(tf.autocorrect, isFalse);
      expect(tf.enableIMEPersonalizedLearning, isFalse);
      // null 让 Flutter 发送 AutofillConfiguration.disabled（不采集/不参与自动填充）。
      expect(tf.autofillHints, isNull);
      expect(tf.enableInteractiveSelection, isFalse);
      expect(tf.contextMenuBuilder, isNotNull);
      expect(tf.smartDashesType, SmartDashesType.disabled);
      expect(tf.smartQuotesType, SmartQuotesType.disabled);
    });

    testWidgets('SecretField 恢复密钥框保留目视与选择能力', (WidgetTester tester) async {
      final TextEditingController c = TextEditingController();
      addTearDown(c.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SecretField(controller: c, obscure: false, maxLines: 4),
          ),
        ),
      );
      final TextField tf = tester.widget<TextField>(find.byType(TextField));
      expect(tf.obscureText, isFalse);
      expect(tf.enableInteractiveSelection, isTrue);
      expect(tf.contextMenuBuilder, isNull);
    });
  });
}
