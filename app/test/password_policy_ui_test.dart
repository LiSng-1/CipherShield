import 'dart:io';

import 'package:cipher_shield/data/vault_controller.dart';
import 'package:cipher_shield/security/password_generator.dart';
import 'package:cipher_shield/security/password_policy.dart';
import 'package:cipher_shield/security/third_party_notices.dart';
import 'package:cipher_shield/ui/ds/ds_button.dart';
import 'package:cipher_shield/ui/pages/setup_page.dart';
import 'package:cipher_shield/ui/widgets/change_password_sheet.dart';
import 'package:cipher_shield/ui/widgets/password_generator_actions.dart';
import 'package:cipher_shield/ui/widgets/password_strength_meter.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/isolated_vault_dir.dart';

/// 生成器字母表内的 20 位合规样本（四类齐全、策略通过、强度“强”）。
/// 设计稿的 UI 固定样例 `Vx7!mQ2pL9#kR4aB3nZ&` 含字母表外的 `L`/`#`；
/// 这里使用字母表内合法变体，语义等价（同样通过策略、强度强）。
const String _sample = 'Vx7!mQ2pR9@kR4aB3nZ&';
const String _weakLegal = 'aabbccddeeff';
const String _fairLegal = 'initial-pass-123';

class _FixedGenerator extends PasswordGenerator {
  _FixedGenerator(this.value);

  final String value;

  @override
  String generate() => value;
}

class _ThrowingGenerator extends PasswordGenerator {
  @override
  String generate() => throw StateError('boom');
}

class _ClipboardMock {
  final List<String> writes = <String>[];
  Object? errorOnWrite;

  Future<Object?> handle(MethodCall call) async {
    switch (call.method) {
      case 'Clipboard.setData':
        final Object? err = errorOnWrite;
        if (err != null) throw err;
        final Map<Object?, Object?> args =
            (call.arguments as Map?)?.cast<Object?, Object?>() ??
            <Object?, Object?>{};
        writes.add((args['text'] as String?) ?? '');
        return null;
      case 'Clipboard.getData':
        return <String, Object?>{'text': writes.isEmpty ? null : writes.last};
      case 'Clipboard.hasStrings':
        return <String, Object?>{'value': writes.isNotEmpty};
      default:
        return null;
    }
  }
}

Directory _vaultDir() => isolatedVaultRoot;

/// 包一层 ProviderScope + MaterialApp；用 builder 注入大字体（textScaler）。
Widget _app(Widget home, {double textScale = 1.0}) {
  return ProviderScope(
    child: MaterialApp(
      debugShowCheckedModeBanner: false,
      home: home,
      builder: (BuildContext context, Widget? child) {
        final MediaQueryData mq = MediaQuery.of(context);
        return MediaQuery(
          data: mq.copyWith(textScaler: TextScaler.linear(textScale)),
          child: child ?? const SizedBox.shrink(),
        );
      },
    ),
  );
}

Future<void> _pumpSetup(
  WidgetTester tester, {
  PasswordGenerator? generator,
  Size size = const Size(430, 932),
  double textScale = 1.0,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    _app(SetupPage(passwordGenerator: generator), textScale: textScale),
  );
  await tester.pumpAndSettle();
}

Future<void> _pumpChange(
  WidgetTester tester, {
  PasswordGenerator? generator,
  Size size = const Size(430, 932),
  double textScale = 1.0,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    _app(
      Scaffold(body: ChangePasswordSheet(passwordGenerator: generator)),
      textScale: textScale,
    ),
  );
  await tester.pumpAndSettle();
}

const ValueKey<String> _setupPw = ValueKey<String>('secret.setup.pw');
const ValueKey<String> _setupPw2 = ValueKey<String>('secret.setup.pw2');
const ValueKey<String> _changeOld = ValueKey<String>('secret.change.old');
const ValueKey<String> _changeNew = ValueKey<String>('secret.change.new');
const ValueKey<String> _changeConfirm = ValueKey<String>(
  'secret.change.confirm',
);

String _fieldText(WidgetTester tester, Key key) {
  final Finder field = find.descendant(
    of: find.byKey(key),
    matching: find.byType(TextField),
  );
  expect(field, findsOneWidget, reason: '字段 $key 内应恰好有一个 TextField');
  return tester.widget<TextField>(field).controller!.text;
}

