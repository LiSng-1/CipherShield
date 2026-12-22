import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart'
    show GlobalMaterialLocalizations, MaterialLocalizations;

import 'generated/app_localizations.dart';
import 'generated/app_localizations_zh.dart';

export 'generated/app_localizations.dart';

/// 当前生效的本地化实例（全局缓存）。
///
/// 由 `app.dart` 在 MaterialApp 的 `home` 构建时同步（home 一定位于
/// Localizations 之下，语言切换后随下一帧刷新）。
///
/// **无 BuildContext 的数据层**统一用 `gL10n?.key ?? '中文原文'` 模式取文案
/// （未同步时回退中文原文，见 docs/20-i18n-规范.md §数据层）。
AppLocalizations? gL10n;

/// UI 层统一取本地化实例（永远非空），查找顺序：
/// 1. context 查找——MaterialApp 已注册 gen-l10n delegate 时返回当前 locale 实例；
/// 2. 回退全局缓存 [gL10n]；
/// 3. 最后回退模板语言（中文）实例——覆盖**未注册 delegate 的测试宿主**
///    （裸 MaterialApp），保证既有测试文案保持中文且不触发空断言。
///
/// 规范：UI 不直接调用 `AppLocalizations.of(context)`（其在无 delegate 的
/// 上下文会因 `!` 崩溃），一律走本入口，见 docs/20-i18n-规范.md。
AppLocalizations l10n(BuildContext context) =>
    Localizations.of<AppLocalizations>(context, AppLocalizations) ??
    gL10n ??
    AppLocalizationsZh();

/// Material 内置文案（BackButton tooltip「Back」、日期选择器等）**固定英文**的
/// delegate。原因：未接入 i18n 的基线行为本就是英文（MaterialApp 默认
/// DefaultMaterialLocalizations 仅英文），且既有测试 `tester.pageBack()`
/// 依赖 tooltip 硬编码 `'Back'`（flutter_test 源码）；改跟随 locale 会破坏回归。
/// App 自身文案由 [AppLocalizations] 本地化，不受本 delegate 影响。见 docs/20 §8。
class _EnglishMaterialLocalizationsDelegate
    extends LocalizationsDelegate<MaterialLocalizations> {
  const _EnglishMaterialLocalizationsDelegate();

  @override
  bool isSupported(Locale locale) => true;

  @override
  Future<MaterialLocalizations> load(Locale locale) =>
      GlobalMaterialLocalizations.delegate.load(const Locale('en'));

  @override
  bool shouldReload(_EnglishMaterialLocalizationsDelegate old) => false;
}

/// MaterialApp 注册的本地化 delegate 列表（docs/20）：
/// App 文案（zh/en 跟随 locale）+ Material 内置文案固定英文 + Cupertino/Widgets
/// 内置文案。**不要**直接用 `AppLocalizations.localizationsDelegates`——它内含
/// 跟随 locale 的 `GlobalMaterialLocalizations`，会把 Material 内置文案切到中文，
/// 破坏 `pageBack()` 等依赖英文内置文案的既有测试。
const List<LocalizationsDelegate<dynamic>> appLocalizationsDelegates =
    <LocalizationsDelegate<dynamic>>[
      AppLocalizations.delegate,
      _EnglishMaterialLocalizationsDelegate(),
      // Cupertino / Widgets 内置文案（material_ui 的 Global*；其中的
      // GlobalMaterialLocalizations 会被上面的英文版按类型优先级覆盖）。
      ...GlobalMaterialLocalizations.delegates,
    ];