bool _obscured(WidgetTester tester, Key key) {
  final Finder field = find.descendant(
    of: find.byKey(key),
    matching: find.byType(TextField),
  );
  return tester.widget<TextField>(field).obscureText;
}

/// 页面中是否存在“以明文 Text/RichText 展示该值”的组件（排除掩码输入框内部）。
bool _hasPlainText(WidgetTester tester, String secret) {
  return find
      .byWidgetPredicate((Widget w) {
        if (w is Text) {
          return (w.data ?? w.textSpan?.toPlainText()) == secret;
        }
        if (w is RichText) return w.text.toPlainText() == secret;
        return false;
      })
      .evaluate()
      .isNotEmpty;
}

bool _dsButtonEnabled(WidgetTester tester, String label) {
  final DsButton button = tester.widget<DsButton>(
    find.ancestor(of: find.text(label), matching: find.byType(DsButton)),
  );
  return button.onPressed != null && !button.loading;
}

List<String> _collectSemanticsStrings(SemanticsNode node) {
  final List<String> out = <String>[];
  void add(String? s) {
    if (s != null && s.isNotEmpty) out.add(s);
  }

  add(node.label);
  add(node.value);
  add(node.hint);
  add(node.increasedValue);
  add(node.decreasedValue);
  add(node.tooltip);
  node.visitChildren((SemanticsNode child) {
    out.addAll(_collectSemanticsStrings(child));
    return true;
  });
  return out;
}

List<String> _allSemanticsStrings(WidgetTester tester, Finder finder) {
  final SemanticsNode node = tester.getSemantics(finder);
  return _collectSemanticsStrings(node);
}

void _expectLiveRegionAncestor(WidgetTester tester, Finder textFinder) {
  final Finder semantics = find.ancestor(
    of: textFinder,
    matching: find.byType(Semantics),
  );
  expect(semantics, findsWidgets, reason: '应有 Semantics 祖先');
  final Semantics nearest = tester.widget<Semantics>(semantics.first);
  expect(
    nearest.properties.liveRegion,
    isTrue,
    reason: '错误/状态提示应使用 liveRegion',
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final TestDefaultBinaryMessenger messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late _ClipboardMock clipboard;

  setUp(() {
    startIsolatedVault('password_policy_ui');
    clipboard = _ClipboardMock();
    messenger.setMockMethodCallHandler(
      SystemChannels.platform,
      clipboard.handle,
    );
    final Directory d = _vaultDir();
    if (d.existsSync()) d.deleteSync(recursive: true);
    final Directory decoy = Directory('${d.path}_decoy');
    if (decoy.existsSync()) decoy.deleteSync(recursive: true);
  });

  tearDown(() {
    endIsolatedVault();
    messenger.setMockMethodCallHandler(SystemChannels.platform, null);
  });

  group('SetupPage：内联策略/一致性与强度（仅提示）', () {
    testWidgets('初始空：无错误、下一步禁用、强度为中性占位、无复制按钮、无已保存 checkbox', (
      WidgetTester tester,
    ) async {
      await _pumpSetup(tester);
      expect(find.text('设置主密码'), findsOneWidget);
      expect(find.byKey(const ValueKey('setup.policy.error')), findsNothing);
      expect(find.byKey(const ValueKey('setup.match.error')), findsNothing);
      expect(find.byKey(const ValueKey('setup.copyGenerated')), findsNothing);
      expect(find.text('生成强密码'), findsOneWidget);
      expect(find.text('生成强密码').hitTestable(), findsOneWidget);

      final PasswordStrengthMeter meter = tester.widget<PasswordStrengthMeter>(
        find.byKey(const ValueKey('setup.strength')),
      );
      expect(meter.isEmpty, isTrue);
      expect(meter.assessment.band, PasswordStrengthBand.rejected);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('setup.strength')),
          matching: find.text('强度'),
        ),
        findsOneWidget,
      );
      // 生成后不要求额外“已保存”checkbox：step 0 没有 Checkbox。
      expect(find.byType(Checkbox), findsNothing);
      expect(_dsButtonEnabled(tester, '下一步'), isFalse);
    });

    testWidgets('输入 password1234：内联策略错误 + 强度“不符合要求” + 下一步禁用 + liveRegion', (
      WidgetTester tester,
    ) async {
      await _pumpSetup(tester);
      await tester.enterText(find.byKey(_setupPw), 'password1234');
      await tester.pump();

      final Finder error = find.byKey(const ValueKey('setup.policy.error'));
      expect(error, findsOneWidget);
      expect(tester.widget<Text>(error).data, '密码过于常见（包括简单的变形），请换一个或使用生成器');
      expect(error, findsOneWidget);
      _expectLiveRegionAncestor(tester, error);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('setup.strength')),
          matching: find.text('不符合要求'),
        ),
        findsOneWidget,
      );
      expect(_dsButtonEnabled(tester, '下一步'), isFalse);
      // 即使确认框也输入同样的弱值，完整策略仍拒绝。
      await tester.enterText(find.byKey(_setupPw2), 'password1234');
      await tester.pump();
      expect(find.byKey(const ValueKey('setup.match.error')), findsNothing);
      expect(_dsButtonEnabled(tester, '下一步'), isFalse);
    });

    testWidgets('两次不一致：显示 match 错误并禁用；改成一致后恢复启用', (WidgetTester tester) async {
      await _pumpSetup(tester);
      await tester.enterText(find.byKey(_setupPw), _fairLegal);
      await tester.enterText(find.byKey(_setupPw2), 'initial-pass-124');
      await tester.pump();

      final Finder mismatch = find.byKey(const ValueKey('setup.match.error'));
      expect(mismatch, findsOneWidget);
      expect(tester.widget<Text>(mismatch).data, '两次输入的主密码不一致');
      _expectLiveRegionAncestor(tester, mismatch);
      expect(find.byKey(const ValueKey('setup.policy.error')), findsNothing);
      expect(_dsButtonEnabled(tester, '下一步'), isFalse);
      // 合法但“一般”的强度不禁用按钮：只差一致性。
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('setup.strength')),
          matching: find.text('一般'),
        ),
        findsOneWidget,
      );

      await tester.enterText(find.byKey(_setupPw2), _fairLegal);
      await tester.pump();
      expect(find.byKey(const ValueKey('setup.match.error')), findsNothing);
      expect(find.byKey(const ValueKey('setup.policy.error')), findsNothing);
      expect(_dsButtonEnabled(tester, '下一步'), isTrue);
    });

    testWidgets('合法但“弱”的 aabbccddeeff：只提示“弱”，下一步仍启用；可进入恢复密钥步骤', (
      WidgetTester tester,
    ) async {
      await _pumpSetup(tester);
      await tester.enterText(find.byKey(_setupPw), _weakLegal);
      await tester.enterText(find.byKey(_setupPw2), _weakLegal);
      await tester.pump();

      expect(find.byKey(const ValueKey('setup.policy.error')), findsNothing);
      expect(find.byKey(const ValueKey('setup.match.error')), findsNothing);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('setup.strength')),
          matching: find.text('弱'),
        ),
        findsOneWidget,
      );
      expect(_dsButtonEnabled(tester, '下一步'), isTrue);

      await tester.tap(find.text('下一步'));
      await tester.pumpAndSettle();
      expect(find.text('保存恢复密钥'), findsOneWidget);
    });
  });

  group('SetupPage：生成、填入、复制与失败安全', () {
    testWidgets('生成后填入两个掩码框、不展示明文、不自动复制、不出现在 Semantics、无额外 checkbox', (
      WidgetTester tester,
    ) async {
      await _pumpSetup(tester, generator: _FixedGenerator(_sample));
      final SemanticsHandle semantics = tester.ensureSemantics();

      await tester.tap(find.byKey(const ValueKey('setup.generate')));
      await tester.pumpAndSettle();

      expect(_fieldText(tester, _setupPw), _sample);
      expect(_fieldText(tester, _setupPw2), _sample);
      expect(_obscured(tester, _setupPw), isTrue);
      expect(_obscured(tester, _setupPw2), isTrue);
      // 不自动复制、不自动跳步、不自动提交。
      expect(clipboard.writes, isEmpty);
      expect(find.text('设置主密码'), findsOneWidget);
      expect(find.text('保存恢复密钥'), findsNothing);
      expect(find.byType(Checkbox), findsNothing);

      // 明文不以 Text/RichText 出现。
      expect(_hasPlainText(tester, _sample), isFalse);
      // Semantics 不包含生成值。
      final List<String> semanticTexts = _allSemanticsStrings(
        tester,
        find.byType(SetupPage),
      );
      expect(
        semanticTexts.any((String s) => s.contains(_sample)),
        isFalse,
        reason: 'Semantics 不应包含生成密码明文',
      );

      // 生成状态提示（固定文案，不含秘密）+ liveRegion + 复制按钮。
      expect(find.byKey(const ValueKey('setup.copyGenerated')), findsOneWidget);
      expect(find.text('重新生成'), findsOneWidget);
      final Finder noticeFinder = find.byKey(
        const ValueKey('setup.generator.notice'),
      );
      expect(noticeFinder, findsOneWidget);
      expect(
        tester.widget<Text>(noticeFinder).data,
        '已生成并填入 20 位随机密码（内容已隐藏）；请先复制保存，离开后无法再次查看。',
      );
      expect(
        tester.widget<Text>(noticeFinder).data!.contains(_sample),
        isFalse,
      );
      _expectLiveRegionAncestor(tester, noticeFinder);

      // 强度与策略：强、允许下一步。
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('setup.strength')),
          matching: find.text('强'),
        ),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('setup.policy.error')), findsNothing);
      expect(find.byKey(const ValueKey('setup.match.error')), findsNothing);
      expect(_dsButtonEnabled(tester, '下一步'), isTrue);
      semantics.dispose();
    });

    testWidgets('显式“复制密码”：只写一次剪贴板且内容等于生成值；提示剪贴板风险；不自动清除', (
      WidgetTester tester,
    ) async {
      await _pumpSetup(tester, generator: _FixedGenerator(_sample));
      await tester.tap(find.byKey(const ValueKey('setup.generate')));
      await tester.pumpAndSettle();
      expect(clipboard.writes, isEmpty);

      await tester.tap(find.byKey(const ValueKey('setup.copyGenerated')));
      await tester.pumpAndSettle();
      expect(clipboard.writes, <String>[_sample]);

      final Text notice = tester.widget<Text>(
        find.byKey(const ValueKey('setup.generator.notice')),
      );
      expect(notice.data, '已复制到剪贴板；可能被其他应用或输入法读取，使用后请尽快清除剪贴板。');
      expect(notice.data!.contains(_sample), isFalse);
      // 复制后仍可再次复制（不清剪贴板、不清状态、不跳步）。
      expect(find.byKey(const ValueKey('setup.copyGenerated')), findsOneWidget);
      expect(_fieldText(tester, _setupPw), _sample);
      expect(find.text('设置主密码'), findsOneWidget);
      expect(clipboard.writes.length, 1);
    });

    testWidgets('手动改动任一密码框：复制按钮与生成提示消失，之后不能再复制旧值', (WidgetTester tester) async {
      await _pumpSetup(tester, generator: _FixedGenerator(_sample));
      await tester.tap(find.byKey(const ValueKey('setup.generate')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('setup.copyGenerated')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('setup.generator.notice')),
        findsOneWidget,
      );

      // 手改确认框：生成态清除、复制按钮消失、出现不一致提示。
      await tester.enterText(find.byKey(_setupPw2), '${_sample}x');
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('setup.copyGenerated')), findsNothing);
      expect(
        find.byKey(const ValueKey('setup.generator.notice')),
        findsNothing,
      );
      expect(find.byKey(const ValueKey('setup.match.error')), findsOneWidget);
      expect(_dsButtonEnabled(tester, '下一步'), isFalse);

      // 手改主密码框使其与确认框一致：错误消失，但不会恢复复制旧生成值。
      await tester.enterText(find.byKey(_setupPw), '${_sample}x');
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('setup.match.error')), findsNothing);
      expect(find.byKey(const ValueKey('setup.copyGenerated')), findsNothing);
      expect(
        find.byKey(const ValueKey('setup.generator.notice')),
        findsNothing,
      );
      expect(_dsButtonEnabled(tester, '下一步'), isTrue);
      expect(clipboard.writes, isEmpty);
    });

    testWidgets('复制失败：显示失败提示、不出现“已复制”假象、保留生成态', (WidgetTester tester) async {
      clipboard.errorOnWrite = PlatformException(code: 'CLIPBOARD_FAIL');
      await _pumpSetup(tester, generator: _FixedGenerator(_sample));
      await tester.tap(find.byKey(const ValueKey('setup.generate')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('setup.copyGenerated')));
      await tester.pumpAndSettle();

      final Text notice = tester.widget<Text>(
        find.byKey(const ValueKey('setup.generator.notice')),
      );
      expect(notice.data, '复制失败，请重试；复制成功前请勿继续');
      expect(notice.data, isNot(contains('已复制到剪贴板')));
      expect(clipboard.writes, isEmpty);
      // 生成值仍在字段中，允许重试。
      expect(_fieldText(tester, _setupPw), _sample);
      expect(find.byKey(const ValueKey('setup.copyGenerated')), findsOneWidget);
    });

    testWidgets('生成器抛错：提示重试、不填入不合规值、无复制按钮、下一步保持禁用', (
      WidgetTester tester,
    ) async {
      await _pumpSetup(tester, generator: _ThrowingGenerator());
      await tester.tap(find.byKey(const ValueKey('setup.generate')));
      await tester.pumpAndSettle();

      expect(_fieldText(tester, _setupPw), isEmpty);
      expect(_fieldText(tester, _setupPw2), isEmpty);
      expect(find.byKey(const ValueKey('setup.copyGenerated')), findsNothing);
      final Text notice = tester.widget<Text>(
        find.byKey(const ValueKey('setup.generator.notice')),
      );
      expect(notice.data, '生成失败，请重试或手动输入强密码');
      expect(_dsButtonEnabled(tester, '下一步'), isFalse);
    });

    testWidgets('窄屏 320×568 + 大字体 2.0：错误/提示/生成器操作不溢出', (
      WidgetTester tester,
    ) async {
      await _pumpSetup(
        tester,
        generator: _FixedGenerator(_sample),
        size: const Size(320, 568),
        textScale: 2.0,
      );
      expect(tester.takeException(), isNull);

      // 生成 → 提示 + 复制按钮（Wrap 可换行）。
      await tester.ensureVisible(find.byKey(const ValueKey('setup.generate')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('setup.generate')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byKey(const ValueKey('setup.copyGenerated')), findsOneWidget);

      // 改为常见弱口令 + 不一致 → 两个内联错误同时显示。
      await tester.ensureVisible(find.byKey(_setupPw));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(_setupPw), 'password1234');
      await tester.ensureVisible(find.byKey(_setupPw2));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(_setupPw2), 'password12345');
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byKey(const ValueKey('setup.policy.error')), findsOneWidget);
      expect(find.byKey(const ValueKey('setup.match.error')), findsOneWidget);
      // 长错误文案可换行（不因固定高度被裁剪）。
      expect(
        tester.getSize(find.byKey(const ValueKey('setup.policy.error'))).height,
        greaterThan(25),
      );
    });
  });

  group('ChangePasswordSheet：内联错误、自适应错误区与强度（仅提示）', () {
    testWidgets('初始：强度中性、无错误、确认修改可用、无复制按钮', (WidgetTester tester) async {
      await _pumpChange(tester);
      final PasswordStrengthMeter meter = tester.widget<PasswordStrengthMeter>(
        find.byKey(const ValueKey('change.strength')),
      );
      expect(meter.isEmpty, isTrue);
      expect(find.byKey(const ValueKey('change.error')), findsNothing);
      expect(find.byKey(const ValueKey('change.copyGenerated')), findsNothing);
      expect(find.text('生成强密码'), findsOneWidget);
      expect(_dsButtonEnabled(tester, '确认修改'), isTrue);
    });

    testWidgets('输入 password1234：强度实时“不符合要求”；点确认后显示完整内联错误且不关闭、不进入改密', (
      WidgetTester tester,
    ) async {
      await _pumpChange(tester);
      await tester.enterText(find.byKey(_changeOld), 'legacy-old-10');
      await tester.enterText(find.byKey(_changeNew), 'password1234');
      await tester.enterText(find.byKey(_changeConfirm), 'password1234');
      await tester.pump();
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('change.strength')),
          matching: find.text('不符合要求'),
        ),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('change.error')), findsNothing);

      await tester.tap(find.text('确认修改'));
      await tester.pumpAndSettle();
      final Finder error = find.byKey(const ValueKey('change.error'));
      expect(error, findsOneWidget);
      expect(tester.widget<Text>(error).data, '密码过于常见（包括简单的变形），请换一个或使用生成器');
      expect(tester.widget<Text>(error).softWrap, isTrue);
      _expectLiveRegionAncestor(tester, error);
      // 弹层不关闭、按钮仍可用、输入保留。
      expect(find.byType(ChangePasswordSheet), findsOneWidget);
      expect(_fieldText(tester, _changeNew), 'password1234');
      expect(_dsButtonEnabled(tester, '确认修改'), isTrue);
    });

    testWidgets('两次新密码不一致：点确认显示错误，不进入改密', (WidgetTester tester) async {
      await _pumpChange(tester);
      await tester.enterText(find.byKey(_changeOld), 'legacy-old-10');
      await tester.enterText(find.byKey(_changeNew), _fairLegal);
      await tester.enterText(find.byKey(_changeConfirm), 'initial-pass-124');
      await tester.pump();
      await tester.tap(find.text('确认修改'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<Text>(find.byKey(const ValueKey('change.error'))).data,
        '两次输入的新密码不一致',
      );
      expect(find.byType(ChangePasswordSheet), findsOneWidget);
    });

    testWidgets('合法但“弱”的 aabbccddeeff：只提示“弱”，确认修改可用并进入控制器校验（非策略拦截）', (
      WidgetTester tester,
    ) async {
      await _pumpChange(tester);
      await tester.enterText(find.byKey(_changeOld), 'legacy-old-10');
      await tester.enterText(find.byKey(_changeNew), _weakLegal);
      await tester.enterText(find.byKey(_changeConfirm), _weakLegal);
      await tester.pump();

      expect(find.byKey(const ValueKey('change.error')), findsNothing);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('change.strength')),
          matching: find.text('弱'),
        ),
        findsOneWidget,
      );
      expect(_dsButtonEnabled(tester, '确认修改'), isTrue);
      expect(
        validatePasswordChange(
          oldPassword: 'legacy-old-10',
          newPassword: _weakLegal,
          confirmPassword: _weakLegal,
        ),
        isNull,
      );

      // 本测试未解锁真实库：合法弱值通过纯校验后进入控制器，由控制器提示未解锁，
      // 证明 UI 没有因“弱”而拦截。（真实旧库改密成功流程见 change_password_test / widget_test。）
      await tester.tap(find.text('确认修改'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<Text>(find.byKey(const ValueKey('change.error'))).data,
        '仅解锁状态可修改主密码',
      );
      expect(find.byType(ChangePasswordSheet), findsOneWidget);
    });

    testWidgets('窄屏 + 大字体：长错误文案完整换行显示、错误区随内容增高、不溢出', (
      WidgetTester tester,
    ) async {
      await _pumpChange(tester, size: const Size(300, 640), textScale: 2.0);
      expect(tester.takeException(), isNull);
      await tester.ensureVisible(find.byKey(_changeOld));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(_changeOld), 'legacy-old-10');
      await tester.ensureVisible(find.byKey(_changeNew));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(_changeNew), 'password1234');
      await tester.ensureVisible(find.byKey(_changeConfirm));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(_changeConfirm), 'password1234');
      await tester.pump();
      await tester.ensureVisible(find.text('确认修改'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('确认修改'));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      final Finder error = find.byKey(const ValueKey('change.error'));
      expect(error, findsOneWidget);
      expect(tester.widget<Text>(error).data, '密码过于常见（包括简单的变形），请换一个或使用生成器');
      // 旧实现固定 SizedBox(height: 20) 只能容一行；这里 2.0 倍字体 + 300 宽下应换行增高。
      final double errorHeight = tester.getSize(error).height;
      expect(errorHeight, greaterThan(40), reason: '错误区应随换行/大字体自适应增高');
      // 完整显示：没有裁剪（RenderParagraph 无 overflow）且可滚动到按钮。
      expect(find.text('确认修改'), findsOneWidget);
      expect(_dsButtonEnabled(tester, '确认修改'), isTrue);
    });
  });

  group('ChangePasswordSheet：生成、填入与复制', () {
    testWidgets('生成：填入新密码与确认框，不动旧密码，不自动复制，不展示明文', (WidgetTester tester) async {
      await _pumpChange(tester, generator: _FixedGenerator(_sample));
      final SemanticsHandle semantics = tester.ensureSemantics();
      await tester.enterText(find.byKey(_changeOld), 'legacy-old-10');
      await tester.pump();

      await tester.tap(find.byKey(const ValueKey('change.generate')));
      await tester.pumpAndSettle();

      expect(_fieldText(tester, _changeOld), 'legacy-old-10');
      expect(_fieldText(tester, _changeNew), _sample);
      expect(_fieldText(tester, _changeConfirm), _sample);
      expect(_obscured(tester, _changeNew), isTrue);
      expect(_obscured(tester, _changeConfirm), isTrue);
      expect(clipboard.writes, isEmpty);
      expect(_hasPlainText(tester, _sample), isFalse);
      expect(
        _allSemanticsStrings(
          tester,
          find.byType(ChangePasswordSheet),
        ).any((String s) => s.contains(_sample)),
        isFalse,
        reason: 'Semantics 不应包含生成密码明文',
      );

      expect(
        find.byKey(const ValueKey('change.copyGenerated')),
        findsOneWidget,
      );
      expect(find.text('重新生成'), findsOneWidget);
      final Finder noticeFinder = find.byKey(
        const ValueKey('change.generator.notice'),
      );
      expect(
        tester.widget<Text>(noticeFinder).data,
        '已生成并填入新密码与确认框（内容已隐藏）；请先复制保存，确认修改后无法再次查看。',
      );
      _expectLiveRegionAncestor(tester, noticeFinder);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('change.strength')),
          matching: find.text('强'),
        ),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('change.error')), findsNothing);
      // 不自动提交；仍停留在弹层，需用户输入原密码后点确认。
      expect(find.byType(ChangePasswordSheet), findsOneWidget);
      semantics.dispose();
    });

    testWidgets('复制：写入生成值、提示风险、不改旧密码、不自动关闭', (WidgetTester tester) async {
      await _pumpChange(tester, generator: _FixedGenerator(_sample));
      await tester.tap(find.byKey(const ValueKey('change.generate')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('change.copyGenerated')));
      await tester.pumpAndSettle();

      expect(clipboard.writes, <String>[_sample]);
      final Text notice = tester.widget<Text>(
        find.byKey(const ValueKey('change.generator.notice')),
      );
      expect(notice.data, '已复制到剪贴板；可能被其他应用或输入法读取，使用后请尽快清除剪贴板。');
      expect(_fieldText(tester, _changeOld), isEmpty);
      expect(_fieldText(tester, _changeNew), _sample);
      expect(find.byType(ChangePasswordSheet), findsOneWidget);
    });

    testWidgets('改旧密码不清生成态；改新密码/确认框清生成态、复制按钮与提示', (WidgetTester tester) async {
      await _pumpChange(tester, generator: _FixedGenerator(_sample));
      await tester.tap(find.byKey(const ValueKey('change.generate')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('change.copyGenerated')),
        findsOneWidget,
      );

      // 改旧密码：保留生成的新密码与复制按钮/提示。
      await tester.enterText(find.byKey(_changeOld), 'legacy-old-10');
      await tester.pumpAndSettle();
      expect(_fieldText(tester, _changeNew), _sample);
      expect(
        find.byKey(const ValueKey('change.copyGenerated')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('change.generator.notice')),
        findsOneWidget,
      );

      // 改新密码：清生成态/复制按钮/提示。
      await tester.enterText(find.byKey(_changeNew), '${_sample}x');
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('change.copyGenerated')), findsNothing);
      expect(
        find.byKey(const ValueKey('change.generator.notice')),
        findsNothing,
      );
      expect(find.byKey(const ValueKey('change.error')), findsNothing);
      // 此时新旧不一致：点确认显示“两次输入的新密码不一致”，不会复制旧生成值。
      await tester.tap(find.text('确认修改'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<Text>(find.byKey(const ValueKey('change.error'))).data,
        '两次输入的新密码不一致',
      );
      expect(clipboard.writes, isEmpty);
    });

    testWidgets('确认框被手改也清除生成态与复制按钮', (WidgetTester tester) async {
      await _pumpChange(tester, generator: _FixedGenerator(_sample));
      await tester.tap(find.byKey(const ValueKey('change.generate')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('change.copyGenerated')),
        findsOneWidget,
      );
      await tester.enterText(find.byKey(_changeConfirm), '${_sample}x');
      await tester.pumpAndSettle();
      expect(_fieldText(tester, _changeNew), _sample);
      expect(find.byKey(const ValueKey('change.copyGenerated')), findsNothing);
      expect(
        find.byKey(const ValueKey('change.generator.notice')),
        findsNothing,
      );
      expect(clipboard.writes, isEmpty);
    });

    testWidgets('生成器抛错：只提示重试、不填入不合规值、不出复制按钮、确认修改仍可用', (
      WidgetTester tester,
    ) async {
      // 先验证生成失败（空态）。
      await _pumpChange(tester, generator: _ThrowingGenerator());
      await tester.tap(find.byKey(const ValueKey('change.generate')));
      await tester.pumpAndSettle();
      expect(_fieldText(tester, _changeNew), isEmpty);
      expect(_fieldText(tester, _changeConfirm), isEmpty);
      expect(find.byKey(const ValueKey('change.copyGenerated')), findsNothing);
      expect(
        tester
            .widget<Text>(find.byKey(const ValueKey('change.generator.notice')))
            .data,
        '生成失败，请重试或手动输入强密码',
      );
      expect(_dsButtonEnabled(tester, '确认修改'), isTrue);
    });
  });

  group('共享组件与第三方许可', () {
    testWidgets('Setup 与 Change 使用同一个 PasswordStrengthMeter 口径', (
      WidgetTester tester,
    ) async {
      await _pumpSetup(tester);
      expect(
        tester.widget(find.byKey(const ValueKey('setup.strength'))),
        isA<PasswordStrengthMeter>(),
      );
      await tester.enterText(find.byKey(_setupPw), _weakLegal);
      await tester.pump();
      final PasswordStrengthMeter setupMeter = tester.widget(
        find.byKey(const ValueKey('setup.strength')),
      );
      expect(setupMeter.assessment.band, PasswordStrengthBand.weak);
      expect(setupMeter.assessment.strength, closeTo(0.28, 1e-9));
    });

    testWidgets('Setup/Change 的生成器操作区为共享 PasswordGeneratorActions', (
      WidgetTester tester,
    ) async {
      await _pumpSetup(tester, generator: _FixedGenerator(_sample));
      expect(find.byType(PasswordGeneratorActions), findsOneWidget);
      await _pumpChange(tester, generator: _FixedGenerator(_sample));
      expect(find.byType(PasswordGeneratorActions), findsOneWidget);
    });

    test('registerThirdPartyNotices 注册 SecLists MIT 全文且幂等', () async {
      registerThirdPartyNotices();
      registerThirdPartyNotices(); // 幂等：重复调用不重复注册
      final List<LicenseEntry> entries = await LicenseRegistry.licenses
          .where((LicenseEntry e) => e.packages.contains('SecLists'))
          .toList();
      expect(entries.length, 1);
      final String text = entries.single.paragraphs
          .map((LicenseParagraph p) => p.text)
          .join('\n');
      expect(text, contains('MIT License'));
      expect(text, contains('Copyright (c) 2018 Daniel Miessler'));
      expect(
        text,
        contains(
          'Permission is hereby granted, free of charge, to any person obtaining a copy',
        ),
      );
      expect(text, contains('THE SOFTWARE IS PROVIDED "AS IS"'));
      expect(text, contains('OUT OF OR IN CONNECTION WITH THE SOFTWARE'));
      // 来源/固定快照说明存在，但不含任何弱口令条目或生成的口令。
      expect(text, contains('c205c36a445bff37f8e58a9ec829105cd4975c58'));
      expect(text, contains('Copyright (c) 2018 Daniel Miessler'));
      expect(text.contains('password1234'), isFalse);
    });
  });
}
