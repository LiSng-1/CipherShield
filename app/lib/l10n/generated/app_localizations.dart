import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart' show GlobalMaterialLocalizations;
import 'package:intl/intl.dart' as intl;

import 'app_localizations_en.dart';
import 'app_localizations_zh.dart';

// ignore_for_file: type=lint

/// Callers can lookup localized strings with an instance of AppLocalizations
/// returned by `AppLocalizations.of(context)`.
///
/// Applications need to include `AppLocalizations.delegate()` in their app's
/// `localizationDelegates` list, and the locales they support in the app's
/// `supportedLocales` list. For example:
///
/// ```dart
/// import 'generated/app_localizations.dart';
///
/// return MaterialApp(
///   localizationsDelegates: AppLocalizations.localizationsDelegates,
///   supportedLocales: AppLocalizations.supportedLocales,
///   home: MyApplicationHome(),
/// );
/// ```
///
/// ## Update pubspec.yaml
///
/// Please make sure to update your pubspec.yaml to include the following
/// packages:
///
/// ```yaml
/// dependencies:
///   # Internationalization support.
///   flutter_localizations:
///     sdk: flutter
///   intl: any # Use the pinned version from flutter_localizations
///
///   # Rest of dependencies
/// ```
///
/// ## iOS Applications
///
/// iOS applications define key application metadata, including supported
/// locales, in an Info.plist file that is built into the application bundle.
/// To configure the locales supported by your app, you’ll need to edit this
/// file.
///
/// First, open your project’s ios/Runner.xcworkspace Xcode workspace file.
/// Then, in the Project Navigator, open the Info.plist file under the Runner
/// project’s Runner folder.
///
/// Next, select the Information Property List item, select Add Item from the
/// Editor menu, then select Localizations from the pop-up menu.
///
/// Select and expand the newly-created Localizations item then, for each
/// locale your application supports, add a new item and select the locale
/// you wish to add from the pop-up menu in the Value field. This list should
/// be consistent with the languages listed in the AppLocalizations.supportedLocales
/// property.
abstract class AppLocalizations {
  AppLocalizations(String locale)
    : localeName = intl.Intl.canonicalizedLocale(locale.toString());

  final String localeName;

  static AppLocalizations of(BuildContext context) {
    return Localizations.of<AppLocalizations>(context, AppLocalizations)!;
  }

  static const LocalizationsDelegate<AppLocalizations> delegate =
      _AppLocalizationsDelegate();

  /// A list of this localizations delegate along with the default localizations
  /// delegates.
  ///
  /// Returns a list of localizations delegates containing this delegate along with
  /// GlobalMaterialLocalizations.delegates.
  ///
  /// Additional delegates can be added by appending to this list in
  /// MaterialApp. This list does not have to be used at all if a custom list
  /// of delegates is preferred or required.
  static const List<LocalizationsDelegate<dynamic>> localizationsDelegates =
      <LocalizationsDelegate<dynamic>>[
        delegate,
        ...GlobalMaterialLocalizations.delegates,
      ];

  /// A list of this localizations delegate's supported locales.
  static const List<Locale> supportedLocales = <Locale>[
    Locale('en'),
    Locale('zh'),
  ];

  /// 通用「确定」按钮文案（Dialog / 设置项确认）。模块前缀 common_，供各提取分片复用，勿在其他分片重复定义。
  ///
  /// In zh, this message translates to:
  /// **'确定'**
  String get common_ok;

  /// 通用「取消」按钮文案（Dialog / 底部弹层取消）。
  ///
  /// In zh, this message translates to:
  /// **'取消'**
  String get common_cancel;

  /// 通用「完成」文案（弹层关闭、流程收尾）。
  ///
  /// In zh, this message translates to:
  /// **'完成'**
  String get common_done;

  /// 首次使用创建向导第 1 步（设置主密码页）顶部语言切换行的标签，位于标题「设置主密码」上方。
  ///
  /// In zh, this message translates to:
  /// **'语言'**
  String get setup_language_label;

  /// 设置 → 外观页新增「语言」设置段的段标题（DsSection title）。
  ///
  /// In zh, this message translates to:
  /// **'语言'**
  String get settings_language_section_title;

  /// 设置 → 外观页语言选择条目的标题（DsListTile title），trailing 显示当前选中值。
  ///
  /// In zh, this message translates to:
  /// **'界面语言'**
  String get settings_language_title;

  /// 语言三选弹层（showSettingOptionsSheet）顶部的说明文字。
  ///
  /// In zh, this message translates to:
  /// **'选择应用界面语言；跟随系统时随手机系统语言自动切换'**
  String get settings_language_description;

  /// 语言三选之一：localeCode=''，随系统语言。与主题模式的「跟随系统」是不同 key，但英文译文需保持同一措辞（Follow system）。
  ///
  /// In zh, this message translates to:
  /// **'跟随系统'**
  String get settings_language_follow_system;

  /// 语言选项「简体中文」显示名；语言名在各语言版本中保持原生写法（英文界面也显示「简体中文」）。
  ///
  /// In zh, this message translates to:
  /// **'简体中文'**
  String get settings_language_zh;

  /// 语言选项「English」显示名；语言名保持原生写法（中英文界面均显示 English）。
  ///
  /// In zh, this message translates to:
  /// **'English'**
  String get settings_language_en;

  /// 相簿模块页标题：相簿总览页（album_overview_page）AppBar 标题，以及相簿详情页在相簿已被删除时的 AppBar 标题。18 号粗体。另：存储分析页「相簿」行的行标签与此同文案，复用本 key。
  ///
  /// In zh, this message translates to:
  /// **'相簿'**
  String get album_title;

  /// 「新建相簿」动作名，三处复用：总览页 AppBar 右上「+」的 tooltip、无相簿空态里的主按钮、新建相簿输入弹窗（showCreateAlbumDialog）的标题。语气：主操作按钮/标题。
  ///
  /// In zh, this message translates to:
  /// **'新建相簿'**
  String get album_create;

  /// 相簿总览页上方横滑区（最近30天/截图/相机/下载四张卡）的分段小标题，位于页面标题下方。13 号次级灰字。与 album_smart_title 的「智能相簿」是同一词，保持译法一致。
  ///
  /// In zh, this message translates to:
  /// **'智能相簿'**
  String get album_smart_section;

  /// 相簿总览页用户自建相簿网格区的分段小标题，位于智能相簿横滑区下方、网格上方。13 号次级灰字。
  ///
  /// In zh, this message translates to:
  /// **'我的相簿'**
  String get album_my_section;

  /// 相簿总览页「我的相簿」标题行右侧的灰色提示小字（仅相簿非空时显示），说明卡片长按菜单的能力。斜杠两侧留空格与原文一致。
  ///
  /// In zh, this message translates to:
  /// **'长按卡片可排序 / 重命名 / 删除'**
  String get album_longpress_hint;

  /// 相簿总览页「我的相簿」区为空时的空态标题（DsEmptyState title），配 photo_album 图标，下方是 album_empty_message 与新建按钮。
  ///
  /// In zh, this message translates to:
  /// **'还没有相簿'**
  String get album_empty_title;

  /// 相簿总览页空态的说明文字（DsEmptyState message），引导用户新建相簿或先用智能相簿。中性引导语气。
  ///
  /// In zh, this message translates to:
  /// **'新建相簿后可把图片、视频加入其中；也可以先用上方智能相簿即时浏览。'**
  String get album_empty_message;

  /// 相簿条目计数的通用格式，复用于：总览页智能相簿卡片与相簿卡片的角标计数、移入相簿弹层中每个相簿的 subtitle。count 为条目数（int）。中文无复数形态，仅 =0 特例。
  ///
  /// In zh, this message translates to:
  /// **'{count,plural, =0{0 项} other{{count} 项}}'**
  String album_item_count(num count);

  /// 相簿操作弹层顶部的摘要行：相簿名 + 条目数，中间为间隔点「·」。两处复用——总览页「⋯」菜单与详情页「相簿管理」菜单的头部。name 为相簿名，count 为册内条目数。
  ///
  /// In zh, this message translates to:
  /// **'{name} · {count,plural, =0{0 项} other{{count} 项}}'**
  String album_menu_summary(num count, Object name);

  /// 相簿总览页「⋯」菜单中的重命名项（DsListTile title，配 edit 图标）。注意：图片查看器与文件页菜单中也有同文案「重命名」，属其他分片，lead 合并时可按同义复用归一。
  ///
  /// In zh, this message translates to:
  /// **'重命名'**
  String get album_rename;

  /// 相簿总览页「⋯」菜单中的排序项（向上箭头图标），把该相簿在列表中上移一位；排在第一位时置灰。
  ///
  /// In zh, this message translates to:
  /// **'上移'**
  String get album_move_up;

  /// 相簿总览页「⋯」菜单中的排序项（向下箭头图标），把该相簿在列表中下移一位；排在最后一位时置灰。
  ///
  /// In zh, this message translates to:
  /// **'下移'**
  String get album_move_down;

  /// 删除相簿动作名，复用于：总览页「⋯」菜单项、详情页「相簿管理」菜单项、删除确认对话框的危险按钮（红色）。语气：破坏性操作，仅解除关联不删内容。
  ///
  /// In zh, this message translates to:
  /// **'删除相簿'**
  String get album_delete;

  /// 「删除相簿」菜单项下方的副标题（subtitle），向用户保证删除相簿不会删内容。与 album_remove_subtitle、album_remove_from_named_subtitle 措辞保持一致（都强调不删除内容）。
  ///
  /// In zh, this message translates to:
  /// **'只解除关联，不删除内容'**
  String get album_delete_subtitle;

  /// 新建相簿成功后的 SnackBar 提示。name 为新相簿名，用直角引号「」包裹。
  ///
  /// In zh, this message translates to:
  /// **'已创建相簿「{name}」'**
  String album_created_snack(Object name);

  /// 相簿详情页 AppBar 标题，面包屑样式：固定前缀「相簿 ›」+ 相簿名，name 为相簿名。英文侧保持箭头分隔符 ›。
  ///
  /// In zh, this message translates to:
  /// **'相簿 › {name}'**
  String album_detail_title(Object name);

  /// 相簿详情页 AppBar 右侧「⋯」图标的 tooltip（无障碍提示），点击打开相簿管理弹层（重命名/选封面/查重/删除）。
  ///
  /// In zh, this message translates to:
  /// **'相簿管理'**
  String get album_manage_tooltip;

  /// 相簿详情页长按条目弹层中的菜单项（配图片选择图标），把该条目设为相簿封面。
  ///
  /// In zh, this message translates to:
  /// **'设为封面'**
  String get album_set_cover;

  /// 设置封面成功后的 SnackBar 提示。name 为相簿名，直角引号包裹。与 album_created_snack 同一引号风格。
  ///
  /// In zh, this message translates to:
  /// **'已设为「{name}」的封面'**
  String album_set_cover_done(Object name);

  /// 相簿详情页长按条目弹层中的菜单项（配移动图标），打开「添加到相簿」弹层把条目移到别的相簿。结尾省略号表示会打开下一层界面；与 home/查看器分片的「添加到相簿…」文案不同，勿混用。
  ///
  /// In zh, this message translates to:
  /// **'移动到其他相簿…'**
  String get album_move_to_other;

  /// 相簿详情页长按条目弹层中的菜单项，把条目移出当前相簿但保留内容（不进回收站）。
  ///
  /// In zh, this message translates to:
  /// **'移出本相簿'**
  String get album_remove_from_album;

  /// 「移出本相簿」菜单项下方的副标题，强调只解除关联不删内容。与 album_delete_subtitle 同一保证口径。
  ///
  /// In zh, this message translates to:
  /// **'不删除内容'**
  String get album_remove_subtitle;

  /// 条目成功移出相簿后的 SnackBar 提示。name 为相簿名，直角引号包裹。
  ///
  /// In zh, this message translates to:
  /// **'已从「{name}」移出'**
  String album_removed_snack(Object name);

  /// 点「从册内选封面」但相簿为空时的 SnackBar 提示（无法选封面）。
  ///
  /// In zh, this message translates to:
  /// **'相簿里还没有条目'**
  String get album_pick_cover_empty;

  /// 选择封面弹层（4 列缩略图网格）的标题，同时是详情页「相簿管理」弹层中的菜单项文案。两处同文案，复用本 key。
  ///
  /// In zh, this message translates to:
  /// **'从册内选封面'**
  String get album_pick_cover_title;

  /// 重命名相簿输入对话框（showRenameAlbumDialog）的标题，初始值为当前相簿名。与总览菜单的「重命名」（album_rename）措辞不同，是两个 key。
  ///
  /// In zh, this message translates to:
  /// **'重命名相簿'**
  String get album_rename_title;

  /// 详情页「相簿管理」弹层中的菜单项，清除手动封面回到自动封面逻辑。
  ///
  /// In zh, this message translates to:
  /// **'恢复自动封面'**
  String get album_restore_auto_cover;

  /// 恢复自动封面成功后的 SnackBar 提示。
  ///
  /// In zh, this message translates to:
  /// **'已恢复自动封面'**
  String get album_restore_auto_cover_done;

  /// 详情页「相簿管理」弹层中的菜单项（配清洁图标），跳转到限本相簿范围的查重页（DedupPage 传 albumId）。
  ///
  /// In zh, this message translates to:
  /// **'对此相簿查重'**
  String get album_dedup_this;

  /// 「对此相簿查重」菜单项的副标题，说明查重范围限定在本相簿，与全库查重区分。
  ///
  /// In zh, this message translates to:
  /// **'仅检查本相簿内的条目'**
  String get album_dedup_this_subtitle;

  /// 相簿详情页在相簿 id 已不存在（被删除）时显示的空态标题。
  ///
  /// In zh, this message translates to:
  /// **'相簿不存在'**
  String get album_not_found_title;

  /// 「相簿不存在」空态的说明文字。
  ///
  /// In zh, this message translates to:
  /// **'该相簿可能已被删除。'**
  String get album_not_found_message;

  /// 相簿详情页册内无条目时的空态标题（DsEmptyState title）。
  ///
  /// In zh, this message translates to:
  /// **'相簿里还没有内容'**
  String get album_empty_detail_title;

  /// 相册详情页空态的引导文案，告诉用户两条添加路径：列表长按菜单与查看器菜单。箭头 → 与直角引号「」保持原样。
  ///
  /// In zh, this message translates to:
  /// **'在图片或视频页长按条目 →「添加到相簿」，或在查看器菜单里添加到该相簿。'**
  String get album_empty_detail_message;

  /// 相簿详情页空态里的次级按钮（tonal DsButton），返回上一页（相簿总览）。
  ///
  /// In zh, this message translates to:
  /// **'返回相簿总览'**
  String get album_back_to_overview;

  /// 详情页与智能相簿页列表顶部的统计行：条目数 + 间隔点 + 已格式化大小。count 为条目数（int），size 为代码用 _fmtBytes 格式化好的字符串（如 12.3 MB，字节单位不进 arb）。两页同文案，复用本 key。
  ///
  /// In zh, this message translates to:
  /// **'{count,plural, =0{0 项} other{{count} 项}} · {size}'**
  String album_stats_line(num count, Object size);

  /// 相簿详情页统计行右侧的灰色提示小字，说明条目长按菜单能力。与 album_longpress_hint（卡片版）是不同文案，分别定义。
  ///
  /// In zh, this message translates to:
  /// **'长按条目可设为封面 / 移出'**
  String get album_entry_longpress_hint;

  /// 相簿详情页网格中当前封面缩略图左下角的黑色小角标文字（10.5 号白字）。
  ///
  /// In zh, this message translates to:
  /// **'封面'**
  String get album_cover_badge;

  /// 智能相簿页（smart_album_page）AppBar 标题：固定前缀「智能相簿 · 」+ 该相簿显示名。name 为四个智能相簿显示名之一，显示名 key 由 data-io 分片的 data_smart_album_* 提供（本分片不重复定义，见报告边界）。
  ///
  /// In zh, this message translates to:
  /// **'智能相簿 · {name}'**
  String album_smart_title(Object name);

  /// 智能相簿页筛选结果为空时的空态标题（DsEmptyState title）。
  ///
  /// In zh, this message translates to:
  /// **'没有匹配的条目'**
  String get album_smart_empty_title;

  /// 智能相簿页空态说明，解释筛选机制与四个智能相簿名。括号内的四个名称与 data-io 分片的 data_smart_album_* 显示名 key 措辞保持一致。
  ///
  /// In zh, this message translates to:
  /// **'智能相簿按文件名/路径即时筛选（最近30天 / 截图 / 相机 / 下载），不需要也不占用索引。'**
  String get album_smart_empty_message;

  /// 智能相簿页统计行右侧的灰色小字标签，说明智能相簿的三个特性，间隔点为「·」。
  ///
  /// In zh, this message translates to:
  /// **'即时筛选 · 不写入索引 · 不可管理'**
  String get album_smart_badge;

  /// 新建相簿与重命名相簿两个输入对话框的输入框占位提示（hint）。两处同文案，复用本 key。
  ///
  /// In zh, this message translates to:
  /// **'相簿名称'**
  String get album_name_hint;

  /// 新建相簿输入对话框的确认按钮文字（重命名对话框沿用默认「保存」，见报告中 common_save 建议）。语气：短促动作词。
  ///
  /// In zh, this message translates to:
  /// **'创建'**
  String get album_create_action;

  /// 「添加到相簿」底部弹层（showMoveToAlbumSheet）的标题，左上角 17 号粗体。注意与 home/查看器分片的「添加到相簿…」（带省略号）是不同文案，勿合并。
  ///
  /// In zh, this message translates to:
  /// **'添加到相簿'**
  String get album_add_to_title;

  /// 「添加到相簿」弹层标题右侧的已选条目计数（12.5 号次级灰字）。count 为选中的条目数。
  ///
  /// In zh, this message translates to:
  /// **'已选 {count,plural, =0{0 项} other{{count} 项}}'**
  String album_selected_count(num count);

  /// 「添加到相簿」弹层顶部输入框的占位提示：输入新名字即可当场建册并把所选条目移入。
  ///
  /// In zh, this message translates to:
  /// **'输入新相簿名，立即建册并移入'**
  String get album_new_name_hint;

  /// 「添加到相簿」弹层输入框右侧的按钮文字；输入为空时置灰。语气：动作按钮。
  ///
  /// In zh, this message translates to:
  /// **'新建并移入'**
  String get album_create_and_move;

  /// 在「添加到相簿」弹层输入新名建册并移入成功后的 SnackBar。name 为新相簿名，count 为移入的条目数。
  ///
  /// In zh, this message translates to:
  /// **'已新建「{name}」并移入 {count,plural, =0{0 项} other{{count} 项}}'**
  String album_created_moved_snack(num count, Object name);

  /// 点已有相簿把所选条目移入成功后的 SnackBar。name 为目标相簿名，直角引号包裹。
  ///
  /// In zh, this message translates to:
  /// **'已移入「{name}」'**
  String album_moved_into_snack(Object name);

  /// 「添加到相簿」弹层底部的特殊菜单项（仅当从某相簿内打开时出现）：把条目从当前相簿移除。name 为当前相簿名。配红色危险图标。
  ///
  /// In zh, this message translates to:
  /// **'从「{name}」移除'**
  String album_remove_from_named(Object name);

  /// 「从「X」移除」菜单项的副标题，强调只解除关联不删内容。与 album_delete_subtitle 同一保证口径，措辞略长，分开定义。
  ///
  /// In zh, this message translates to:
  /// **'只移出本相簿，不删除内容'**
  String get album_remove_from_named_subtitle;

  /// 从当前相簿移除条目成功后的 SnackBar。name 为相簿名。与 album_removed_snack（「已从「X」移出」）措辞不同，分别定义。
  ///
  /// In zh, this message translates to:
  /// **'已从「{name}」移除'**
  String album_removed_from_named_snack(Object name);

  /// 「添加到相簿」弹层中既无相簿也无当前相簿时的引导文案（13 号次级灰字）。
  ///
  /// In zh, this message translates to:
  /// **'还没有相簿，输入名称即可创建第一个相簿。'**
  String get album_move_sheet_empty;

  /// 删除相簿确认对话框（AlertDialog）标题，带问号的警示语气。
  ///
  /// In zh, this message translates to:
  /// **'删除相簿？'**
  String get album_delete_confirm_title;

  /// 删除相簿确认对话框正文：相簿名 + 册内条目数 + 不删内容的保证。name 为相簿名，count 为册内条目数（复数用 ICU，英文侧区分单复数）。
  ///
  /// In zh, this message translates to:
  /// **'将删除相簿「{name}」；册内 {count,plural, =0{0 项} other{{count} 项}}内容不会被删除，只解除与相簿的关联。'**
  String album_delete_confirm_message(num count, Object name);

  /// 查重页（dedup_page，全库范围）AppBar 标题。18 号粗体。
  ///
  /// In zh, this message translates to:
  /// **'查重清理'**
  String get dedup_title;

  /// 查重页在从相簿详情进入（albumId 非空）时的 AppBar 标题，替代 dedup_title。18 号粗体。
  ///
  /// In zh, this message translates to:
  /// **'相簿内查重'**
  String get dedup_album_title;

  /// 查重页第一个模式筛选胶囊（DsFilterChip）：按 SHA-256 字节级完全重复分组。选中态高亮。
  ///
  /// In zh, this message translates to:
  /// **'完全重复'**
  String get dedup_mode_exact;

  /// 查重页第二个模式筛选胶囊：按 pHash 感知哈希聚类的相似图片。与 dedup_mode_exact 互斥。
  ///
  /// In zh, this message translates to:
  /// **'相似图片'**
  String get dedup_mode_similar;

  /// 查重页模式胶囊右侧的范围标签：未限定相簿时显示「全库范围」。
  ///
  /// In zh, this message translates to:
  /// **'全库范围'**
  String get dedup_scope_library;

  /// 查重页范围标签：限定了相簿时显示「相簿：名称」，name 为相簿名（可能为空串）。冒号为全角。
  ///
  /// In zh, this message translates to:
  /// **'相簿：{name}'**
  String dedup_scope_album(Object name);

  /// 查重页顶部信息卡（info 图标）中「完全重复」模式的保留策略说明，与一键清除确认对话框口径一致。12 号次级灰字。
  ///
  /// In zh, this message translates to:
  /// **'保留策略：完全重复组保留最早拍摄/导入时间的条目（同时间保留路径字典序第一个）。一键清除只移入回收站，可随时恢复。'**
  String get dedup_strategy_exact;

  /// 查重页顶部信息卡中「相似图片」模式的保留策略说明。与 dedup_strategy_exact 互斥显示，结尾句式保持一致。
  ///
  /// In zh, this message translates to:
  /// **'保留策略：相似组保留分辨率最高的条目（同分辨率保留最早时间）。一键清除只移入回收站，可随时恢复。'**
  String get dedup_strategy_similar;

  /// 切到「相似图片」模式且需补算 pHash 时的进度文案（进度条下方）。done 为已完成数，total 为总数，均为 int，格式 done/total 不加空格。
  ///
  /// In zh, this message translates to:
  /// **'正在计算感知哈希 {done}/{total}…'**
  String dedup_hash_progress(Object done, Object total);

  /// pHash 计算进度下方的解释小字（居中，11.5 号），安抚用户等待。
  ///
  /// In zh, this message translates to:
  /// **'大图库首次查重需为每张图片计算指纹，请稍候'**
  String get dedup_hash_hint;

  /// 「完全重复」模式下无分组时的空态标题（DsEmptyState title，配清洁图标）。
  ///
  /// In zh, this message translates to:
  /// **'没有发现完全重复的条目'**
  String get dedup_empty_exact_title;

  /// 「相似图片」模式下无分组时的空态标题。与 dedup_empty_exact_title 互斥显示。
  ///
  /// In zh, this message translates to:
  /// **'没有发现相似的图片'**
  String get dedup_empty_similar_title;

  /// 「完全重复」模式空态说明。SHA-256 为技术术语保持原样（§3.2）。
  ///
  /// In zh, this message translates to:
  /// **'按文件内容 SHA-256 分组，字节完全相同的条目才会出现在这里。目前没有需要清理的重复内容。'**
  String get dedup_empty_exact_message;

  /// 「相似图片」模式空态说明。pHash、汉明距离、≤ 12 为技术口径保持原样（§3.2）。
  ///
  /// In zh, this message translates to:
  /// **'基于感知哈希（pHash，汉明距离 ≤ 12）聚类，相似图片会归入同一组。目前没有需要处理的相似图片。'**
  String get dedup_empty_similar_message;

  /// 有分组时列表顶部的统计说明（12.5 号次级灰字），告知已默认预选。count 为分组数。
  ///
  /// In zh, this message translates to:
  /// **'发现 {count,plural, =0{0 组} other{{count} 组}}，已默认勾选每组除保留项外的条目'**
  String dedup_groups_found(num count);

  /// 分组统计行下方的选择状态：已选组数/总组数，selected 与 total 均为 int，中间斜杠无空格。右侧是「全选组」「清空组」两个按钮。
  ///
  /// In zh, this message translates to:
  /// **'已选 {selected}/{total} 组参与一键清除'**
  String dedup_groups_selected(Object selected, Object total);

  /// 查重页批量操作文字按钮：把所有组勾选为参与一键清除。
  ///
  /// In zh, this message translates to:
  /// **'全选组'**
  String get dedup_select_all_groups;

  /// 查重页批量操作文字按钮：取消所有组的参与勾选。与 dedup_select_all_groups 并排。
  ///
  /// In zh, this message translates to:
  /// **'清空组'**
  String get dedup_clear_groups;

  /// 查重组卡片头部的策略短标签（「完全重复」模式），间隔点「·」，与 dedup_group_strategy_line 组合成完整一行。
  ///
  /// In zh, this message translates to:
  /// **'完全重复 · 保留最早时间'**
  String get dedup_strategy_label_exact;

  /// 查重组卡片头部的策略短标签（「相似图片」模式）。与 dedup_strategy_label_exact 互斥。
  ///
  /// In zh, this message translates to:
  /// **'相似图片 · 保留最高分辨率'**
  String get dedup_strategy_label_similar;

  /// 「一键清除重复」确认对话框（AlertDialog）标题。语气：破坏性批量操作警示。
  ///
  /// In zh, this message translates to:
  /// **'一键清除重复'**
  String get dedup_bulk_confirm_title;

  /// 一键清除确认对话框正文（多行）。count 为将移除的条目数、groups 为参与组数（均 int），strategy 为 dedup_bulk_strategy_exact/similar 之一传入的策略段落，days 为回收站保留天数（int，来自设置）。句内换行为 \n，与原代码结构一致；「仅处理当前相簿范围内的条目」是可选附加句，见 dedup_bulk_confirm_album_only，由代码条件拼接。
  ///
  /// In zh, this message translates to:
  /// **'将移入回收站 {count,plural, =0{0 项} other{{count} 项}}（来自 {groups} 组），每组保留 1 项：\n{strategy}\n\n条目将移入回收站，可在回收站恢复（保留 {days} 天），不会被永久删除。'**
  String dedup_bulk_confirm_body(
    num count,
    num days,
    Object groups,
    Object strategy,
  );

  /// 一键清除确认对话框中「完全重复」模式的策略段落，以间隔点「·」开头（原代码字符串含前导「· 」，保持原样）。作为 dedup_bulk_confirm_body 的 {strategy} 传入。
  ///
  /// In zh, this message translates to:
  /// **'· 完全重复：保留最早拍摄/导入时间的条目，时间相同保留路径字典序第一个（字节完全相同，时间最有意义）'**
  String get dedup_bulk_strategy_exact;

  /// 一键清除确认对话框中「相似图片」模式的策略段落，以「·」开头。与 dedup_bulk_strategy_exact 互斥，作为 {strategy} 传入。
  ///
  /// In zh, this message translates to:
  /// **'· 相似图片：保留分辨率最高的条目，同分辨率保留最早时间'**
  String get dedup_bulk_strategy_similar;

  /// 一键清除确认对话框的可选附加句：查重页由相簿入口进入（albumId 非空）时追加在正文末尾，前面空两行（\n\n）。相簿内查重专用。
  ///
  /// In zh, this message translates to:
  /// **'仅处理当前相簿范围内的条目。'**
  String get dedup_bulk_confirm_album_only;

  /// 「移入回收站」动作名，复用于：相簿详情页长按条目菜单项（红色危险项）、查重页一键清除确认对话框的危险按钮。语气：破坏性但可恢复。注意：home_shell、图片查看器、批量选择条也有同文案，属其他分片，lead 合并时按同义复用归一。
  ///
  /// In zh, this message translates to:
  /// **'移入回收站'**
  String get trash_move_to;

  /// 一键清除成功后的 SnackBar 文案（带「查看回收站」动作按钮）。count 为本次移入的条目数。原句式为「已将 N 项移入回收站」。
  ///
  /// In zh, this message translates to:
  /// **'已将 {count,plural, =0{0 项} other{{count} 项}}移入回收站'**
  String dedup_bulk_done_snack(num count);

  /// 查重页两个 SnackBar（一键清除、逐项删除）里的 SnackBarAction 按钮文字，点击跳转回收站页。
  ///
  /// In zh, this message translates to:
  /// **'查看回收站'**
  String get trash_view;

  /// 相簿详情页长按条目菜单把条目移入回收站成功后的 SnackBar（无数量）。与 dedup_delete_done_snack（带数量「已移入回收站 N 项」）措辞不同，分别定义；home_shell 分片也有带数量的同款文案，lead 合并时可按同义复用归一。
  ///
  /// In zh, this message translates to:
  /// **'已移入回收站'**
  String get trash_moved_toast;

  /// 查重页逐项「删除所选」成功后的 SnackBar 文案（带「查看回收站」动作）。count 为删除条目数。与 dedup_bulk_done_snack 语序不同、措辞略异，lead 合并时可评估归一。
  ///
  /// In zh, this message translates to:
  /// **'已移入回收站 {count,plural, =0{0 项} other{{count} 项}}'**
  String dedup_delete_done_snack(num count);

  /// 查重页底部「一键清除重复」按钮在无可清除条目时的替代文案（按钮同时置灰）。
  ///
  /// In zh, this message translates to:
  /// **'无重复可清除'**
  String get dedup_bulk_none;

  /// 查重页底部主危险按钮（红色 DsButton）：一键把所有参与组的非保留项移入回收站。count 为将移除的条目数。括号为全角。
  ///
  /// In zh, this message translates to:
  /// **'一键清除重复（{count,plural, =0{0 项} other{{count} 项}}）'**
  String dedup_bulk_button(num count);

  /// 查重页底部第二个危险按钮：删除当前勾选「将移除」的条目（软删除进回收站）。count 为勾选条目数，0 时按钮置灰。
  ///
  /// In zh, this message translates to:
  /// **'删除所选 {count,plural, =0{0 项} other{{count} 项}}'**
  String dedup_delete_selected_button(num count);

  /// 查重组卡片头部主标题：组序号 + 组内条目数。group 为从 1 开始的组序号（int），count 为组内条目数。间隔点「·」。
  ///
  /// In zh, this message translates to:
  /// **'第 {group} 组 · {count,plural, =0{0 项} other{{count} 项}}'**
  String dedup_group_header(num count, Object group);

  /// 查重组卡片头部副标题：策略短标签 + 将被一键移除的条目数。strategy 为 dedup_strategy_label_exact/similar 传入的字符串，count 为组内条目数减一（保留项除外，int）。此处的「将移除 {count} 项」按 §4 用 ICU 复数。
  ///
  /// In zh, this message translates to:
  /// **'{strategy} · 一键将移除 {count,plural, =0{0 项} other{{count} 项}}'**
  String dedup_group_strategy_line(num count, Object strategy);

  /// 查重组内当前保留项缩略图下方的绿色徽标文字（配绿色对勾图标）。
  ///
  /// In zh, this message translates to:
  /// **'保留'**
  String get dedup_keeper_badge;

  /// 查重组内非保留项的红色勾选标签文字（Checkbox 右侧），表示该项会被移入回收站。
  ///
  /// In zh, this message translates to:
  /// **'将移除'**
  String get dedup_to_remove;

  /// 查重组内非保留项下方的文字按钮，点选把该项改为保留项（组内其余项自动勾为「将移除」）。
  ///
  /// In zh, this message translates to:
  /// **'保留这个'**
  String get dedup_keep_this;

  /// 回收站页（recycle_page）AppBar 标题，两处（加载失败态与正常态）相同。18 号粗体。
  ///
  /// In zh, this message translates to:
  /// **'回收站'**
  String get trash_title;

  /// 回收站页在索引读取失败（lib.loadFailed）时的空态标题，配错误图标。
  ///
  /// In zh, this message translates to:
  /// **'索引读取失败'**
  String get trash_load_failed_title;

  /// 索引读取失败态中 lib.error 为 null 时的兜底错误文案（与固定提示拼接显示）。兜底必须是中文模板原文。边界：若 data-io 分片已为该错误定义 data_ key，lead 合并时应改用 data_ key，本 key 可弃用。
  ///
  /// In zh, this message translates to:
  /// **'索引文件无法解密或已损坏。'**
  String get trash_load_failed_fallback;

  /// 索引读取失败态的固定第二行提示（与具体错误信息换行拼接），给出恢复路径。
  ///
  /// In zh, this message translates to:
  /// **'已保护原始索引不被覆盖，请重新解锁重试或从备份恢复。'**
  String get trash_load_failed_hint;

  /// 回收站 AppBar 右侧的文字按钮（仅非空时显示，红色），打开清空确认对话框。同时是清空确认对话框的危险按钮文字——两处同文案，复用本 key。
  ///
  /// In zh, this message translates to:
  /// **'清空'**
  String get trash_clear;

  /// 回收站无条目时的空态标题（DsEmptyState title，配删除图标）。
  ///
  /// In zh, this message translates to:
  /// **'回收站是空的'**
  String get trash_empty_title;

  /// 回收站空态的说明文字，解释保留期自动清理与手动恢复/彻底删除两条路径。
  ///
  /// In zh, this message translates to:
  /// **'移入回收站的内容会保留一段时间，到期后下次解锁时自动彻底清理；也可以在这里手动恢复或彻底删除。'**
  String get trash_empty_message;

  /// 回收站列表顶部的统计行（12.5 号次级灰字）：条目数、总大小、保留天数、覆写删除策略。count 为条目数（int），size 为 _fmt 格式化好的字符串（字节单位不进 arb），days 为设置的保留天数（int）。四段以间隔点「·」分隔。
  ///
  /// In zh, this message translates to:
  /// **'{count,plural, =0{0 项} other{{count} 项}} · {size} · 保留 {days,plural, =0{0 天} other{{days} 天}} · 覆写删除（3 遍）'**
  String trash_stats_line(num count, num days, Object size);

  /// 彻底删除动作名，复用于：单条目确认对话框标题、条目卡右侧删除图标的 tooltip。语气：不可恢复的破坏性操作（与可恢复的「移入回收站」区分）。
  ///
  /// In zh, this message translates to:
  /// **'彻底删除'**
  String get trash_purge;

  /// 单条目彻底删除确认对话框正文（多行）。name 为文件名（数据，不翻，仅作插值传入）。技术口径保持原样：3 遍覆写（随机→零→随机）、Android、best-effort（§3.2）。\n\n 为原文换行。
  ///
  /// In zh, this message translates to:
  /// **'「{name}」将被永久删除：先从索引移除并落盘，再对密文对象与缩略图做 3 遍覆写（随机→零→随机）后删除，无法恢复。\n\n说明：Android 闪存磨损均衡下覆写为 best-effort，但普通数据恢复工具无法再取回完整文件。'**
  String trash_purge_message(Object name);

  /// 单条目彻底删除确认对话框的危险按钮文字（红色）。与对话框标题「彻底删除」是两个 key、两种措辞，保持原文差异。
  ///
  /// In zh, this message translates to:
  /// **'永久删除'**
  String get trash_purge_confirm;

  /// 彻底删除前的生物识别二次确认提示文案（BiometricBridge.confirmSensitive 传入），显示在系统生物识别弹窗上。问句语气。
  ///
  /// In zh, this message translates to:
  /// **'确认永久删除该内容？'**
  String get trash_biometric_purge_prompt;

  /// 单条目彻底删除部分失败的 SnackBar（已从索引移除但覆写失败）。count 为覆写失败条目数（int）。
  ///
  /// In zh, this message translates to:
  /// **'已从索引移除，但安全覆写失败 {count,plural, =0{0 项} other{{count} 项}}；请重试彻底删除。'**
  String trash_purge_partial_fail(num count);

  /// 单条目彻底删除抛异常时的 SnackBar，冒号后拼接异常信息。error 为异常字符串（技术信息，不翻译其内容）。
  ///
  /// In zh, this message translates to:
  /// **'彻底删除失败：{error}'**
  String trash_purge_failed(Object error);

  /// 清空回收站确认对话框标题。语气：批量不可恢复操作警示。
  ///
  /// In zh, this message translates to:
  /// **'清空回收站'**
  String get trash_clear_confirm_title;

  /// 清空回收站确认对话框正文。count 为回收站内条目数（int，复数用 ICU）。技术口径与 trash_purge_message 保持一致（3 遍覆写、随机→零→随机）。
  ///
  /// In zh, this message translates to:
  /// **'将永久删除 {count,plural, =0{0 项} other{{count} 项}}内容：先从索引移除并落盘，再对密文对象/缩略图做 3 遍覆写（随机→零→随机）后删除，无法恢复。'**
  String trash_clear_confirm_message(num count);

  /// 清空回收站前的生物识别二次确认提示文案（BiometricBridge.confirmSensitive 传入）。与 trash_biometric_purge_prompt 句式一致。
  ///
  /// In zh, this message translates to:
  /// **'确认清空回收站？'**
  String get trash_biometric_clear_prompt;

  /// 清空回收站部分失败的 SnackBar。removed 为已从索引移除数、failed 为覆写失败数（均 int），两个占位符中英同名。
  ///
  /// In zh, this message translates to:
  /// **'已从索引移除 {removed,plural, =0{0 项} other{{removed} 项}}，但安全覆写失败 {failed,plural, =0{0 项} other{{failed} 项}}；请重试彻底删除。'**
  String trash_clear_partial_fail(num failed, num removed);

  /// 清空回收站抛异常时的 SnackBar，冒号后拼接异常信息。error 为异常字符串（不翻译其内容）。
  ///
  /// In zh, this message translates to:
  /// **'清空回收站失败：{error}'**
  String trash_clear_failed(Object error);

  /// 回收站单条目卡片的第二行：文件大小 + 剩余保留天数。size 为 _fmt 格式化字符串，days 为剩余天数（int，由回收期计算并 clamp 到 0..days）。
  ///
  /// In zh, this message translates to:
  /// **'{size} · 剩余 {days,plural, =0{0 天} other{{days} 天}}'**
  String trash_item_meta(num days, Object size);

  /// 回收站单条目卡片左侧恢复图标的 tooltip（无障碍提示），把条目还原到原位置。
  ///
  /// In zh, this message translates to:
  /// **'恢复'**
  String get trash_restore;

  /// 存储分析页（storage_analysis_page）AppBar 标题。
  ///
  /// In zh, this message translates to:
  /// **'存储分析'**
  String get storage_title;

  /// 存储分析页统计卡第一行的行标签：图片类条目数。count 为条目数（int），括号为全角，数字不复数化（英文侧同样用括号计数，保持结构一致）。
  ///
  /// In zh, this message translates to:
  /// **'图片（{count}）'**
  String storage_kind_images(Object count);

  /// 存储分析页统计卡第二行的行标签：视频类条目数。结构与 storage_kind_images 一致。
  ///
  /// In zh, this message translates to:
  /// **'视频（{count}）'**
  String storage_kind_videos(Object count);

  /// 存储分析页统计卡第三行的行标签：文件类条目数。结构与 storage_kind_images 一致。
  ///
  /// In zh, this message translates to:
  /// **'文件（{count}）'**
  String storage_kind_files(Object count);

  /// 存储分析页统计卡分隔线下第一行的行标签：活动（未删除）内容的明文大小合计。count 为条目数（int）。
  ///
  /// In zh, this message translates to:
  /// **'活动内容明文合计（{count,plural, =0{0 项} other{{count} 项}}）'**
  String storage_active_total(num count);

  /// 存储分析页统计卡中回收站一行的行标签，count 为回收站条目数（int），对应右侧值为回收站占用字节。
  ///
  /// In zh, this message translates to:
  /// **'回收站（{count,plural, =0{0 项} other{{count} 项}}）'**
  String storage_trash_row(num count);

  /// 存储分析页「相簿」行的行值（trailing 粗体）：相簿个数。行标签复用 album_title。count 为相簿数（int）。
  ///
  /// In zh, this message translates to:
  /// **'{count,plural, =0{0 个} other{{count} 个}}'**
  String storage_album_count(num count);

  /// 存储分析页第二张卡第一行的行标签：缩略图内存缓存占用。LRU 为技术术语保持原样（§3.2）。
  ///
  /// In zh, this message translates to:
  /// **'缩略图内存缓存（LRU）'**
  String get storage_thumb_cache;

  /// 存储分析页第二张卡第二行的行标签：保险箱目录在磁盘上的实际占用。vault、meta 为目录/协议常量名保持原样（§3.2），仅翻译周边说明。
  ///
  /// In zh, this message translates to:
  /// **'vault 目录实际占盘（密文+meta）'**
  String get storage_vault_disk;

  /// 存储分析页 vault 目录占盘异步计算尚未完成时的占位值（trailing 粗体），计算完成后替换为实际大小。
  ///
  /// In zh, this message translates to:
  /// **'计算中…'**
  String get storage_calculating;

  /// 存储分析页底部的解释性小字（12.5 号次级灰字），说明明文统计与密文占盘的差异。CBOX 为加密格式常量保持原样（§3.2），直角引号「」保持原样。
  ///
  /// In zh, this message translates to:
  /// **'「明文合计」按解密后大小统计；实际写入磁盘的是 CBOX 密文对象与加密缩略图。'**
  String get storage_note;

  /// 存储分析页右下角的刷新文字按钮（TextButton.icon，配刷新图标），重新计算 vault 目录占盘。
  ///
  /// In zh, this message translates to:
  /// **'刷新'**
  String get storage_refresh;

  /// 伪装壳页（disguise_page）AppBar 标题。18 号粗体。
  ///
  /// In zh, this message translates to:
  /// **'伪装壳'**
  String get disguise_title;

  /// 伪装壳页顶部说明段（12.5 号次级灰字），交代三点：离线内置、先预览后切换、切换不影响数据。语气：安抚 + 说明。
  ///
  /// In zh, this message translates to:
  /// **'选择桌面图标与名称。所有图标都已内置在本机，不联网；点击任意应用可先预览，确认后才会切换。切换期间原入口隐藏，数据与保险箱不受影响。'**
  String get disguise_intro;

  /// 伪装壳页顶部「当前使用」卡片中当前入口名上方的小标签（11.5 号灰色粗体）。
  ///
  /// In zh, this message translates to:
  /// **'当前使用'**
  String get disguise_current_label;

  /// 「当前使用」卡片在尚未读到当前伪装 id 时显示的占位文字（替代入口名）。
  ///
  /// In zh, this message translates to:
  /// **'读取中…'**
  String get disguise_loading;

  /// 「当前使用」卡片右侧的文字按钮，打开当前伪装的预览对话框。语气：中性动作。
  ///
  /// In zh, this message translates to:
  /// **'预览'**
  String get disguise_preview;

  /// 伪装壳页搜索框（TextField）的占位提示，说明可按应用名或包名搜索。包名为技术概念，保持「包名」中文说法，英文 package name。
  ///
  /// In zh, this message translates to:
  /// **'搜索应用名称或包名'**
  String get disguise_search_hint;

  /// 搜索框有内容时右侧清除按钮的 tooltip（无障碍提示）。
  ///
  /// In zh, this message translates to:
  /// **'清空搜索'**
  String get disguise_search_clear;

  /// 默认伪装入口（未启用伪装）在「当前使用」卡片与预览对话框中的副标题。间隔点「·」；「密盾」为本应用中文名，英文侧用产品英文名 CipherShield。
  ///
  /// In zh, this message translates to:
  /// **'默认入口 · 密盾'**
  String get disguise_default_subtitle;

  /// 选中 10 个内置通用图标之一时预览对话框与「当前使用」卡片的副标题。
  ///
  /// In zh, this message translates to:
  /// **'内置形象'**
  String get disguise_builtin_subtitle;

  /// 当前伪装 id 既非默认也查不到对应内置壳/应用时的兜底副标题（正常不应出现）。
  ///
  /// In zh, this message translates to:
  /// **'当前伪装入口'**
  String get disguise_current_fallback;

  /// 切换伪装成功后的 SnackBar。name 为切换后的入口显示名（可能是应用名或内置壳名，作为数据插值传入，不翻译其内容）。
  ///
  /// In zh, this message translates to:
  /// **'桌面图标已切换为「{name}」，桌面入口可能稍后刷新'**
  String disguise_switched_snack(Object name);

  /// 切换伪装失败时的 SnackBar，括号内说明平台限制。Android 为平台名保持原样。
  ///
  /// In zh, this message translates to:
  /// **'切换失败（仅 Android 支持）'**
  String get disguise_switch_failed;

  /// 伪装壳页第一段的分节标题（16 号粗体），右侧跟随数量（disguise_count）。
  ///
  /// In zh, this message translates to:
  /// **'默认与内置入口'**
  String get disguise_section_builtin;

  /// 「默认与内置入口」分节标题右侧的数量尾缀：内置壳数 + 1（默认入口）。count 为 int。英文侧用 entries 复数补充名词。
  ///
  /// In zh, this message translates to:
  /// **'{count,plural, =0{0 个} other{{count} 个}}'**
  String disguise_count(num count);

  /// 伪装壳页未搜索时的分节标题：306 个真实应用图标网格区。注意 306 是动态数量（trailing 用数字显示），本 key 只是标题文案。
  ///
  /// In zh, this message translates to:
  /// **'内置形象'**
  String get disguise_section_apps;

  /// 伪装壳页搜索关键词非空时替代「真实应用图标」的分节标题。
  ///
  /// In zh, this message translates to:
  /// **'搜索结果'**
  String get disguise_section_results;

  /// 搜索无结果时的空态文案（配 search_off 图标）。query 为用户输入的关键词（用户输入内容，作为数据插值传入）。
  ///
  /// In zh, this message translates to:
  /// **'没有匹配「{query}」的应用'**
  String disguise_search_empty(Object query);

  /// 搜索无结果时的次级引导小字，给出搜索示例。「晨光」为内置形象名示例，app001 为合成包名片段保持原样。
  ///
  /// In zh, this message translates to:
  /// **'试试形象名称或包名的一部分，例如「晨光」或 app001'**
  String get disguise_search_empty_hint;

  /// 预览确认对话框顶部的小标题（12 号粗体、带字距的灰色标签）。
  ///
  /// In zh, this message translates to:
  /// **'伪装壳预览'**
  String get disguise_preview_title;

  /// 预览对话框右上角的绿色状态徽标：该入口正是当前生效的伪装。
  ///
  /// In zh, this message translates to:
  /// **'使用中'**
  String get disguise_in_use;

  /// 预览对话框中部的说明框文字（浅灰底圆角框），告知确认后的变化与不受影响的范围。语气：风险告知。
  ///
  /// In zh, this message translates to:
  /// **'确认后桌面图标与名称会变为上方预览，原桌面入口将隐藏。当前打开的页面、数据和保险箱不受影响。'**
  String get disguise_confirm_note;

  /// 预览对话框确认按钮在该入口已是当前伪装时的替代文字（此时按钮置灰不可点）。与徽标「使用中」（disguise_in_use）是不同文案，分别定义。
  ///
  /// In zh, this message translates to:
  /// **'当前使用中'**
  String get disguise_confirm_current;

  /// 预览对话框确认按钮（FilledButton）的正常文字，点击后真正切换 activity-alias。语气：确认动作。
  ///
  /// In zh, this message translates to:
  /// **'使用此图标与名称'**
  String get disguise_confirm_use;

  /// 解锁/导出备份时主密码错误的 lastError（VaultController.kErrBadPassword，锁屏页与导出弹层显示）。数据层，gL10n 模式（无 context，gL10n?.data_err_bad_password ?? '密码错误'）。
  ///
  /// In zh, this message translates to:
  /// **'密码错误'**
  String get data_err_bad_password;

  /// 连续失败达阈值被锁定后的 lastError（kErrLocked，锁屏页显示，安抚语气：数据未被删除）。数据层，gL10n 模式。
  ///
  /// In zh, this message translates to:
  /// **'尝试次数过多，账户已锁定，请用恢复密钥重置。数据未被删除。'**
  String get data_err_fail_locked;

  /// vault.meta 结构/版本错误的 lastError（kErrMeta，解锁与设置胁迫/删除密码等多处复用）。数据层，gL10n 模式。
  ///
  /// In zh, this message translates to:
  /// **'保险箱元数据异常或版本不受支持，请用恢复密钥恢复。'**
  String get data_err_meta;

  /// 硬件密钥缺失的 lastError（kErrHardwareMissing，HardwareKeyErrorKind.missing）。数据层，gL10n 模式。
  ///
  /// In zh, this message translates to:
  /// **'本机硬件密钥不存在或已失效，无法用主密码解锁。请用恢复密钥重置主密码并重新绑定本机（数据不会丢失）。'**
  String get data_err_hardware_missing;

  /// 恢复重置流程中硬件密钥缺失的 lastError（kErrHardwareMissing + kErrRecoveryOnlyHint 拼接整体入 arb，禁止代码拼接）。数据层，gL10n 模式。
  ///
  /// In zh, this message translates to:
  /// **'本机硬件密钥不存在或已失效，无法用主密码解锁。请用恢复密钥重置主密码并重新绑定本机（数据不会丢失）。当前可先用恢复密钥进入并导出数据。'**
  String get data_err_hardware_missing_recovery;

  /// 硬件密钥不匹配的 lastError（kErrHardwareInvalid，CbxHardwareMismatch）。数据层，gL10n 模式。
  ///
  /// In zh, this message translates to:
  /// **'本机硬件密钥与保险箱不匹配，无法用主密码解锁。请用恢复密钥重置主密码并重新绑定本机。'**
  String get data_err_hardware_invalid;

  /// 恢复重置流程中硬件密钥不匹配的 lastError（kErrHardwareInvalid + 恢复提示整体入 arb）。数据层，gL10n 模式。
  ///
  /// In zh, this message translates to:
  /// **'本机硬件密钥与保险箱不匹配，无法用主密码解锁。请用恢复密钥重置主密码并重新绑定本机。当前可先用恢复密钥进入并导出数据。'**
  String get data_err_hardware_invalid_recovery;

  /// 硬件密钥服务暂不可用的 lastError（kErrHardwareUnavailable，含 channelUnavailable 兜底）。数据层，gL10n 模式。
  ///
  /// In zh, this message translates to:
  /// **'本机硬件密钥服务暂时不可用，请稍后重试；若持续失败，请用恢复密钥重置主密码。'**
  String get data_err_hardware_unavailable;

  /// 恢复重置流程中硬件服务不可用的 lastError（kErrHardwareUnavailable + 恢复提示整体入 arb）。数据层，gL10n 模式。
  ///
  /// In zh, this message translates to:
  /// **'本机硬件密钥服务暂时不可用，请稍后重试；若持续失败，请用恢复密钥重置主密码。当前可先用恢复密钥进入并导出数据。'**
  String get data_err_hardware_unavailable_recovery;

  /// 新建 v2 库时 createSecret 失败的 lastError/StateError（kErrCreateHardware，创建向导显示）。数据层，gL10n 模式。
  ///
  /// In zh, this message translates to:
  /// **'无法创建本机硬件密钥（Keystore 不可用），未创建保险箱；请重启设备后重试。'**
  String get data_err_create_hardware;

  /// 新建保险箱兜底失败的 lastError（VaultController.createVault catch 分支，创建向导显示）。数据层，gL10n 模式。
  ///
  /// In zh, this message translates to:
  /// **'创建保险箱失败，未写入任何数据；请重试。'**
  String get data_create_vault_failed;

  /// v2 解锁结构/会话异常的 lastError（_unlockV2 的 CbxException 分支）；code 为 Rust 错误码（数字，非密钥材料）。数据层，gL10n 模式。
  ///
  /// In zh, this message translates to:
  /// **'解锁失败（{code}），请用恢复密钥恢复。'**
  String data_unlock_failed_code(Object code);

  /// 未解锁时调用 setDuressPassword 的 lastError（安全设置页显示）。数据层，gL10n 模式。
  ///
  /// In zh, this message translates to:
  /// **'仅解锁状态可设置胁迫密码'**
  String get data_duress_not_unlocked;

  /// 胁迫密码长度不足的 lastError（setDuressPassword）；length 为 kMinDuressPasswordLength 最小位数。数据层，gL10n 模式。
  ///
  /// In zh, this message translates to:
  /// **'胁迫密码至少 {length} 位'**
  String data_duress_min_length(Object length);

  /// 胁迫密码与主密码/删除密码重复的 lastError（CbxPolicyViolation，安全设置页显示）。数据层，gL10n 模式。
  ///
  /// In zh, this message translates to:
  /// **'胁迫密码不能与主密码或删除密码相同'**
  String get data_duress_conflict;

  /// 设置胁迫/删除密码时 CbxException 的 lastError（code 为 Rust 错误码）；胁迫与删除两处共用一个 key。数据层，gL10n 模式。
  ///
  /// In zh, this message translates to:
  /// **'设置失败（{code}）'**
  String data_set_failed_code(Object code);

  /// 设置胁迫/删除密码未知异常的 lastError 兜底；两处共用一个 key。数据层，gL10n 模式。
  ///
  /// In zh, this message translates to:
  /// **'设置失败'**
  String get data_set_failed;

  /// 未解锁时调用 setDeletePassword 的 lastError（安全设置页显示）。数据层，gL10n 模式。
  ///
  /// In zh, this message translates to:
  /// **'仅解锁状态可设置删除密码'**
  String get data_delete_not_unlocked;

  /// 删除密码长度不足的 lastError（setDeletePassword）；length 为最小位数。数据层，gL10n 模式。
  ///
  /// In zh, this message translates to:
  /// **'删除密码至少 {length} 位'**
  String data_delete_min_length(Object length);

  /// 删除密码与主密码/胁迫密码重复的 lastError（CbxPolicyViolation）。数据层，gL10n 模式。
  ///
  /// In zh, this message translates to:
  /// **'删除密码不能与主密码或胁迫密码相同'**
  String get data_delete_conflict;

  /// 未解锁时调用 clearDeletePassword 的 lastError。数据层，gL10n 模式。
  ///
  /// In zh, this message translates to:
  /// **'仅解锁状态可清除删除密码'**
  String get data_delete_clear_not_unlocked;

  /// 清除胁迫/删除密码时 CbxException 的 lastError（code 为 Rust 错误码）；两处共用一个 key。数据层，gL10n 模式。
  ///
  /// In zh, this message translates to:
  /// **'关闭失败（{code}）'**
  String data_close_failed_code(Object code);

  /// 清除胁迫/删除密码未知异常的 lastError 兜底；两处共用一个 key。数据层，gL10n 模式。
  ///
  /// In zh, this message translates to:
  /// **'关闭失败'**
  String get data_close_failed;

  /// 未解锁时调用 clearDuressPassword 的 lastError。数据层，gL10n 模式。
  ///
  /// In zh, this message translates to:
  /// **'仅解锁状态可清除胁迫密码'**
  String get data_duress_clear_not_unlocked;

  /// 恢复密钥校验失败的 lastError（unlockWithRecovery 与 recoverAndResetPassword 共用，恢复页显示）。数据层，gL10n 模式。
  ///
  /// In zh, this message translates to:
  /// **'恢复密钥无效'**
  String get data_recovery_key_invalid;

  /// unlockWithRecovery 的 CbxException lastError（code 为 Rust 错误码）。数据层，gL10n 模式。
  ///
  /// In zh, this message translates to:
  /// **'恢复失败（{code}）'**
  String data_recovery_failed_code(Object code);

  /// recoverAndResetPassword 第一步验恢复密钥的结构异常 lastError（恢复页显示，提示检查备份）。数据层，gL10n 模式。
  ///
  /// In zh, this message translates to:
  /// **'恢复失败（{code}），请确认备份/元数据未损坏。'**
  String data_recovery_failed_meta(Object code);

  /// recoverAndResetPassword 未知异常的 lastError 兜底（恢复页显示）。数据层，gL10n 模式。
  ///
  /// In zh, this message translates to:
  /// **'恢复失败，请重试。'**
  String get data_recovery_failed_retry;

  /// 恢复重置/改密时新密码命中 duress/delete 的 lastError（CbxPolicyViolation，恢复页与改密弹层显示）。数据层，gL10n 模式。
  ///
  /// In zh, this message translates to:
  /// **'新主密码不能与胁迫密码或删除密码相同'**
  String get data_reset_password_conflict;

  /// recoverAndResetPassword 重置主密码 CbxException 的 lastError（code 为 Rust 错误码）。数据层，gL10n 模式。
  ///
  /// In zh, this message translates to:
  /// **'重置失败（{code}），原数据未变，请重试。'**
  String data_reset_failed_code(Object code);

  /// 恢复重置后 meta 原子写失败的 lastError（恢复页显示，强调原数据未变）。数据层，gL10n 模式。
  ///
  /// In zh, this message translates to:
  /// **'重置失败：无法写入保险箱元数据，原数据未变，请重试。'**
  String get data_reset_failed_write_meta;

  /// 未解锁时调用 changePassword 的 lastError（改密弹层显示）。数据层，gL10n 模式。
  ///
  /// In zh, this message translates to:
  /// **'仅解锁状态可修改主密码'**
  String get data_change_password_not_unlocked;

  /// changePassword 与 validatePasswordChange 中新旧密码相同的错误文案（改密弹层内联显示）。数据层，gL10n 模式。
  ///
  /// In zh, this message translates to:
  /// **'新密码与原密码相同（拒绝，换一个新密码）'**
  String get data_new_password_same_as_old;

  /// 改密时旧密码错误（含命中 duress/delete）的 lastError（changePassword，改密弹层显示）。数据层，gL10n 模式。
  ///
  /// In zh, this message translates to:
  /// **'原密码错误'**
  String get data_old_password_wrong;

  /// changePassword 的 CbxException lastError（code 为 Rust 错误码）。数据层，gL10n 模式。
  ///
  /// In zh, this message translates to:
  /// **'修改失败（{code}）'**
  String data_change_failed_code(Object code);

  /// changePassword 未知异常的 lastError 兜底。数据层，gL10n 模式。
  ///
  /// In zh, this message translates to:
  /// **'修改失败'**
  String get data_change_failed;

  /// 未解锁时调用 exportUnboundMeta 的 lastError 与 StateError（备份导出流程显示）。数据层，gL10n 模式。
  ///
  /// In zh, this message translates to:
  /// **'仅解锁状态可导出备份'**
  String get data_export_not_unlocked;

  /// exportUnboundMeta 空主密码的 lastError（备份导出弹层显示）；与 password_policy 的「请输入主密码」同文案，lead 合并时注意同义复用。数据层，gL10n 模式。
  ///
  /// In zh, this message translates to:
  /// **'请输入主密码'**
  String get data_enter_master_password;

  /// meta_tag 校验 mismatch 时写入 startupTamperWarning 的顶部红条文案（首页显示，启动期只告警一次）。数据层，gL10n 模式。
  ///
  /// In zh, this message translates to:
  /// **'保险箱元数据完整性校验异常：文件可能被修改，已记录安全日志'**
  String get data_integrity_warning;

  /// validatePasswordChange 纯函数：改密弹层原密码为空的内联错误。数据层，gL10n 模式。
  ///
  /// In zh, this message translates to:
  /// **'请输入原密码'**
  String get data_enter_old_password;

  /// validatePasswordChange 纯函数：改密弹层新密码为空的内联错误；与 password_policy 按 label 生成的「请输入新密码」同文案，lead 合并时注意同义复用。数据层，gL10n 模式。
  ///
  /// In zh, this message translates to:
  /// **'请输入新密码'**
  String get data_enter_new_password;

  /// validatePasswordChange 纯函数：两次输入新密码不一致的内联错误（改密弹层/创建向导显示）。数据层，gL10n 模式。
  ///
  /// In zh, this message translates to:
  /// **'两次输入的新密码不一致'**
  String get data_password_mismatch;

  /// KdfTier.standard 的档位显示名（m=256MiB/t=4/p=2，SetupPage 推荐档）；创建向导 UI 标题为「标准档（推荐）」，合并时注意与 setup 分片同义复用。数据层，gL10n 模式。
  ///
  /// In zh, this message translates to:
  /// **'标准档'**
  String get data_kdf_tier_standard;

  /// KdfTier.low 的档位显示名（m=32MiB/t=3/p=1，低配设备档）；与创建向导标题「低配档」同文案，合并时注意同义复用。数据层，gL10n 模式。
  ///
  /// In zh, this message translates to:
  /// **'低配档'**
  String get data_kdf_tier_low;

  /// LibraryState.error：index.enc 读取/解密/解析失败原因，首页兜底视图 _LibraryLoadErrorView 直接展示；detail 为异常 toString。数据层，gL10n 模式。
  ///
  /// In zh, this message translates to:
  /// **'索引读取失败：{detail}'**
  String data_index_load_failed(Object detail);

  /// _ensureWritable 守卫：未持会话句柄时写索引抛出的 StateError，被回收站等 UI 捕获后以 SnackBar 显示。数据层，gL10n 模式。
  ///
  /// In zh, this message translates to:
  /// **'保险库未解锁：拒绝写入索引'**
  String get data_index_write_locked;

  /// _ensureWritable 守卫：索引未加载完成时写索引抛出的 StateError，被 UI 捕获后显示。数据层，gL10n 模式。
  ///
  /// In zh, this message translates to:
  /// **'索引尚未加载完成：拒绝写入索引'**
  String get data_index_write_not_loaded;

  /// createAlbum 空名兜底的相簿显示名（相簿列表展示）；与 album 分片可能的同文案 key 合并时注意同义复用。数据层，gL10n 模式。
  ///
  /// In zh, this message translates to:
  /// **'未命名相簿'**
  String get data_album_unnamed;

  /// 启动自检 tamper 状态 invalid 时 startupTamperWarningFor 返回的顶部红条文案（首页显示）；设置页有「重置防篡改保护」入口，措辞保持一致。数据层，gL10n 模式。
  ///
  /// In zh, this message translates to:
  /// **'防篡改状态校验失败（可能被修改、损坏或密钥丢失）：环境提示计数已暂停，密码解锁不受影响；请在设置中重置防篡改保护'**
  String get data_tamper_state_invalid;

  /// 启动自检 tamper 状态 unavailable 时的顶部红条文案（首页显示）。数据层，gL10n 模式。
  ///
  /// In zh, this message translates to:
  /// **'防篡改状态暂时无法校验（系统密钥服务不可用）：环境提示计数已暂停，密码解锁不受影响；请稍后重启或重置防篡改保护'**
  String get data_tamper_state_unavailable;

  /// 环境类命中告警且提示状态落盘失败时的顶部红条（startupTamperWarningFor）；signature 为环境命中组合摘要（如 env:root+env:emulator，技术摘要原样传入）。数据层，gL10n 模式。
  ///
  /// In zh, this message translates to:
  /// **'环境提示（{signature}）：检测到可疑环境特征（如 root/调试/模拟器），结果仅供参考，不保证 100% 准确；本次未能写入提示状态，不影响密码解锁与数据'**
  String data_tamper_env_warn_persist_failed(Object signature);

  /// 同类环境特征连续 2 次及以上冷启动命中的顶部红条文案（strikes>=2 分支）；signature 同上。数据层，gL10n 模式。
  ///
  /// In zh, this message translates to:
  /// **'环境提示（{signature}）：多次冷启动（2 次及以上）检测到同类环境特征；结果仅供参考，不保证 100% 准确，不影响密码解锁与数据'**
  String data_tamper_env_warn_repeat(Object signature);

  /// 环境类命中普通告警的顶部红条文案（warn 主分支，仅提醒绝不销毁）；signature 同上。数据层，gL10n 模式。
  ///
  /// In zh, this message translates to:
  /// **'环境提示（{signature}）：检测到可疑环境特征（如 root/调试/模拟器）；结果仅供参考，不保证 100% 准确，不影响密码解锁与数据'**
  String data_tamper_env_warn(Object signature);

  /// 干净启动清零提示计数落盘失败时的顶部红条文案（startupTamperWarningFor persistFailed 分支）。数据层，gL10n 模式。
  ///
  /// In zh, this message translates to:
  /// **'环境提示状态更新失败：本次未能清除提示计数；不影响密码解锁或保险库数据；如重启后仍出现，请在设置中重置防篡改保护'**
  String get data_tamper_clear_persist_failed;

  /// 批量导入进度弹窗的阶段标题（import_progress.dart：ImportPhase.preparing → ImportProgress.title，界面进度对话框顶部）。数据层，gL10n 模式。与其余三个导入阶段 key 保持同句式（「正在…」）。
  ///
  /// In zh, this message translates to:
  /// **'正在准备导入'**
  String get data_import_phase_preparing;

  /// 批量导入进度弹窗的阶段标题（ImportPhase.reading → title），逐文件读取并加密写入时显示。数据层，gL10n 模式。句式与其它导入阶段一致。
  ///
  /// In zh, this message translates to:
  /// **'正在加密导入'**
  String get data_import_phase_reading;

  /// 批量导入进度弹窗的阶段标题（ImportPhase.thumbnails → title），批量生成缩略图阶段显示。数据层，gL10n 模式。句式与其它导入阶段一致。
  ///
  /// In zh, this message translates to:
  /// **'正在生成缩略图'**
  String get data_import_phase_thumbnails;

  /// 批量导入进度弹窗的阶段标题（ImportPhase.indexing → title），写索引收尾阶段显示。数据层，gL10n 模式。句式与其它导入阶段一致。
  ///
  /// In zh, this message translates to:
  /// **'正在写入保险箱索引'**
  String get data_import_phase_indexing;

  /// SAF 目录导入（saf_import.dart）结果 errors 列表条目，随导入结果对话框展示给用户。manifest.sha256 是清单文件名（技术名词，各语言保持原样）。数据层，gL10n 模式。语气：失败告知，说明已隔离全部文件、未导入。
  ///
  /// In zh, this message translates to:
  /// **'manifest.sha256 为空或无法解析：已隔离全部文件，未导入任何内容'**
  String get data_import_manifest_empty;

  /// SAF 目录导入结果 errors 条目：清单读取/解码/解析抛错时追加。error 为异常 toString() 原样传入（占位符中英同名）。manifest.sha256 各语言保持原样。数据层，gL10n 模式。语气：fail-closed 失败告知。
  ///
  /// In zh, this message translates to:
  /// **'manifest.sha256 读取或解析失败（{error}）：已隔离全部文件，未导入任何内容'**
  String data_import_manifest_failed(Object error);

  /// 明文导出（export_service.dart）抛出的 ExportException 消息，显示在导出弹层错误区：开启「导出时剥离 EXIF」且 JPEG 超过解码上限时抛出。mb 为解码上限整数 MB（占位符中英同名）。语气：失败+指引（关闭该设置后重试）。数据层，gL10n 模式。
  ///
  /// In zh, this message translates to:
  /// **'图片过大（超过 {mb} MB），无法在内存中安全剥离 EXIF。请关闭设置「导出时剥离 EXIF」后重试。'**
  String data_export_exif_too_large(Object mb);

  /// 明文导出进度 stage 文案（ExportProgress.stage，导出进度条旁显示）：JPEG 解码与 EXIF 剥离开始。数据层，gL10n 模式。语气：进行中，句末省略号，与其它 stage 文案一致。
  ///
  /// In zh, this message translates to:
  /// **'正在处理图片并剥离 EXIF…'**
  String get data_export_exif_processing;

  /// 明文导出抛出的 ExportException：JPEG 无法解码导致剥离 EXIF 失败、导出已取消，显示在导出弹层错误区。语气：失败告知+补救指引。数据层，gL10n 模式。
  ///
  /// In zh, this message translates to:
  /// **'该 JPEG 图片无法解码，已取消导出（关闭「导出时剥离 EXIF」后可原样导出）。'**
  String get data_export_exif_undecodable;

  /// 明文导出进度 stage 文案：EXIF 已剥离、正在分块写入目标流。数据层，gL10n 模式。语气：进行中，句末省略号。
  ///
  /// In zh, this message translates to:
  /// **'已剥离 EXIF，正在写入…'**
  String get data_export_exif_writing;

  /// 明文导出返回的 warning 字符串（导出结果旁的提示条）：非 JPEG 图片开启剥离时按原格式导出。语气：中性提示，非错误。数据层，gL10n 模式。
  ///
  /// In zh, this message translates to:
  /// **'仅 JPEG 图片支持自动剥离 EXIF；当前图片按原格式导出。'**
  String get data_export_exif_non_jpeg_warning;

  /// 备份文件导出（backup_export.dart：copyBackupToSink）失败抛出的 BackupExportException，显示在备份页状态区/SnackBar。error 为原异常 toString()（占位符中英同名）。数据层，gL10n 模式。与其它「导出失败：」条目保持同前缀句式。
  ///
  /// In zh, this message translates to:
  /// **'导出失败：写入目标中断（未完成文件已清理）：{error}'**
  String data_backup_export_interrupted(Object error);

  /// 备份导出入口检查（exportBackupFile）：源备份文件不存在时抛出。数据层，gL10n 模式。句式与其它「导出失败：」条目一致。
  ///
  /// In zh, this message translates to:
  /// **'导出失败：备份文件不存在（可能已被删除）'**
  String get data_backup_export_file_missing;

  /// 备份导出：系统保存位置选择器（SAF ACTION_CREATE_DOCUMENT）打开失败时抛出。error 为原异常 toString()。数据层，gL10n 模式。语气：失败告知+具体原因。
  ///
  /// In zh, this message translates to:
  /// **'导出失败：无法打开系统保存位置选择器：{error}'**
  String data_backup_export_picker_failed(Object error);

  /// 备份导出：为选中目标创建写入 sink 失败时抛出。error 为原异常 toString()。数据层，gL10n 模式。语气：失败告知+具体原因。
  ///
  /// In zh, this message translates to:
  /// **'导出失败：无法打开导出目标：{error}'**
  String data_backup_export_open_failed(Object error);

  /// 部分自选加密导出（partial_export.dart）入口校验：未选任何条目时抛 PartialExportException，显示在导出弹层错误区。数据层，gL10n 模式。语气：直接的失败告知。
  ///
  /// In zh, this message translates to:
  /// **'没有选中任何条目'**
  String get data_export_partial_empty;

  /// 部分导出转加密阶段：源对象文件缺失时抛出、导出取消。fileName 为条目文件名原样传入（占位符中英同名）。数据层，gL10n 模式。语气：失败+已取消。
  ///
  /// In zh, this message translates to:
  /// **'对象缺失，已取消导出：{fileName}'**
  String data_export_partial_object_missing(Object fileName);

  /// 部分导出转加密阶段：转加密明文 SHA-256 与索引记录不符（源对象损坏/被篡改）时抛出、导出取消。fileName 为条目文件名。数据层，gL10n 模式。语气：失败+已取消，宁可取消不产出坏包。
  ///
  /// In zh, this message translates to:
  /// **'源对象校验不符，已取消导出：{fileName}'**
  String data_export_partial_verify_failed(Object fileName);

  /// 部分导出兜底 catch：其它未分类错误包一层后抛出，显示在导出弹层错误区。error 为原异常 toString()。数据层，gL10n 模式。与其它「导出失败：」句式一致。
  ///
  /// In zh, this message translates to:
  /// **'导出失败：{error}'**
  String data_export_partial_failed(Object error);

  /// 智能相簿显示名（smart_albums.dart kSmartAlbums，相册顶部筛选胶囊/智能相簿列表用）。数据层，gL10n 模式。「30」为阿拉伯数字原样保留；与胶囊筛选同词保持一致。
  ///
  /// In zh, this message translates to:
  /// **'最近30天'**
  String get data_smart_album_recent30;

  /// 智能相簿「截图」显示名；胶囊条件/预设的「截图」（capsules.dart）文案完全相同，同义复用本 key，勿另建。数据层，gL10n 模式。
  ///
  /// In zh, this message translates to:
  /// **'截图'**
  String get data_smart_album_screenshots;

  /// 智能相簿「相机」显示名；胶囊条件/预设的「相机」（capsules.dart）同义复用本 key，勿另建。数据层，gL10n 模式。
  ///
  /// In zh, this message translates to:
  /// **'相机'**
  String get data_smart_album_camera;

  /// 智能相簿「下载」显示名；胶囊条件/预设的「下载」（capsules.dart）同义复用本 key，勿另建。数据层，gL10n 模式。
  ///
  /// In zh, this message translates to:
  /// **'下载'**
  String get data_smart_album_downloads;

  /// 相册顶部预设胶囊「全部」的展示名（capsules.dart kCapsulePresets，id='all'，无筛选谓词恒通过）。数据层，gL10n 模式。语气：中性筛选标签。
  ///
  /// In zh, this message translates to:
  /// **'全部'**
  String get data_capsule_all;

  /// 胶囊展示名「收藏」：预设（id='favorite'）与条件展示名（kCapsuleConditionLabels[favorite]）两处文案完全相同，同义复用本 key。数据层，gL10n 模式。
  ///
  /// In zh, this message translates to:
  /// **'收藏'**
  String get data_capsule_favorite;

  /// 胶囊展示名「未收藏」：预设（id='unfavorite'）与条件 unfavorite 共用本 key。数据层，gL10n 模式。
  ///
  /// In zh, this message translates to:
  /// **'未收藏'**
  String get data_capsule_unfavorite;

  /// 胶囊展示名「收件箱」：预设（id='inbox'）与条件 inbox 共用本 key。数据层，gL10n 模式。
  ///
  /// In zh, this message translates to:
  /// **'收件箱'**
  String get data_capsule_inbox;

  /// 胶囊展示名「未整理」：预设（id='unsorted'）与条件 unsorted 共用本 key。数据层，gL10n 模式。
  ///
  /// In zh, this message translates to:
  /// **'未整理'**
  String get data_capsule_unsorted;

  /// 胶囊展示名「大文件」：预设（id='large'）与条件 large 共用本 key（阈值取设置里的大文件阈值）。数据层，gL10n 模式。
  ///
  /// In zh, this message translates to:
  /// **'大文件'**
  String get data_capsule_large;

  /// 胶囊展示名「最近添加」：预设（id='recent'）与条件 recentImport（7 天内导入）共用本 key。数据层，gL10n 模式。
  ///
  /// In zh, this message translates to:
  /// **'最近添加'**
  String get data_capsule_recent_import;

  /// 胶囊展示名「上个月」：预设（id='lastMonth'）与条件 lastMonth（拍摄于上个自然月）共用本 key。数据层，gL10n 模式。
  ///
  /// In zh, this message translates to:
  /// **'上个月'**
  String get data_capsule_last_month;

  /// 胶囊编辑面板行副标题：「全部」预设的条件摘要（capsules.dart presetSummary）。数据层，gL10n 模式。语气：说明性副标题。
  ///
  /// In zh, this message translates to:
  /// **'显示全部条目'**
  String get data_capsule_summary_all;

  /// 胶囊条件摘要（capsuleConditionSummary[favorite]，编辑面板行副标题）。数据层，gL10n 模式。与其它条件摘要保持同句式（「…的条目」）。
  ///
  /// In zh, this message translates to:
  /// **'仅收藏的条目'**
  String get data_capsule_summary_favorite;

  /// 胶囊条件摘要（capsuleConditionSummary[unfavorite]，编辑面板行副标题）。数据层，gL10n 模式。句式与其它条件摘要一致。
  ///
  /// In zh, this message translates to:
  /// **'未收藏的条目'**
  String get data_capsule_summary_unfavorite;

  /// 胶囊条件摘要（capsuleConditionSummary[inbox]，编辑面板行副标题）。数据层，gL10n 模式。句式与其它条件摘要一致。
  ///
  /// In zh, this message translates to:
  /// **'收件箱中的条目'**
  String get data_capsule_summary_inbox;

  /// 胶囊条件摘要（capsuleConditionSummary[unsorted]，编辑面板行副标题）：不在收件箱且未加入任何相簿。数据层，gL10n 模式。
  ///
  /// In zh, this message translates to:
  /// **'未进收件箱且未归入相簿'**
  String get data_capsule_summary_unsorted;

  /// 胶囊条件摘要（capsuleConditionSummary[large]，编辑面板行副标题）：大小 ≥ 设置页的大文件阈值。数据层，gL10n 模式。与设置页「大文件阈值」措辞呼应。
  ///
  /// In zh, this message translates to:
  /// **'大于等于设置里的大文件阈值'**
  String get data_capsule_summary_large;

  /// 胶囊条件摘要（capsuleConditionSummary[recentImport]，编辑面板行副标题）。数据层，gL10n 模式。「7」为阿拉伯数字。
  ///
  /// In zh, this message translates to:
  /// **'7 天内导入的条目'**
  String get data_capsule_summary_recent_import;

  /// 胶囊条件摘要（capsuleConditionSummary[lastMonth]，编辑面板行副标题）。数据层，gL10n 模式。
  ///
  /// In zh, this message translates to:
  /// **'拍摄于上个自然月'**
  String get data_capsule_summary_last_month;

  /// 胶囊条件摘要（capsuleConditionSummary[screenshots]，编辑面板行副标题）：匹配规则同智能相簿「截图」。数据层，gL10n 模式。斜杠为原文分隔符。
  ///
  /// In zh, this message translates to:
  /// **'文件名/路径含截图关键词（同智能相簿）'**
  String get data_capsule_summary_screenshots;

  /// 胶囊条件摘要（capsuleConditionSummary[camera]，编辑面板行副标题）：匹配规则同智能相簿「相机」。数据层，gL10n 模式。
  ///
  /// In zh, this message translates to:
  /// **'文件名/路径含相机关键词（同智能相簿）'**
  String get data_capsule_summary_camera;

  /// 胶囊条件摘要（capsuleConditionSummary[downloads]，编辑面板行副标题）：匹配规则同智能相簿「下载」。数据层，gL10n 模式。
  ///
  /// In zh, this message translates to:
  /// **'文件名/路径含下载关键词（同智能相簿）'**
  String get data_capsule_summary_downloads;

  /// 胶囊预设行副标题兜底（capsules.dart presetSummary）：预设存在但 condition 为 null 时显示。数据层，gL10n 模式。与自定义侧 data_capsule_summary_empty 措辞区分（此处为预设侧）。
  ///
  /// In zh, this message translates to:
  /// **'等同全部（无谓词）'**
  String get data_capsule_summary_no_predicate;

  /// 自定义胶囊条件摘要片段（CustomCapsule.summary）：名称关键词条件，keyword 为用户输入的关键词原样传入（占位符中英同名）。数据层，gL10n 模式。语气：中性片段，多片段以「 · 」拼接。
  ///
  /// In zh, this message translates to:
  /// **'含「{keyword}」'**
  String data_capsule_summary_keyword(Object keyword);

  /// 自定义胶囊条件摘要片段（CustomCapsule.summary）：拍摄于最近 N 天，days 为天数（占位符中英同名）。数据层，gL10n 模式。英文侧用 ICU plural 处理单复数。
  ///
  /// In zh, this message translates to:
  /// **'近 {days} 天拍摄'**
  String data_capsule_summary_days(num days);

  /// 自定义胶囊条件摘要（CustomCapsule.summary）：条件、关键词、天数、大小阈值全为空时显示。数据层，gL10n 模式。与预设侧 data_capsule_summary_no_predicate 措辞区分。
  ///
  /// In zh, this message translates to:
  /// **'无条件（等同全部）'**
  String get data_capsule_summary_empty;

  /// 图片编辑器滤镜预设显示名（image_editor_ops.dart ImageFilterPreset.original → label，滤镜选择条 chip 标签）。数据层，gL10n 模式。语气：中性档位名，与其它滤镜名风格一致。
  ///
  /// In zh, this message translates to:
  /// **'原图'**
  String get data_editor_filter_original;

  /// 图片编辑器滤镜预设显示名（ImageFilterPreset.mono → label，滤镜选择条 chip 标签）。数据层，gL10n 模式。
  ///
  /// In zh, this message translates to:
  /// **'黑白'**
  String get data_editor_filter_mono;

  /// 图片编辑器滤镜预设显示名（ImageFilterPreset.warm → label，滤镜选择条 chip 标签）。数据层，gL10n 模式。
  ///
  /// In zh, this message translates to:
  /// **'暖阳'**
  String get data_editor_filter_warm;

  /// 图片编辑器滤镜预设显示名（ImageFilterPreset.cool → label，滤镜选择条 chip 标签）。数据层，gL10n 模式。
  ///
  /// In zh, this message translates to:
  /// **'冷调'**
  String get data_editor_filter_cool;

  /// 图片编辑器滤镜预设显示名（ImageFilterPreset.film → label，滤镜选择条 chip 标签）。数据层，gL10n 模式。
  ///
  /// In zh, this message translates to:
  /// **'胶片'**
  String get data_editor_filter_film;

  /// 图片编辑器滤镜预设显示名（ImageFilterPreset.vivid → label，滤镜选择条 chip 标签）。数据层，gL10n 模式。
  ///
  /// In zh, this message translates to:
  /// **'鲜明'**
  String get data_editor_filter_vivid;

  /// 图片编辑器像素超限错误（image_editor_ops.dart ImageTooLargeException.toString，可直接展示；editorPixelLimitError 同用）。width/height 为像素宽高，mp 为实际 MP（一位小数），limit 为上限 MP，action 为被限制的操作名（保存/预览，见 data_editor_action_*）。占位符中英同名。数据层，gL10n 模式。语气：失败+操作指引。
  ///
  /// In zh, this message translates to:
  /// **'图片过大（{width}×{height}，约 {mp} MP），超过编辑器{action}上限 {limit} MP，请先缩小图片后再编辑'**
  String data_editor_image_too_large(
    Object action,
    Object height,
    Object limit,
    Object mp,
    Object width,
  );

  /// 图片编辑器解码失败抛出的 FormatException 消息（image_editor_ops.dart 多处解码路径），UI catch 后展示给用户。数据层，gL10n 模式。语气：简短失败告知。
  ///
  /// In zh, this message translates to:
  /// **'无法解码这张图片'**
  String get data_editor_decode_failed;

  /// 被限制的操作名「保存」：作为 data_editor_image_too_large 的 {action} 占位值传入（ImageTooLargeException 默认参数、editorPixelLimitError 默认值）。数据层，gL10n 模式。若主 arb 已有同义 common key，请 lead 合并复用。
  ///
  /// In zh, this message translates to:
  /// **'保存'**
  String get data_editor_action_save;

  /// 被限制的操作名「预览」：预览路径校验时作为 data_editor_image_too_large 的 {action} 占位值传入。数据层，gL10n 模式。英文侧嵌入句中用小写 preview；若主 arb 已有同义 key 请 lead 合并。
  ///
  /// In zh, this message translates to:
  /// **'预览'**
  String get data_editor_action_preview;

  /// 底部四 Tab 第 1 项标签（home_shell DsBarItem），同时复用为图片页顶部大标题（23 号加粗，计数行上方）。语气：短名词。
  ///
  /// In zh, this message translates to:
  /// **'图片'**
  String get home_tab_image;

  /// 底部四 Tab 第 2 项标签，同时复用为视频页顶部大标题。语气：短名词。
  ///
  /// In zh, this message translates to:
  /// **'视频'**
  String get home_tab_video;

  /// 底部四 Tab 第 3 项标签，同时复用为文件页顶部大标题（28 号加粗，计数行左侧）。语气：短名词。
  ///
  /// In zh, this message translates to:
  /// **'文件'**
  String get home_tab_file;

  /// 底部四 Tab 第 4 项标签，同时复用为设置 Tab（含诱饵态设置 Tab）顶部大标题。语气：短名词。与设置页内部各 settings_ 标题区分，勿混用。
  ///
  /// In zh, this message translates to:
  /// **'设置'**
  String get home_tab_settings;

  /// 图片/视频页顶部命令条「排序」胶囊按钮 label（也是其 Tooltip），以及点开后底部弹层的标题（17 号加粗）。两处同文案共用一个 key。语气：动作按钮 + 弹层标题。
  ///
  /// In zh, this message translates to:
  /// **'排序'**
  String get home_sort_title;

  /// 图片页顶部命令条「相簿」胶囊按钮 label（进入相簿总览页），仅图片 Tab 显示，视频 Tab 不显示。语气：动作按钮。与 album_ 分片的相簿相关文案用词保持一致。
  ///
  /// In zh, this message translates to:
  /// **'相簿'**
  String get home_header_album;

  /// 图片/视频页顶部命令条多选入口胶囊 label（未进入多选时显示；进入多选后同一按钮换成 common_done「完成」）。语气：动作按钮。
  ///
  /// In zh, this message translates to:
  /// **'选择'**
  String get home_header_select;

  /// 图片页搜索框（DsSearchField）占位提示；与视频页提示仅「图片/视频」一词不同。语气：中性操作提示。
  ///
  /// In zh, this message translates to:
  /// **'搜索图片文件名或备注'**
  String get home_search_images_hint;

  /// 视频页搜索框占位提示。语气：中性操作提示。
  ///
  /// In zh, this message translates to:
  /// **'搜索视频文件名或备注'**
  String get home_search_videos_hint;

  /// 文件页搜索框占位提示（无媒体类型限定词）。语气：中性操作提示。
  ///
  /// In zh, this message translates to:
  /// **'搜索文件名或备注'**
  String get home_search_files_hint;

  /// 文件页搜索无结果空态的按钮文案（清空当前搜索词）。语气：动作按钮。
  ///
  /// In zh, this message translates to:
  /// **'清空搜索'**
  String get home_search_clear;

  /// 文件页搜索有词但无结果时的空态标题（搜索图标）。语气：状态说明。
  ///
  /// In zh, this message translates to:
  /// **'没有匹配的文件'**
  String get home_search_no_match_title;

  /// 文件页搜索无结果空态正文；query 为用户当前搜索词（原文用「」包住）。语气：状态说明，回显用户输入。
  ///
  /// In zh, this message translates to:
  /// **'没有文件名或备注包含「{query}」的文件。'**
  String home_search_no_match_message(Object query);

  /// 图片/视频页与文件页标题下方的计数副行：条目数 · 总字节数。count 为 int 条目数，size 为已格式化字节串（如 12.3 MB，单位技术词不翻译）。中英都用 ICU plural 保证生成签名一致。
  ///
  /// In zh, this message translates to:
  /// **'{count,plural, other{{count} 项}} · {size}'**
  String home_count_size(num count, Object size);

  /// 时间轴年份分组头与日期分组头右侧的条目计数（小号灰字）。count 为 int；与 home_count_size 的计数段同文案，但因后缀不同拆为独立 key。
  ///
  /// In zh, this message translates to:
  /// **'{count,plural, other{{count} 项}}'**
  String home_count_items(num count);

  /// 排序弹层「字段」分组小标题（12.5 号次级灰字），下方一排筛选胶囊。语气：分组标签。
  ///
  /// In zh, this message translates to:
  /// **'字段'**
  String get home_sort_field_label;

  /// 排序弹层「方向」分组小标题，位于字段胶囊组下方。语气：分组标签。
  ///
  /// In zh, this message translates to:
  /// **'方向'**
  String get home_sort_direction_label;

  /// 排序弹层字段胶囊「日期」（sortField='date' 的显示名）。enum 档位显示名，语气：中性名词。
  ///
  /// In zh, this message translates to:
  /// **'日期'**
  String get home_sort_field_date;

  /// 排序弹层字段胶囊「名称」（sortField='name'）。
  ///
  /// In zh, this message translates to:
  /// **'名称'**
  String get home_sort_field_name;

  /// 排序弹层字段胶囊「大小」（sortField='size'，按字节数排序）。
  ///
  /// In zh, this message translates to:
  /// **'大小'**
  String get home_sort_field_size;

  /// 排序弹层字段胶囊「类型」（sortField='type'，按扩展名排序）。
  ///
  /// In zh, this message translates to:
  /// **'类型'**
  String get home_sort_field_type;

  /// 排序弹层方向胶囊「降序」（sortDir='desc'）。enum 显示名；与升序胶囊并排。
  ///
  /// In zh, this message translates to:
  /// **'降序'**
  String get home_sort_desc;

  /// 排序弹层方向胶囊「升序」（sortDir='asc'）。enum 显示名。
  ///
  /// In zh, this message translates to:
  /// **'升序'**
  String get home_sort_asc;

  /// 排序弹层底部说明小字（12 号三级灰字），解释查看器与网格排序联动。语气：说明性提示。
  ///
  /// In zh, this message translates to:
  /// **'查看器翻页顺序与网格当前排序/筛选结果一致。'**
  String get home_sort_viewer_hint;

  /// 首页导入入口底部弹层的标题（17 号加粗），下方是说明段与四个导入方式按钮。语气：弹层标题。
  ///
  /// In zh, this message translates to:
  /// **'导入'**
  String get home_import_title;

  /// 导入弹层标题下的说明段（13 号次级灰字）。manifest.sha256 为文件名常量，中英文均原样保留；「隔离区」与导入结果弹层的「隔离」用同一英文词 quarantine。语气：操作指引。
  ///
  /// In zh, this message translates to:
  /// **'推荐直接从系统相册/文件多选导入，App 会边读边加密写入保险箱（全程零存储权限）。也可把明文文件放入下方导入目录（可用数据线 / 文件管理拷贝）后扫描导入；若目录内有 manifest.sha256 将逐文件校验，不符的进入隔离区。'**
  String get home_import_guide;

  /// 导入弹层第一个主按钮（DsButton，相册图标，走系统照片选择器）。括号内「推荐」为强调；语气：主推动作按钮。
  ///
  /// In zh, this message translates to:
  /// **'选择照片/视频（推荐）'**
  String get home_import_pick_media;

  /// 导入弹层第二个按钮（tonal，OPEN_DOCUMENT 文件多选）。语气：动作按钮。
  ///
  /// In zh, this message translates to:
  /// **'选择文件（可多选）'**
  String get home_import_pick_files;

  /// 导入弹层第三个按钮（tonal，SAF 目录树导入）。SAF 为系统技术缩写保持原样。语气：动作按钮。
  ///
  /// In zh, this message translates to:
  /// **'选择系统文件夹（SAF）'**
  String get home_import_pick_saf;

  /// 导入弹层第四个按钮（tonal，扫描本机导入目录 manifest 导入），与顶部命令条无关。语气：动作按钮。
  ///
  /// In zh, this message translates to:
  /// **'扫描导入目录'**
  String get home_import_scan_dir;

  /// 空态页主按钮与列表底部 TextButton 上的入口文案（两处同文案共用一个 key）。语气：动作按钮。
  ///
  /// In zh, this message translates to:
  /// **'导入数据'**
  String get home_import_action;

  /// 列表底部入口在导入进行中的替换文案（与 home_import_action 互斥显示，省略号保留）。语气：进行中状态。
  ///
  /// In zh, this message translates to:
  /// **'导入中…'**
  String get home_import_in_progress;

  /// 文件页空态的导入按钮文案（触发文件多选导入）；与 home_import_action「导入数据」是不同入口、不同文案，勿合并。语气：动作按钮。
  ///
  /// In zh, this message translates to:
  /// **'导入文件'**
  String get home_import_files_action;

  /// 图片 Tab 列表为空时的空态标题（照片图标，DsEmptyState）。语气：状态说明。
  ///
  /// In zh, this message translates to:
  /// **'还没有图片'**
  String get home_empty_images_title;

  /// 图片空态正文（两行，\n 为原文换行）；CBOX 为加密容器格式名保持原样。语气：引导说明。
  ///
  /// In zh, this message translates to:
  /// **'从解密后的明文文件夹导入，或把文件放进导入目录后扫码导入。\n导入后以 CBOX 加密对象保存，并自动生成时间轴与相簿。'**
  String get home_empty_images_message;

  /// 视频 Tab 列表为空时的空态标题（影片图标）。语气：状态说明。
  ///
  /// In zh, this message translates to:
  /// **'还没有视频'**
  String get home_empty_videos_title;

  /// 视频空态正文，强调流式解密、无明文落盘（安全承诺）。语气：安抚 + 说明。
  ///
  /// In zh, this message translates to:
  /// **'导入的视频同样全程流式解密播放，不会产生明文文件。'**
  String get home_empty_videos_message;

  /// 文件 Tab 无任何文件时的空态标题（文件夹图标）。语气：状态说明。
  ///
  /// In zh, this message translates to:
  /// **'还没有文件'**
  String get home_empty_files_title;

  /// 文件空态正文，指引两个导入入口；「导入文件」与 home_import_files_action、「图片」与 home_tab_image 用词一致。语气：引导说明。
  ///
  /// In zh, this message translates to:
  /// **'非图片/视频的文档会归类到这里；点击「导入文件」多选导入，或到「图片」页用照片/文件夹批量导入。'**
  String get home_empty_files_message;

  /// 长按条目弹出的操作面板第一项标题（DsListTile，checklist 图标），点击进入多选模式。语气：动作项标题。
  ///
  /// In zh, this message translates to:
  /// **'多选'**
  String get home_action_multi_select;

  /// 操作面板「多选」项的副标题（次级小字），解释长按拖动刷选手势。语气：操作说明。
  ///
  /// In zh, this message translates to:
  /// **'选中此条目并进入多选；长按拖动可连续刷选'**
  String get home_action_multi_select_hint;

  /// 操作面板「收藏」项标题（未收藏时显示，爱心描边图标）。注意：capsules.dart 预设条件与 sel_batch_bar、image_viewer 也有同文案，合并时按同义复用去重。语气：动作项。
  ///
  /// In zh, this message translates to:
  /// **'收藏'**
  String get home_action_favorite;

  /// 操作面板「取消收藏」项标题（已收藏时显示，实心爱心图标）；image_viewer 有同文案，合并时注意复用。语气：动作项。
  ///
  /// In zh, this message translates to:
  /// **'取消收藏'**
  String get home_action_unfavorite;

  /// 操作面板「清除收件箱标记」项标题（清除该条目的收件箱蓝点）。语气：动作项。
  ///
  /// In zh, this message translates to:
  /// **'清除收件箱标记'**
  String get home_action_clear_inbox;

  /// 操作面板「添加到相簿…」项标题（省略号表示打开下一层弹层）；image_viewer 有同文案（同样带省略号），album_sheets 另有不带省略号的「添加到相簿」——两者文案不同勿混。语气：动作项。
  ///
  /// In zh, this message translates to:
  /// **'添加到相簿…'**
  String get home_action_add_to_album;

  /// 操作面板「移入回收站」项标题（红色危险样式）。album_detail_page / dedup_page / sel_batch_bar / image_viewer 均有同文案，合并时按同义复用去重（英文统一 Move to recycle bin）。语气：危险动作项。
  ///
  /// In zh, this message translates to:
  /// **'移入回收站'**
  String get home_action_move_to_trash;

  /// 首页导入入口的占位 SnackBar 模板（_showSoon）；what 为前置短文案（home_snack_locked 或 home_snack_index_blocked），括号说明功能尚未接入。语气：临时提示。
  ///
  /// In zh, this message translates to:
  /// **'{what}（后续里程碑接入）'**
  String home_snack_soon(Object what);

  /// 未解锁就点导入时 SnackBar 的前半句（配合 home_snack_soon 显示）。语气：状态警告。
  ///
  /// In zh, this message translates to:
  /// **'保险箱未解锁'**
  String get home_snack_locked;

  /// 索引加载失败后点导入时 SnackBar 的前半句（配合 home_snack_soon 显示）；与 home_index_error_hint 语义一致，用词保持统一。语气：错误 + 指引。
  ///
  /// In zh, this message translates to:
  /// **'索引读取失败，已禁止写入；请重新解锁或从备份恢复'**
  String get home_snack_index_blocked;

  /// 多选批量操作（收藏/回收站等）抛异常时的 SnackBar；error 为异常 toString 结果（动态内容不进 arb，仅前缀翻译）。语气：错误提示。
  ///
  /// In zh, this message translates to:
  /// **'操作失败：{error}'**
  String home_batch_failed(Object error);

  /// 批量收藏成功后的 SnackBar；count 为本次收藏条数（int）。中英都用 ICU plural。语气：成功反馈。
  ///
  /// In zh, this message translates to:
  /// **'{count,plural, other{已收藏 {count} 项}}'**
  String home_batch_favorited(num count);

  /// 批量取消收藏成功后的 SnackBar；count 为条数（int）。语气：成功反馈。
  ///
  /// In zh, this message translates to:
  /// **'{count,plural, other{已取消收藏 {count} 项}}'**
  String home_batch_unfavorited(num count);

  /// 批量移入回收站成功后的 SnackBar 主文案；count 为条数（int）。同一条 SnackBar 的操作按钮复用 common_undo「撤销」。语气：成功反馈 + 可撤销。
  ///
  /// In zh, this message translates to:
  /// **'{count,plural, other{已移入回收站 {count} 项}}'**
  String home_batch_recycled(num count);

  /// 回收站 SnackBar 的撤销按钮（SnackBarAction）。撤销为跨模块通用词（image_editor_page 也有同文案），本分片按 home_ 前缀登记，合并时建议 lead 提升为 common_undo 统一复用。语气：短动作按钮。
  ///
  /// In zh, this message translates to:
  /// **'撤销'**
  String get home_undo;

  /// 扫描导入 / SAF 导入 / 文件多选导入任一路径失败时的 SnackBar（三处同文案共用一个 key）；error 为异常 toString。语气：错误提示。
  ///
  /// In zh, this message translates to:
  /// **'导入失败：{error}'**
  String home_import_failed(Object error);

  /// 非 Android 平台点「选择系统文件夹（SAF）」时的 SnackBar；SAF 技术缩写保持原样。语气：平台限制说明。
  ///
  /// In zh, this message translates to:
  /// **'SAF 文件夹选择仅在 Android 设备可用'**
  String get home_saf_android_only;

  /// 非 Android 平台点「选择照片/视频（推荐）」时的 SnackBar。语气：平台限制说明。
  ///
  /// In zh, this message translates to:
  /// **'照片选择器仅在 Android 设备可用'**
  String get home_photo_picker_android_only;

  /// 非 Android 平台点文件多选导入（图片/视频页与文件页两处）时的 SnackBar。语气：平台限制说明。
  ///
  /// In zh, this message translates to:
  /// **'文件选择器仅在 Android 设备可用'**
  String get home_file_picker_android_only;

  /// 扫描目录导入完成后传给结果弹层的来源串（显示为「来源：…」）；path 为本机目录绝对路径（路径不翻译，仅前缀短语翻译）。语气：来源标签。
  ///
  /// In zh, this message translates to:
  /// **'扫描导入目录 · {path}'**
  String home_import_source_scan(Object path);

  /// SAF 目录树导入的来源串（结果弹层「来源：…」）；count 为选中文件数（int）。中英都用 ICU plural。语气：来源标签。
  ///
  /// In zh, this message translates to:
  /// **'SAF 文件夹（{count,plural, other{{count} 个文件}}）'**
  String home_import_source_saf(num count);

  /// 系统照片选择器导入的来源串（结果弹层「来源：…」）；count 为文件数（int）。语气：来源标签。
  ///
  /// In zh, this message translates to:
  /// **'照片/视频选择器（{count,plural, other{{count} 个文件}}）'**
  String home_import_source_photos(num count);

  /// 文件多选导入带计数的来源串（结果弹层「来源：…」）；count 为文件数（int）。语气：来源标签。
  ///
  /// In zh, this message translates to:
  /// **'文件选择器（{count,plural, other{{count} 个文件}}）'**
  String home_import_source_files(num count);

  /// 文件页多选导入结果弹层使用的不带计数来源名（_filesImport 里 source 常量）。语气：来源标签。
  ///
  /// In zh, this message translates to:
  /// **'文件选择器'**
  String get home_import_source_files_plain;

  /// 索引读取/解密失败时的兜底整页错误标题（错误图标下方，17 号加粗），替代列表渲染，防止被当成空保险箱。语气：错误标题。
  ///
  /// In zh, this message translates to:
  /// **'保险箱索引读取失败'**
  String get home_index_error_title;

  /// 索引错误视图的正文兜底文案（state.error 非空时显示数据层错误，data_ 分片负责；本 key 为 UI 侧兜底）。语气：错误说明。
  ///
  /// In zh, this message translates to:
  /// **'索引文件无法解密或已损坏。'**
  String get home_index_error_message;

  /// 索引错误视图底部的处置指引（13 号灰字，居中）；与 home_snack_index_blocked 语义一致，用词保持统一。语气：安抚 + 操作指引。
  ///
  /// In zh, this message translates to:
  /// **'已保护原始索引不被覆盖：当前禁止导入、删除等写入操作。请重新解锁重试，或从备份恢复。'**
  String get home_index_error_hint;

  /// 时间轴日期分组头的相对日标签（timelineDayLabel，dayDiff==0）；与昨天/日期标签同排显示。语气：短时间名词。
  ///
  /// In zh, this message translates to:
  /// **'今天'**
  String get home_timeline_today;

  /// 时间轴日期分组头的相对日标签（dayDiff==1）。语气：短时间名词。
  ///
  /// In zh, this message translates to:
  /// **'昨天'**
  String get home_timeline_yesterday;

  /// 时间轴年份分组头大标题（20 号加粗）；year 为 int 四位年份。英文界面无「年」后缀，直接显示年份数字。语气：分组标题。
  ///
  /// In zh, this message translates to:
  /// **'{year}年'**
  String home_timeline_year(Object year);

  /// 设置 Tab 顶部品牌卡标题（盾牌渐变图标右侧，15.5 号加粗），正常态与诱饵态两处同文案。语气：卡片标题。
  ///
  /// In zh, this message translates to:
  /// **'本地保险箱'**
  String get home_vault_title;

  /// 正常态设置 Tab 品牌卡副标题（次级灰字）；AES-256-GCM / Argon2id 技术名词保持原样，仅末段「仅本机回环」为自然语言。语气：信任脚注。诱饵态同位置文案不同（数据仅保存在本机），复用主 arb 已有 lock_footer_trust，勿在此重复定义。
  ///
  /// In zh, this message translates to:
  /// **'AES-256-GCM · Argon2id · 仅本机回环'**
  String get home_vault_desc;

  /// 正常态设置 Tab 品牌卡右侧绿色胶囊徽标（12 号加粗绿字），表示数据仅存本机；与锁页 lock_local_only_badge「仅本机」是不同文案不同 key。语气：短标签。
  ///
  /// In zh, this message translates to:
  /// **'本地'**
  String get home_vault_local_badge;

  /// 设置 Tab 中部 DsSection 的段标题（外观/安全/播放/数据/权限/关于六项之上），正常态与诱饵态两处同文案。语气：分组标题。
  ///
  /// In zh, this message translates to:
  /// **'设置分类'**
  String get home_settings_section_title;

  /// 设置 Tab「外观」入口的副标题（DsListTile subtitle）；theme 为主题模式显示名（浅色/深色/跟随系统，由设置分片的 key 生成后传入，勿在本 key 写死），columns 为网格列数 int。语气：摘要行。
  ///
  /// In zh, this message translates to:
  /// **'主题 {theme} · 网格 {columns} 列 · 触感与动效'**
  String home_settings_appearance_subtitle(Object columns, Object theme);

  /// 设置 Tab「安全」入口的副标题；seconds 为自动锁定秒数 int（代码传参勿写死）。语气：摘要行。
  ///
  /// In zh, this message translates to:
  /// **'自动锁定 {seconds} 秒 · 截屏保护 · 主密码与进阶安全'**
  String home_settings_security_subtitle(Object seconds);

  /// 设置 Tab「播放与查看器」入口的副标题（正常态；诱饵态是另一条 home_settings_decoy_playback_subtitle）。语气：摘要行。
  ///
  /// In zh, this message translates to:
  /// **'倍速 · 画中画 · 手势与查看器'**
  String get home_settings_playback_subtitle;

  /// 设置 Tab「数据与备份」入口的副标题（正常态；诱饵态用 home_settings_decoy_data_subtitle）。语气：摘要行。
  ///
  /// In zh, this message translates to:
  /// **'导入 · 整库备份 · 回收站与查重'**
  String get home_settings_data_subtitle;

  /// 设置 Tab「权限管理」入口的副标题，正常态与诱饵态两处同文案共用一个 key。语气：摘要行。
  ///
  /// In zh, this message translates to:
  /// **'查看权限状态 · 主动开启通知/旧版存储权限'**
  String get home_settings_permissions_subtitle;

  /// 设置 Tab「关于」入口的副标题；version 为应用版本号字符串（AboutSettingsPage.appVersion 传入，版本号本身不翻译，仅「版本」前缀翻译），正常态与诱饵态两处同文案。语气：摘要行。
  ///
  /// In zh, this message translates to:
  /// **'版本 {version}'**
  String home_settings_about_subtitle(Object version);

  /// 诱饵态设置 Tab 底部「会话」分组的 DsSection 段标题（立即锁定之上），仅胁迫密码诱饵态显示。语气：分组标题。
  ///
  /// In zh, this message translates to:
  /// **'会话'**
  String get home_settings_decoy_section_session;

  /// 诱饵态设置 Tab「外观」入口副标题（不含动态值，与正常态 home_settings_appearance_subtitle 互为变体）。语气：摘要行。
  ///
  /// In zh, this message translates to:
  /// **'主题 · 深色时间表 · 网格与缩略图 · 触感与动效'**
  String get home_settings_decoy_appearance_subtitle;

  /// 诱饵态设置 Tab「安全」入口副标题（无秒数插值，与正常态变体区分）。语气：摘要行。
  ///
  /// In zh, this message translates to:
  /// **'自动锁定 · 截屏保护 · 模糊预览 · 接近感应'**
  String get home_settings_decoy_security_subtitle;

  /// 诱饵态设置 Tab「播放与查看器」入口副标题（末项与正常态不同：查看器布局 vs手势与查看器）。语气：摘要行。
  ///
  /// In zh, this message translates to:
  /// **'倍速 · 画中画 · 手势 · 查看器布局'**
  String get home_settings_decoy_playback_subtitle;

  /// 诱饵态设置 Tab「数据」入口副标题（与正常态「数据与备份」标题+副标题均不同：存储分析 vs 整库备份）。语气：摘要行。
  ///
  /// In zh, this message translates to:
  /// **'导入 · 存储分析 · 回收站与查重'**
  String get home_settings_decoy_data_subtitle;

  /// 诱饵态设置 Tab「会话」段「立即锁定」项的副标题（次级小字）；「立即锁定」标题本身在 settings_pages.dart 也有同文案，归 settings_ 分片，勿在此定义。语气：动作说明。
  ///
  /// In zh, this message translates to:
  /// **'关闭当前页面并回到锁屏'**
  String get home_settings_decoy_lock_now_subtitle;

  /// 导入完成结果弹层的标题（17 号加粗），SAF / 照片选择器 / 文件多选 / 扫描导入共用。语气：弹层标题。
  ///
  /// In zh, this message translates to:
  /// **'导入结果'**
  String get home_import_result_title;

  /// 结果弹层标题下方的来源行（12.5 号灰字）；source 为 home_import_source_* 生成的来源串（已翻译）。语气：信息行。
  ///
  /// In zh, this message translates to:
  /// **'来源：{source}'**
  String home_import_result_source(Object source);

  /// 结果弹层的汇总行（14 号加粗）；imported/quarantined/failed 均为 int 计数（简单占位，中英结构一致）。「隔离」英文用 quarantined，与 home_import_result_quarantined 一致。语气：结果汇总。
  ///
  /// In zh, this message translates to:
  /// **'成功 {imported}，隔离 {quarantined}，失败 {failed}'**
  String home_import_result_summary(
    Object failed,
    Object imported,
    Object quarantined,
  );

  /// 结果弹层有隔离文件时的红色明细行；files 为已拼接的文件名串（动态数据，仅前缀说明翻译），manifest 为文件名常量保持原样。语气：警告明细。
  ///
  /// In zh, this message translates to:
  /// **'隔离（manifest 校验不符）：{files}'**
  String home_import_result_quarantined(Object files);

  /// 结果弹层有失败项时的明细行（最多显示 4 条，已由代码截断拼接）；errors 为错误串。语气：错误明细。
  ///
  /// In zh, this message translates to:
  /// **'失败：{errors}'**
  String home_import_result_failed(Object errors);

  /// 结果弹层底部确认按钮（DsButton）；主 arb 的 common_ok 是「确定」文案不同，故单独成 key，英文 OK。语气：确认按钮。
  ///
  /// In zh, this message translates to:
  /// **'好的'**
  String get home_import_result_ok;

  /// 删除原文件进度弹层在请求 Android 10 及以下旧版存储权限时，进度区显示的当前状态行（省略号保留）。语气：进行中状态。
  ///
  /// In zh, this message translates to:
  /// **'申请旧版存储读写权限…'**
  String get home_delete_request_permission;

  /// 删除原文件时等待系统删除确认框（MediaStore 用户确认）期间的当前状态行。语气：进行中状态。
  ///
  /// In zh, this message translates to:
  /// **'等待系统确认删除原文件…'**
  String get home_delete_waiting_consent;

  /// 导入完成后询问是否删除原文件弹层的标题（18 号加粗，移动图标下方）。语气：流程阶段标题。
  ///
  /// In zh, this message translates to:
  /// **'导入完成'**
  String get home_delete_title;

  /// 删除询问弹层的正文（居中，\n 为原文换行）；count 为待清理原文件数（int），中英都用 ICU plural。语气：不可逆操作警示。
  ///
  /// In zh, this message translates to:
  /// **'是否删除设备上的 {count,plural, other{{count} 个原文件}}？\n删除后保险箱以外的副本将无法恢复。'**
  String home_delete_ask(num count);

  /// 删除询问弹层的次要按钮（tonal，复制图标），点击直接关闭弹层不删除。语气：保守选项按钮。
  ///
  /// In zh, this message translates to:
  /// **'保留原文件'**
  String get home_delete_keep;

  /// 删除询问弹层的危险主按钮（danger 红色，删除图标）；count 为文件数 int（括号内回显数量）。语气：危险动作按钮。
  ///
  /// In zh, this message translates to:
  /// **'删除原文件（{count}）'**
  String home_delete_remove(Object count);

  /// 删除询问弹层底部的说明小字（11.5 号三级灰字，三句拼接为一条），解释系统确认框与平台差异。语气：事前告知。
  ///
  /// In zh, this message translates to:
  /// **'删除相册媒体 / 下载等文件时，系统会弹出删除确认框，请选择允许；Android 10 及以下会先申请旧版存储权限。只读的云盘/文档来源可能无法删除。'**
  String get home_delete_consent_note;

  /// 删除进行中阶段的标题（17 号加粗，居中，进度条上方）。语气：进行中标题。
  ///
  /// In zh, this message translates to:
  /// **'正在删除原文件'**
  String get home_delete_in_progress;

  /// 删除进行中的分数进度文本（14 号加粗，居中）；done/total 为 int，中英文值相同但需独立 key 走本地化 API。语气：进度读数。
  ///
  /// In zh, this message translates to:
  /// **'{done} / {total}'**
  String home_delete_progress(Object done, Object total);

  /// 全部删除成功时的结果标题（对勾图标旁，17 号加粗）；count 为已删除数（int），中英都用 ICU plural。语气：成功结果标题。
  ///
  /// In zh, this message translates to:
  /// **'{count,plural, other{已删除 {count} 个原文件}}'**
  String home_delete_done_all(num count);

  /// 存在删除失败时替换成功标题的结果标题（信息图标旁）。语气：结果标题。
  ///
  /// In zh, this message translates to:
  /// **'原文件清理结果'**
  String get home_delete_result_title;

  /// 全部删除成功时的结果正文（安抚句：强调加密数据不受影响）；count 为 int，中英都用 ICU plural。语气：成功 + 安抚。
  ///
  /// In zh, this message translates to:
  /// **'共 {count,plural, other{{count} 个原文件}}已清理，保险箱中的加密数据不受影响。'**
  String home_delete_summary_ok(num count);

  /// 部分删除成功时的结果正文；deleted/failed 均为 int（简单占位，中英结构一致）。语气：如实汇总。
  ///
  /// In zh, this message translates to:
  /// **'已删除 {deleted} 个，未能删除 {failed} 个。'**
  String home_delete_summary_partial(Object deleted, Object failed);

  /// 存在失败项时的文件名单细行（最多 4 个，代码已用顿号拼接）；files 为文件名串（动态数据）。失败数 >4 时代码在后面追加 home_delete_failed_more。语气：明细行。
  ///
  /// In zh, this message translates to:
  /// **'未删除：{files}'**
  String home_delete_failed_list(Object files);

  /// 仅当失败文件数 >4 时追加在 home_delete_failed_list 之后的截断提示词（原文为「 等」，含前导空格；英文为 etc.，拼接时用「, 」分隔）。条件后缀无法并入 ICU，属已知拼接点，合并后由 lead 在代码替换阶段决定实现方式。语气：截断标记。
  ///
  /// In zh, this message translates to:
  /// **'等'**
  String get home_delete_failed_more;

  /// 结果页失败提示（条件分支 1：Android 10 及以下旧版存储权限被拒）；「设置 → 权限管理」与设置 Tab 入口用词一致。语气：失败原因 + 补救指引。
  ///
  /// In zh, this message translates to:
  /// **'未获得旧版存储权限；原文件已保留，可到「设置 → 权限管理」开启后重试，或在系统相册 / 文件管理中手动删除。'**
  String get home_delete_hint_legacy_denied;

  /// 结果页失败提示（条件分支 2：用户在系统删除确认框选择保留）。语气：尊重用户选择 + 补救指引。
  ///
  /// In zh, this message translates to:
  /// **'你已在系统删除确认中选择保留，原文件未删除；可稍后重试或在系统相册 / 文件管理中手动删除。'**
  String get home_delete_hint_consent_cancelled;

  /// 结果页失败提示（条件分支 3：系统删除确认无法发起，已回落直接删除）。语气：如实说明 + 手动处理指引。
  ///
  /// In zh, this message translates to:
  /// **'系统删除确认未能发起（来源或系统不支持），已尝试直接删除；仍未删除的请在系统相册 / 文件管理中手动删除。'**
  String get home_delete_hint_consent_not_started;

  /// 结果页失败提示（条件分支 4：分支 2 与分支 3 同时发生）。语气：如实说明 + 手动处理指引。
  ///
  /// In zh, this message translates to:
  /// **'你已在系统删除确认中选择保留（原文件已保留）；另有来源的系统删除确认未能发起，请在系统相册 / 文件管理中手动删除。'**
  String get home_delete_hint_consent_both;

  /// 结果页失败提示（兜底分支：无特殊原因）。语气：原因推测 + 手动处理指引。
  ///
  /// In zh, this message translates to:
  /// **'未能删除的文件可能没有写入授权，或来源仅支持只读；请在系统相册 / 文件管理中手动删除。'**
  String get home_delete_hint_generic;

  /// 全屏模态导入进度层的完成计数行（14 号主色加粗）；total>0 时显示，done/total 为 int。与下方提示语和进度条同层。语气：进度读数。
  ///
  /// In zh, this message translates to:
  /// **'已完成 {done} / {total} 个文件'**
  String home_import_progress_count(Object done, Object total);

  /// 导入进度层在 total==0（尚未读到文件总数）时替换完成计数行的文案（省略号保留）。语气：进行中状态。
  ///
  /// In zh, this message translates to:
  /// **'正在读取文件列表…'**
  String get home_import_reading_list;

  /// 导入进度层底部的说明小字（12 号灰字），提醒保持前台避免被系统回收。语气：操作提醒。
  ///
  /// In zh, this message translates to:
  /// **'文件会逐个加密入库，请保持应用在前台；写入完成后会自动显示结果。'**
  String get home_import_keep_foreground;

  /// 导入进度层 Semantics liveRegion 播报的主串；title 为阶段名（import_progress.dart 的 data_ 分片 key 生成后传入），done/total 为 int。仅无障碍播报，不直接可见。语气：状态播报。
  ///
  /// In zh, this message translates to:
  /// **'{title}，已完成 {done} / {total} 个文件'**
  String home_import_progress_a11y_status(
    Object done,
    Object title,
    Object total,
  );

  /// Semantics 播报中当前文件名段：仅当进度层有 currentName 时以全角逗号开头拼接在 home_import_progress_a11y_status 之后（原文逻辑 name.isNotEmpty 才追加）。name 为当前文件名（动态数据）。已知拼接点，合并后由 lead 决定实现方式。语气：状态播报。
  ///
  /// In zh, this message translates to:
  /// **'，当前 {name}'**
  String home_import_progress_a11y_current(Object name);

  /// 设置页「安全（进阶）」设置段的段标题（DsSection title），位于设置各分组之中；含自动锁定、防窥、胁迫、伪装等条目。
  ///
  /// In zh, this message translates to:
  /// **'安全（进阶）'**
  String get security_section_title;

  /// 设置段内开关条目标题（DsSwitchTile title），与安全评分页同名词条一致，需保持同一译法。
  ///
  /// In zh, this message translates to:
  /// **'切后台立即锁定'**
  String get security_instant_lock_title;

  /// 「切后台立即锁定」开关的副文案，说明关闭后的行为。
  ///
  /// In zh, this message translates to:
  /// **'关闭则按自动锁定秒数在后台计时'**
  String get security_instant_lock_subtitle;

  /// 设置条目标题（DsListTile title）与自定义弹层顶部标题共用；与安全评分无关，勿与「处置阈值」混淆。
  ///
  /// In zh, this message translates to:
  /// **'解锁失败延迟'**
  String get security_unlock_delay_title;

  /// 「解锁失败延迟」设置条目副文案，说明延迟递增与上限。
  ///
  /// In zh, this message translates to:
  /// **'按连续失败次数累加，封顶 60 秒；可自定义毫秒值'**
  String get security_unlock_delay_subtitle;

  /// 「解锁失败延迟」自定义弹层顶部说明（SettingSheetHeader description）。Argon2id 为技术术语保持原样。
  ///
  /// In zh, this message translates to:
  /// **'每次密码错误后的等待时间 = 基础延迟 × 连续失败次数，最高 60 秒。这是体验层限速，真正的离线猜解成本由 Argon2id 提供。'**
  String get security_unlock_delay_sheet_description;

  /// 解锁失败基础延迟为 0 时的显示文案（设置条目 trailing 与预设选项 label 共用）；英文 Off。
  ///
  /// In zh, this message translates to:
  /// **'关闭'**
  String get security_unlock_delay_off;

  /// 毫秒延迟显示（设置条目 trailing 与 250/500 ms 预设选项 label）。ms 为技术单位各语言保持原样；ms 为数值参数。
  ///
  /// In zh, this message translates to:
  /// **'{ms} ms'**
  String security_unlock_delay_ms(Object ms);

  /// 秒延迟显示（设置条目 trailing 与 1/2/5 秒预设选项 label）。seconds 可为整数或小数字符串。
  ///
  /// In zh, this message translates to:
  /// **'{seconds} 秒'**
  String security_unlock_delay_seconds(Object seconds);

  /// 解锁失败延迟预设弹层中「关闭」选项的副文案；Argon2id 保持原样。
  ///
  /// In zh, this message translates to:
  /// **'不额外等待（Argon2id 计算仍需要时间）'**
  String get security_unlock_delay_preset_off_subtitle;

  /// 解锁失败延迟弹层自定义输入区的小标题（加粗 Text）。
  ///
  /// In zh, this message translates to:
  /// **'自定义基础延迟（毫秒）'**
  String get security_custom_delay_title;

  /// 自定义毫秒输入框上方的灰色说明；max 为上限毫秒数（60000），随常量插值。
  ///
  /// In zh, this message translates to:
  /// **'输入 0–{max} 的整数；0 表示关闭。'**
  String security_custom_delay_hint(Object max);

  /// 自定义毫秒输入非法时的错误文案（InputDecoration errorText）；max 同上。语气为校验错误提示。
  ///
  /// In zh, this message translates to:
  /// **'请输入 0–{max} 的整数（毫秒）'**
  String security_custom_delay_error(Object max);

  /// 自定义毫秒输入框的 hintText 示例值；纯示例数字保持原样。
  ///
  /// In zh, this message translates to:
  /// **'例如 750'**
  String get security_custom_delay_hint_example;

  /// 自定义延迟输入区的保存按钮（DsButton label）。
  ///
  /// In zh, this message translates to:
  /// **'保存自定义延迟'**
  String get security_custom_delay_save;

  /// 「连续失败处置」设置条目标题与选项弹层标题共用；英文与安全日志页同词保持一致。
  ///
  /// In zh, this message translates to:
  /// **'连续失败处置'**
  String get security_fail_policy_title;

  /// 「连续失败处置」三选弹层顶部说明（showSettingOptionsSheet description），含换行；· 为选项引导符，DoS/crypto-shred 为技术术语保持原样。
  ///
  /// In zh, this message translates to:
  /// **'连续输错达到阈值后的处置方式（三选一）：\n· 锁定（推荐）——锁定账户、数据不销毁；主密码不再接受，用恢复密钥可立即重置解锁。防止他人拿手机故意输错密码销毁你的数据（DoS）。\n· 锁定并销毁——锁定之外同时 crypto-shred 整库（不可恢复）；即旧版“连续失败自毁”行为，仅在“数据绝不能落入他人之手”高于一切时选择。\n· 仅延迟累加——不锁不毁，只按失败次数加大解锁等待，纯减慢猜解。\n推荐「锁定」：防恶意销毁（DoS）优先，防爆破由硬件绑定 + 指数延迟兜底。'**
  String get security_fail_policy_description;

  /// 连续失败处置第一档显示名（设置条目 trailing 与弹层选项 label 共用）；推荐档。
  ///
  /// In zh, this message translates to:
  /// **'锁定'**
  String get security_fail_policy_lock_label;

  /// 「锁定」档在三选弹层中的副文案（SettingOption subtitle）。
  ///
  /// In zh, this message translates to:
  /// **'推荐 · 达到阈值后锁定账户，数据不受损失'**
  String get security_fail_policy_lock_subtitle;

  /// 连续失败处置第二档显示名（旧「自毁」行为）。
  ///
  /// In zh, this message translates to:
  /// **'锁定并销毁'**
  String get security_fail_policy_lock_destroy_label;

  /// 「锁定并销毁」档在三选弹层中的副文案；crypto-shred 为技术术语保持原样。
  ///
  /// In zh, this message translates to:
  /// **'旧版“连续失败自毁” · crypto-shred 整库，不可恢复'**
  String get security_fail_policy_lock_destroy_subtitle;

  /// 连续失败处置第三档显示名（不锁不毁）。
  ///
  /// In zh, this message translates to:
  /// **'仅延迟累加'**
  String get security_fail_policy_delay_label;

  /// 「仅延迟累加」档在三选弹层中的副文案。
  ///
  /// In zh, this message translates to:
  /// **'不锁不毁 · 只按失败次数加大等待'**
  String get security_fail_policy_delay_subtitle;

  /// failPolicySummary 返回的「锁定」档列表副文案（含推荐理由与恢复密钥说明）。
  ///
  /// In zh, this message translates to:
  /// **'推荐 · 达到阈值后锁定账户、数据不销毁；恢复密钥可立即重置解锁'**
  String get security_fail_policy_lock_summary;

  /// failPolicySummary 返回的「锁定并销毁」档列表副文案。
  ///
  /// In zh, this message translates to:
  /// **'达到阈值后锁定并 crypto-shred 整库（不可恢复）· 旧版“连续失败自毁”行为'**
  String get security_fail_policy_lock_destroy_summary;

  /// failPolicySummary 返回的「仅延迟累加」档列表副文案。
  ///
  /// In zh, this message translates to:
  /// **'不锁不毁，仅按失败次数累加解锁延迟，纯减慢猜解'**
  String get security_fail_policy_delay_summary;

  /// 「处置阈值」设置条目标题与选项弹层标题共用；指触发连续失败处置的失败次数。
  ///
  /// In zh, this message translates to:
  /// **'处置阈值'**
  String get security_fail_threshold_title;

  /// 失败次数展示（设置条目 trailing 与 5/10/20 次选项 label 共用）；count 为失败次数。
  ///
  /// In zh, this message translates to:
  /// **'{count} 次失败'**
  String security_fail_threshold_count(Object count);

  /// 当前阈值为非预设值（非 5/10/20）时该选项的副文案，说明是历史设置。
  ///
  /// In zh, this message translates to:
  /// **'旧版设置保留'**
  String get security_fail_threshold_legacy_subtitle;

  /// 「5 次失败」选项的副文案，标注默认推荐档。
  ///
  /// In zh, this message translates to:
  /// **'默认 · 推荐'**
  String get security_fail_threshold_default_subtitle;

  /// 「20 次失败」选项的副文案，说明触发更宽松。
  ///
  /// In zh, this message translates to:
  /// **'更宽容'**
  String get security_fail_threshold_lenient_subtitle;

  /// 「处置阈值」三选弹层顶部说明（showSettingOptionsSheet description），语气为警示说明。
  ///
  /// In zh, this message translates to:
  /// **'连续输错达到该次数后执行「连续失败处置」（锁定或锁定并销毁）；阈值越小越安全、误触风险越高，请谨慎设置'**
  String get security_fail_threshold_description;

  /// 设置段内开关条目标题，同时是安全评分「应用防护」区同名词条；两处必须同一译法。
  ///
  /// In zh, this message translates to:
  /// **'接近感应防护'**
  String get security_proximity_title;

  /// 「接近感应防护」开关副文案，说明触发条件与生效时机。
  ///
  /// In zh, this message translates to:
  /// **'贴近/遮挡时遮罩并暂停播放（解锁后生效）'**
  String get security_proximity_subtitle;

  /// 设置段内开关条目标题，同时是安全评分同名词条；两处必须同一译法。
  ///
  /// In zh, this message translates to:
  /// **'自动切换系统输入法'**
  String get security_ime_switch_title;

  /// 「自动切换系统输入法」开关副文案，说明 best-effort 行为。
  ///
  /// In zh, this message translates to:
  /// **'密码框聚焦时尝试自动切到系统输入法；部分机型受限，不会阻断输入'**
  String get security_ime_switch_subtitle;

  /// 「胁迫密码」设置条目标题，同时是安全评分同名词条；两处必须同一译法。
  ///
  /// In zh, this message translates to:
  /// **'胁迫密码'**
  String get security_duress_title;

  /// 「胁迫密码」条目副文案（已启用态）。
  ///
  /// In zh, this message translates to:
  /// **'已启用 · 被胁迫时进入独立的诱饵保险箱，真实数据不会解密'**
  String get security_duress_subtitle_enabled;

  /// 「胁迫密码」条目副文案（未启用态）。
  ///
  /// In zh, this message translates to:
  /// **'未启用 · 可设置应急密码，被胁迫时进入独立的诱饵保险箱'**
  String get security_duress_subtitle_disabled;

  /// 条目右侧状态胶囊（胁迫密码/删除密码已启用）；英文 Enabled。与「已允许」等权限状态词区分。
  ///
  /// In zh, this message translates to:
  /// **'已启用'**
  String get security_status_enabled;

  /// 条目右侧状态胶囊（胁迫密码/删除密码未启用）；英文 Disabled。
  ///
  /// In zh, this message translates to:
  /// **'未启用'**
  String get security_status_disabled;

  /// 「删除密码」设置条目标题；与创建向导等处的同名概念保持一致译法。
  ///
  /// In zh, this message translates to:
  /// **'删除密码'**
  String get security_delete_password_title;

  /// 「删除密码」条目副文案（已启用态），语气为强警示。
  ///
  /// In zh, this message translates to:
  /// **'已启用 · 输入即全量销毁主账号；界面伪装为空壳诱饵，无销毁提示'**
  String get security_delete_password_subtitle_enabled;

  /// 「删除密码」条目副文案（未启用态），语气为强警示。
  ///
  /// In zh, this message translates to:
  /// **'未启用 · 被胁迫时输入即全量销毁真实数据、备份与日志（不可恢复）'**
  String get security_delete_password_subtitle_disabled;

  /// 跳转安全日志页的设置条目标题；英文与安全日志页标题保持一致。
  ///
  /// In zh, this message translates to:
  /// **'入侵与安全记录'**
  String get security_intrusion_log_title;

  /// 「入侵与安全记录」条目副文案，说明日志内容范围。
  ///
  /// In zh, this message translates to:
  /// **'查看自毁、环境异常、完整性等本地事件'**
  String get security_intrusion_log_subtitle;

  /// 设置段内入口条目标题，同时是环境检测页 AppBar 标题；两处必须同一译法。
  ///
  /// In zh, this message translates to:
  /// **'环境检测'**
  String get security_env_check_title;

  /// 「环境检测」入口条目副文案，说明检测方式与只读性质。
  ///
  /// In zh, this message translates to:
  /// **'手动深度检测 root 工具/管理器/系统属性/主动探测（只读展示）'**
  String get security_env_check_subtitle;

  /// 「重置防篡改保护状态」设置条目标题（测试断言同文本）；英文与弹窗标题保持一致。
  ///
  /// In zh, this message translates to:
  /// **'重置防篡改保护状态'**
  String get security_reset_tamper_title;

  /// 「重置防篡改保护状态」条目副文案，说明后果边界（不删数据）。
  ///
  /// In zh, this message translates to:
  /// **'校验失败或密钥丢失后重建；清除环境计数与自毁标记，不删除数据'**
  String get security_reset_tamper_subtitle;

  /// 重置防篡改状态的二次确认弹窗标题（AlertDialog title），句尾问号保留。
  ///
  /// In zh, this message translates to:
  /// **'重置防篡改保护状态？'**
  String get security_reset_tamper_dialog_title;

  /// 重置防篡改状态确认弹窗正文（含段落空行）；“连续两次冷启动”为行为描述需翻译，句尾语义保持。
  ///
  /// In zh, this message translates to:
  /// **'将重新写入一份可信的干净状态：清除环境异常计数与自毁标记。\n\n不会删除保险箱数据，也不会修改你的密码。仅在确认当前设备可信、且你了解此前出现过防篡改告警时继续；重置后，环境类“连续两次冷启动”计数将从头开始。'**
  String get security_reset_tamper_dialog_content;

  /// 重置防篡改状态确认弹窗的主按钮（FilledButton），语气为确认执行。
  ///
  /// In zh, this message translates to:
  /// **'确认重置'**
  String get security_reset_tamper_confirm;

  /// 重置成功后的 SnackBar 文案。
  ///
  /// In zh, this message translates to:
  /// **'已重置防篡改保护状态'**
  String get security_reset_tamper_success;

  /// 重置失败的 SnackBar 文案，语气为错误提示 + 建议重试。
  ///
  /// In zh, this message translates to:
  /// **'重置失败：系统密钥服务或存储暂不可用，请稍后重试'**
  String get security_reset_tamper_failed;

  /// 跳转伪装壳（DisguisePage）的设置条目标题；英文与伪装页标题保持一致。
  ///
  /// In zh, this message translates to:
  /// **'伪装壳'**
  String get security_disguise_shell_title;

  /// 「伪装壳」条目副文案，说明内置套数。
  ///
  /// In zh, this message translates to:
  /// **'10 套内置图标与名称'**
  String get security_disguise_shell_subtitle;

  /// 密码策略文案中的对象名参数（默认 label），如「请输入主密码」「主密码至少 12 位」；与锁屏/设置页同词保持一致。
  ///
  /// In zh, this message translates to:
  /// **'主密码'**
  String get security_label_master_password;

  /// 密码策略文案中的对象名参数（新建/恢复流程传入的 label），如「请输入新密码」。
  ///
  /// In zh, this message translates to:
  /// **'新密码'**
  String get security_label_new_password;

  /// 主密码为空时的准入拒绝文案（数据层，无 context，走 gL10n）；label 为 security_label_master_password / security_label_new_password 之一。
  ///
  /// In zh, this message translates to:
  /// **'请输入{label}'**
  String security_policy_empty(Object label);

  /// 主密码长度不足的准入拒绝文案；min 为最低长度常量（12），随常量插值，勿硬编码数字。
  ///
  /// In zh, this message translates to:
  /// **'{label}至少 {min} 位'**
  String security_policy_too_short(Object label, Object min);

  /// 有效字符过少（紧凑长度 <6）的准入拒绝文案，校验错误语气。
  ///
  /// In zh, this message translates to:
  /// **'密码中有效字符过少，请减少空格或分隔符'**
  String get security_policy_too_few_effective;

  /// 全同字符模式的准入拒绝文案。
  ///
  /// In zh, this message translates to:
  /// **'密码几乎只有一个字符，请使用更随机的组合'**
  String get security_policy_all_same;

  /// 单字符占比 ≥50% 的准入拒绝文案。
  ///
  /// In zh, this message translates to:
  /// **'密码中同一字符占比过高，请使用更随机的组合'**
  String get security_policy_dominant_character;

  /// 周期重复片段的准入拒绝文案。
  ///
  /// In zh, this message translates to:
  /// **'密码是重复的短片段，请使用更随机的组合'**
  String get security_policy_repeated_pattern;

  /// 连续升降序（如 1234/abcd）的准入拒绝文案。
  ///
  /// In zh, this message translates to:
  /// **'密码是明显的连续升序或降序，请换一个更随机的密码'**
  String get security_policy_sequential_run;

  /// 键盘走位序列（如 qwerty）的准入拒绝文案。
  ///
  /// In zh, this message translates to:
  /// **'密码是常见的键盘走位序列，请换一个更随机的密码'**
  String get security_policy_keyboard_walk;

  /// 纯数字且 <16 位的准入拒绝文案；「生成器」指密码生成器。
  ///
  /// In zh, this message translates to:
  /// **'纯数字密码太短，容易被猜中；请加入字母或使用生成器'**
  String get security_policy_short_digits_only;

  /// 命中弱口令黑名单的准入拒绝文案。
  ///
  /// In zh, this message translates to:
  /// **'密码过于常见（包括简单的变形），请换一个或使用生成器'**
  String get security_policy_common_password;

  /// 密码强度档位标签（强度条旁），策略被拒绝时显示；英文 Does not meet requirements。
  ///
  /// In zh, this message translates to:
  /// **'不符合要求'**
  String get security_strength_rejected;

  /// 密码强度档位标签（弱档）；英文 Weak。
  ///
  /// In zh, this message translates to:
  /// **'弱'**
  String get security_strength_weak;

  /// 密码强度档位标签（一般档）；英文 Fair。
  ///
  /// In zh, this message translates to:
  /// **'一般'**
  String get security_strength_fair;

  /// 密码强度档位标签（强档）；英文 Strong。
  ///
  /// In zh, this message translates to:
  /// **'强'**
  String get security_strength_strong;

  /// 安全评分页第一分区标题（满分 40）；英文与评分模型文档一致。
  ///
  /// In zh, this message translates to:
  /// **'设备安全'**
  String get security_score_section_device;

  /// 安全评分页第二分区标题（满分 30）。
  ///
  /// In zh, this message translates to:
  /// **'应用防护'**
  String get security_score_section_app;

  /// 安全评分页第三分区标题（满分 30）。
  ///
  /// In zh, this message translates to:
  /// **'文件安全'**
  String get security_score_section_file;

  /// 安全评分等级标签（总分 ≥90，grade=excellent）；与设置段「安全（进阶）」不同 key。
  ///
  /// In zh, this message translates to:
  /// **'安全'**
  String get security_score_grade_excellent;

  /// 安全评分等级标签（总分 ≥75，grade=good）。
  ///
  /// In zh, this message translates to:
  /// **'良好'**
  String get security_score_grade_good;

  /// 安全评分等级标签（总分 ≥60，grade=attention）。
  ///
  /// In zh, this message translates to:
  /// **'需关注'**
  String get security_score_grade_attention;

  /// 安全评分等级标签（总分 <60，grade=risk）。
  ///
  /// In zh, this message translates to:
  /// **'风险'**
  String get security_score_grade_risk;

  /// 设备姿态接口不可用时多个评分项共用的 detail 文案（状态 info，不给分）。
  ///
  /// In zh, this message translates to:
  /// **'系统接口不可读取'**
  String get security_score_unreadable;

  /// 保险箱目录不可读时文件安全 4 个评分项共用的 detail 文案（状态 info，不给分）。
  ///
  /// In zh, this message translates to:
  /// **'无法读取保险箱目录'**
  String get security_score_vault_dir_unreadable;

  /// 评分项「设备安全 · 安全锁屏」标题。
  ///
  /// In zh, this message translates to:
  /// **'安全锁屏'**
  String get security_score_item_lock_title;

  /// 「安全锁屏」项达标时的 detail；PIN/生物识别为技术术语保持原样。
  ///
  /// In zh, this message translates to:
  /// **'已设置 PIN / 图案 / 密码 / 生物识别锁屏'**
  String get security_score_item_lock_ok;

  /// 「安全锁屏」项未达标时的 detail。
  ///
  /// In zh, this message translates to:
  /// **'未设置安全锁屏，设备丢失后可直接访问'**
  String get security_score_item_lock_bad;

  /// 「安全锁屏」项的改进建议（suggestion）。
  ///
  /// In zh, this message translates to:
  /// **'设置安全锁屏（PIN / 图案 / 密码 / 生物识别）'**
  String get security_score_item_lock_suggestion;

  /// 评分项「设备安全 · 存储加密」标题。
  ///
  /// In zh, this message translates to:
  /// **'存储加密'**
  String get security_score_item_encryption_title;

  /// 「存储加密」项达标时的 detail；FBE/FDE 为技术术语保持原样。
  ///
  /// In zh, this message translates to:
  /// **'系统报告存储已加密（FBE/FDE）'**
  String get security_score_item_encryption_ok;

  /// 「存储加密」项未达标时的 detail。
  ///
  /// In zh, this message translates to:
  /// **'系统未报告存储已加密'**
  String get security_score_item_encryption_bad;

  /// 「存储加密」项的改进建议。
  ///
  /// In zh, this message translates to:
  /// **'确认系统存储加密已启用'**
  String get security_score_item_encryption_suggestion;

  /// 评分项「设备安全 · USB 调试」标题；USB 为技术术语。
  ///
  /// In zh, this message translates to:
  /// **'USB 调试'**
  String get security_score_item_adb_title;

  /// 「USB 调试」项达标时的 detail；ADB 为技术术语保持原样。
  ///
  /// In zh, this message translates to:
  /// **'ADB 调试已关闭'**
  String get security_score_item_adb_ok;

  /// 「USB 调试」项未达标时的 detail。
  ///
  /// In zh, this message translates to:
  /// **'ADB 调试已开启，连接电脑可获得高权限'**
  String get security_score_item_adb_bad;

  /// 「USB 调试」项的改进建议。
  ///
  /// In zh, this message translates to:
  /// **'不使用调试时关闭开发者选项中的 USB 调试'**
  String get security_score_item_adb_suggestion;

  /// 评分项「设备安全 · 开发者选项」标题。
  ///
  /// In zh, this message translates to:
  /// **'开发者选项'**
  String get security_score_item_dev_options_title;

  /// 「开发者选项」项达标时的 detail。
  ///
  /// In zh, this message translates to:
  /// **'开发者选项已关闭'**
  String get security_score_item_dev_options_ok;

  /// 「开发者选项」项开启但部分给分时的 detail，说明扣分情况。
  ///
  /// In zh, this message translates to:
  /// **'开发者选项已开启（保留 2 分）'**
  String get security_score_item_dev_options_bad;

  /// 「开发者选项」项的改进建议。
  ///
  /// In zh, this message translates to:
  /// **'日常使用建议关闭开发者选项'**
  String get security_score_item_dev_options_suggestion;

  /// 评分项「设备安全 · Root 迹象检测」标题；Root 为技术术语。
  ///
  /// In zh, this message translates to:
  /// **'Root 迹象检测'**
  String get security_score_item_root_title;

  /// 「Root 迹象检测」项达标时的 detail；su/test-keys/best-effort 为技术术语保持原样。
  ///
  /// In zh, this message translates to:
  /// **'未发现 su 路径或 test-keys 迹象（best-effort）'**
  String get security_score_item_root_ok;

  /// 「Root 迹象检测」项未达标时的 detail；「密盾」为应用名，与全局品牌名译法一致。
  ///
  /// In zh, this message translates to:
  /// **'检测到 root 迹象（su 文件或 test-keys）；密盾不阻断使用，但风险上升'**
  String get security_score_item_root_bad;

  /// 「Root 迹象检测」项的改进建议；Keystore 为技术术语保持原样。
  ///
  /// In zh, this message translates to:
  /// **'Root 设备请确认来源可信，并注意 Keystore 可能被绕过的风险'**
  String get security_score_item_root_suggestion;

  /// 评分项「应用防护 · 截屏保护」标题；与设置页同词保持一致。
  ///
  /// In zh, this message translates to:
  /// **'截屏保护'**
  String get security_score_item_screenshot_title;

  /// 「截屏保护」项达标时的 detail；FLAG_SECURE 为 Android 常量名保持原样。
  ///
  /// In zh, this message translates to:
  /// **'已开启 FLAG_SECURE / 敏感界面遮罩'**
  String get security_score_item_screenshot_ok;

  /// 「截屏保护」项未达标时的 detail。
  ///
  /// In zh, this message translates to:
  /// **'已关闭：最近任务/截屏可能暴露内容'**
  String get security_score_item_screenshot_bad;

  /// 「截屏保护」项的改进建议；「」引号样式与原文一致。
  ///
  /// In zh, this message translates to:
  /// **'开启「截屏保护」'**
  String get security_score_item_screenshot_suggestion;

  /// 「接近感应防护」评分项达标时的 detail。
  ///
  /// In zh, this message translates to:
  /// **'已开启：检测到遮挡时隐藏内容'**
  String get security_score_item_proximity_ok;

  /// 「接近感应防护」评分项未达标时的 detail。
  ///
  /// In zh, this message translates to:
  /// **'已关闭：旁人靠近时不会自动隐藏'**
  String get security_score_item_proximity_bad;

  /// 「接近感应防护」评分项的改进建议。
  ///
  /// In zh, this message translates to:
  /// **'开启「接近感应防护」'**
  String get security_score_item_proximity_suggestion;

  /// 评分项「应用防护 · 自动锁定时间」标题。
  ///
  /// In zh, this message translates to:
  /// **'自动锁定时间'**
  String get security_score_item_auto_lock_title;

  /// 自动锁定项 detail（≤60 秒档）；seconds 为设置中的自动锁定秒数。
  ///
  /// In zh, this message translates to:
  /// **'{seconds} 秒自动锁定'**
  String security_score_item_auto_lock_detail(Object seconds);

  /// 自动锁定项 detail（>60 秒档，标注偏长）；seconds 同上。
  ///
  /// In zh, this message translates to:
  /// **'{seconds} 秒自动锁定（偏长）'**
  String security_score_item_auto_lock_detail_long(Object seconds);

  /// 自动锁定项的改进建议，含推荐值。
  ///
  /// In zh, this message translates to:
  /// **'把自动锁定调到 30 秒以内（推荐 15 秒）'**
  String get security_score_item_auto_lock_suggestion;

  /// 「切后台立即锁定」评分项达标时的 detail。
  ///
  /// In zh, this message translates to:
  /// **'已开启：离开 App 立即要求解锁'**
  String get security_score_item_instant_lock_ok;

  /// 「切后台立即锁定」评分项未达标时的 detail。
  ///
  /// In zh, this message translates to:
  /// **'未开启：按自动锁定时间等待'**
  String get security_score_item_instant_lock_bad;

  /// 「切后台立即锁定」评分项的改进建议。
  ///
  /// In zh, this message translates to:
  /// **'开启「切后台立即锁定」'**
  String get security_score_item_instant_lock_suggestion;

  /// 评分项「应用防护 · 模糊预览」标题；与设置页同词保持一致。
  ///
  /// In zh, this message translates to:
  /// **'模糊预览'**
  String get security_score_item_blur_title;

  /// 「模糊预览」项达标时的 detail。
  ///
  /// In zh, this message translates to:
  /// **'已开启：缩略图/查看器/通知遮罩模糊'**
  String get security_score_item_blur_ok;

  /// 「模糊预览」项未达标时的 detail。
  ///
  /// In zh, this message translates to:
  /// **'未开启：缩略图直接可辨认'**
  String get security_score_item_blur_bad;

  /// 「模糊预览」项的改进建议。
  ///
  /// In zh, this message translates to:
  /// **'开启「模糊预览」'**
  String get security_score_item_blur_suggestion;

  /// 「自动切换系统输入法」评分项达标时的 detail；best-effort 为技术术语保持原样。
  ///
  /// In zh, this message translates to:
  /// **'已开启：密码输入时优先系统输入法（best-effort）'**
  String get security_score_item_ime_ok;

  /// 「自动切换系统输入法」评分项未达标时的 detail。
  ///
  /// In zh, this message translates to:
  /// **'已关闭：第三方输入法可能记录密码'**
  String get security_score_item_ime_bad;

  /// 「自动切换系统输入法」评分项的改进建议。
  ///
  /// In zh, this message translates to:
  /// **'开启「自动切换系统输入法」'**
  String get security_score_item_ime_suggestion;

  /// 评分项「应用防护 · 导出剥离 EXIF」标题；EXIF 为技术术语保持原样。
  ///
  /// In zh, this message translates to:
  /// **'导出剥离 EXIF'**
  String get security_score_item_exif_title;

  /// 「导出剥离 EXIF」项达标时的 detail。
  ///
  /// In zh, this message translates to:
  /// **'已开启：可解码 JPEG 导出时去除 EXIF/定位'**
  String get security_score_item_exif_ok;

  /// 「导出剥离 EXIF」项未达标时的 detail。
  ///
  /// In zh, this message translates to:
  /// **'已关闭：导出图片可能保留拍摄位置'**
  String get security_score_item_exif_bad;

  /// 「导出剥离 EXIF」项的改进建议；原文用「导出时剥离 EXIF」，与设置页开关名一致。
  ///
  /// In zh, this message translates to:
  /// **'开启「导出时剥离 EXIF」'**
  String get security_score_item_exif_suggestion;

  /// 「胁迫密码」评分项已设置时的 detail。
  ///
  /// In zh, this message translates to:
  /// **'已设置：可用胁迫密码进入独立诱饵库'**
  String get security_score_item_duress_ok;

  /// 「胁迫密码」评分项未设置时的 detail。
  ///
  /// In zh, this message translates to:
  /// **'未设置：被胁迫时没有诱饵入口'**
  String get security_score_item_duress_bad;

  /// 「胁迫密码」评分项的改进建议，语气为条件建议。
  ///
  /// In zh, this message translates to:
  /// **'如场景需要，设置胁迫密码（会创建独立诱饵库）'**
  String get security_score_item_duress_suggestion;

  /// 评分项「文件安全 · 密文对象与缩略图完整」标题。
  ///
  /// In zh, this message translates to:
  /// **'密文对象与缩略图完整'**
  String get security_score_item_structure_title;

  /// 结构完整项达标时的 detail；objectCount/thumbCount 为对象与缩略图文件数。
  ///
  /// In zh, this message translates to:
  /// **'对象 {objectCount} 个 / 缩略图 {thumbCount} 个，缺失 0、非密文 0'**
  String security_score_structure_detail_ok(
    Object objectCount,
    Object thumbCount,
  );

  /// 结构完整项异常时的 detail；missing 为缺失项数、nonCipher 为非密文文件数、orphan 为孤儿密文数（0 时省略该分句）。
  ///
  /// In zh, this message translates to:
  /// **'缺失 {missing} 项，非密文文件 {nonCipher} 个{orphan, plural, =0{} other{，孤儿密文 {orphan} 个}}'**
  String security_score_structure_detail_bad(
    Object missing,
    Object nonCipher,
    num orphan,
  );

  /// 结构完整项的改进建议；objects/thumbs/.cbox 为目录与扩展名保持原样不译。
  ///
  /// In zh, this message translates to:
  /// **'重新导入缺失条目或运行完整性检查；确认 objects/thumbs 下只有 .cbox 密文'**
  String get security_score_structure_suggestion;

  /// 评分项「文件安全 · 元数据与索引」标题。
  ///
  /// In zh, this message translates to:
  /// **'元数据与索引'**
  String get security_score_item_meta_index_title;

  /// 元数据与索引项 detail 模板；vault.meta/index.enc 为文件名保持原样，meta/index 取 security_status_* 状态词插值，中间「·」分隔符保留。
  ///
  /// In zh, this message translates to:
  /// **'vault.meta {meta} · index.enc {index}'**
  String security_score_meta_index_detail(Object index, Object meta);

  /// vault.meta 状态词之一（元数据与索引项 detail 插值用）。
  ///
  /// In zh, this message translates to:
  /// **'存在'**
  String get security_status_present;

  /// vault.meta 状态词之一（元数据与索引项 detail 插值用）。
  ///
  /// In zh, this message translates to:
  /// **'缺失'**
  String get security_status_missing;

  /// index.enc 状态词之一（已加载）。
  ///
  /// In zh, this message translates to:
  /// **'存在且已解密加载'**
  String get security_status_loaded;

  /// index.enc 状态词之一（缺失或未加载）。
  ///
  /// In zh, this message translates to:
  /// **'缺失/未加载'**
  String get security_status_not_loaded;

  /// 元数据与索引项的改进建议。
  ///
  /// In zh, this message translates to:
  /// **'检查保险箱元数据与索引；必要时从备份恢复'**
  String get security_score_meta_index_suggestion;

  /// 评分项「文件安全 · 无明文残留」标题。
  ///
  /// In zh, this message translates to:
  /// **'无明文残留'**
  String get security_score_item_plaintext_title;

  /// 无明文残留项达标时的 detail；.cbox 为扩展名保持原样。
  ///
  /// In zh, this message translates to:
  /// **'对象/缩略图均为 .cbox；未发现图片/视频/文档明文扩展名'**
  String get security_score_plaintext_detail_ok;

  /// 无明文残留项异常时的 detail；plaintextCount 为明文扩展名文件数、nonCipherCount 为非密文文件数。
  ///
  /// In zh, this message translates to:
  /// **'发现明文扩展名 {plaintextCount} 个、非密文文件 {nonCipherCount} 个'**
  String security_score_plaintext_detail_bad(
    Object nonCipherCount,
    Object plaintextCount,
  );

  /// 无明文残留项的改进建议；.cbox 与 vault 目录名为技术名词保持原样。
  ///
  /// In zh, this message translates to:
  /// **'清理保险箱目录中的明文/非 .cbox 文件；不要手动把解密内容放回 vault'**
  String get security_score_plaintext_suggestion;

  /// 评分项「文件安全 · 无临时文件残留」标题。
  ///
  /// In zh, this message translates to:
  /// **'无临时文件残留'**
  String get security_score_item_temp_title;

  /// 临时文件项达标时的 detail；.tmp/.part 为扩展名保持原样。
  ///
  /// In zh, this message translates to:
  /// **'未发现 .tmp / .part 残留'**
  String get security_score_temp_detail_ok;

  /// 临时文件项异常时的 detail；count 为残留文件数。
  ///
  /// In zh, this message translates to:
  /// **'发现 {count} 个 .tmp / .part 残留'**
  String security_score_temp_detail_bad(Object count);

  /// 临时文件项的改进建议。
  ///
  /// In zh, this message translates to:
  /// **'确认没有正在进行的导入/导出后，清理临时残留'**
  String get security_score_temp_suggestion;

  /// 评分项「文件安全 · 备份时效」标题；与备份页同词保持一致。
  ///
  /// In zh, this message translates to:
  /// **'备份时效'**
  String get security_score_item_backup_title;

  /// 从未备份时的 detail。
  ///
  /// In zh, this message translates to:
  /// **'尚未创建整库备份'**
  String get security_score_backup_none;

  /// 备份时效 detail（≤90 天内）；days 为距今天数，不进 arb 做日期格式化。
  ///
  /// In zh, this message translates to:
  /// **'最近备份于 {days} 天前'**
  String security_score_backup_detail(Object days);

  /// 备份时效 detail（>90 天，标注较久）；days 同上。
  ///
  /// In zh, this message translates to:
  /// **'最近备份于 {days} 天前（较久）'**
  String security_score_backup_detail_long(Object days);

  /// 备份时效项的改进建议；「数据与备份」为设置分组名，与设置页保持一致。
  ///
  /// In zh, this message translates to:
  /// **'在「数据与备份」中创建一份新的整库备份'**
  String get security_score_backup_suggestion;

  /// 顶部防篡改红色告警条右侧「×」按钮的 tooltip（IconButton tooltip）。
  ///
  /// In zh, this message translates to:
  /// **'关闭提醒'**
  String get security_tamper_dismiss_tooltip;

  /// 环境检测页主按钮在检测进行中的文案（DsButton label，loading 态）。
  ///
  /// In zh, this message translates to:
  /// **'检测中…'**
  String get security_env_check_running;

  /// 环境检测页主按钮初始文案（尚无报告时）。
  ///
  /// In zh, this message translates to:
  /// **'开始检测'**
  String get security_env_check_start;

  /// 环境检测页主按钮（已有报告，可再次检测）。
  ///
  /// In zh, this message translates to:
  /// **'重新检测'**
  String get security_env_check_retry;

  /// 环境检测页底部灰色说明文字（免责/边界说明）；Magisk DenyList/Zygisk/root 为技术名词保持原样。
  ///
  /// In zh, this message translates to:
  /// **'说明：本检测为只读探测，不执行任何清理/阻断操作，也不影响解锁与数据。检测结果仅供参考，不保证 100% 准确——隐藏 root（Magisk DenyList/Zygisk、改名/隐藏挂载等）可能绕过检测；「未发现」不代表设备一定未 root。'**
  String get security_env_check_disclaimer;

  /// 环境检测结果分组标题（group=root）。
  ///
  /// In zh, this message translates to:
  /// **'Root 痕迹（文件/目录）'**
  String get security_env_group_root;

  /// 环境检测结果分组标题（group=manager）。
  ///
  /// In zh, this message translates to:
  /// **'Root 管理器 / 相关应用'**
  String get security_env_group_manager;

  /// 环境检测结果分组标题（group=system）。
  ///
  /// In zh, this message translates to:
  /// **'系统签名与属性'**
  String get security_env_group_system;

  /// 环境检测结果分组标题（group=probe）。
  ///
  /// In zh, this message translates to:
  /// **'主动探测'**
  String get security_env_group_probe;

  /// 环境检测结果分组标题（未识别分组兜底）。
  ///
  /// In zh, this message translates to:
  /// **'其他'**
  String get security_env_group_other;

  /// 每个分组标题行右侧的计数（如「命中 3 / 12」）；hit 为命中数、total 为该组条目总数。
  ///
  /// In zh, this message translates to:
  /// **'命中 {hit} / {total}'**
  String security_env_hit_count(Object hit, Object total);

  /// 检测项条目右侧状态词（命中，红色）；英文 Hit。
  ///
  /// In zh, this message translates to:
  /// **'命中'**
  String get security_env_hit;

  /// 检测项条目右侧状态词（未命中，灰色）；英文 Not detected。
  ///
  /// In zh, this message translates to:
  /// **'未命中'**
  String get security_env_miss;

  /// 环境检测页顶部摘要卡主文案（检测进行中）。
  ///
  /// In zh, this message translates to:
  /// **'正在检测设备环境…'**
  String get security_env_checking;

  /// 环境检测页摘要卡主文案（发现风险）；count 为命中特征数。
  ///
  /// In zh, this message translates to:
  /// **'发现 {count} 项 root/风险特征'**
  String security_env_summary_suspicious(Object count);

  /// 环境检测页摘要卡主文案（检测不可用）。
  ///
  /// In zh, this message translates to:
  /// **'暂时无法确认设备环境'**
  String get security_env_summary_unknown;

  /// 环境检测页摘要卡主文案（未发现风险）。
  ///
  /// In zh, this message translates to:
  /// **'未发现 root 迹象'**
  String get security_env_summary_clean;

  /// 摘要卡发现风险时的说明段（警告语气）。
  ///
  /// In zh, this message translates to:
  /// **'下列特征常见于已 root / 刷机 / 调试环境的设备。Root 会降低本机防护效果（如离线猜解、键盘记录、解锁后内存抓取），请确认设备来源可信。'**
  String get security_env_summary_suspicious_detail;

  /// 环境检测失败且无原生错误信息时的兜底错误片段，插入 security_env_summary_error_detail 的 {error} 位。
  ///
  /// In zh, this message translates to:
  /// **'通道不可用'**
  String get security_env_channel_unavailable;

  /// 摘要卡检测失败时的说明段；error 为原生通道错误信息或 security_env_channel_unavailable 兜底值。
  ///
  /// In zh, this message translates to:
  /// **'检测未能执行（{error}）；不代表设备安全。'**
  String security_env_summary_error_detail(Object error);

  /// 摘要卡未发现风险时的说明段（含漏报免责）。
  ///
  /// In zh, this message translates to:
  /// **'本次检测未发现常见 root 特征。检测结果仅供参考，不保证 100% 准确，可能漏报。'**
  String get security_env_summary_clean_detail;

  /// 权限中心页 AppBar 标题；与设置入口「权限中心」为不同 key，译法保持一致。
  ///
  /// In zh, this message translates to:
  /// **'权限管理'**
  String get permission_page_title;

  /// 权限中心 AppBar 右侧刷新按钮的 tooltip。
  ///
  /// In zh, this message translates to:
  /// **'刷新权限状态'**
  String get permission_refresh_tooltip;

  /// 权限中心页顶部说明段；「密盾」为应用名、「去开启」须与 permission_action_go_enable 同词一致。
  ///
  /// In zh, this message translates to:
  /// **'这里集中列出密盾会用到的系统能力，以及小米「其他权限」对应的系统入口。只有你点击「去开启」时才会弹出系统授权；系统特殊权限由系统权限页管理。拒绝权限不会影响保险箱解锁与本地加解密。'**
  String get permission_intro;

  /// 权限中心第一分组标题（DsSection title），指向系统权限页。
  ///
  /// In zh, this message translates to:
  /// **'系统权限管理'**
  String get permission_section_system;

  /// 第一分组的 caption（段标题下方小字）。
  ///
  /// In zh, this message translates to:
  /// **'小米「其他权限」从这里打开'**
  String get permission_section_system_caption;

  /// 「系统权限管理」分组首个条目标题（测试断言同文本）。
  ///
  /// In zh, this message translates to:
  /// **'应用权限管理（系统）'**
  String get permission_system_all_title;

  /// 「应用权限管理（系统）」条目副文案，列举系统权限项。
  ///
  /// In zh, this message translates to:
  /// **'打开小米「其他权限」/系统应用权限页：剪贴板、设备动作与方向、应用列表、媒体音量控制、桌面快捷方式、锁屏显示、后台弹出界面、动态壁纸服务、链式启动管理等。'**
  String get permission_system_all_subtitle;

  /// 由系统管理、App 不直接申请的权限状态徽标文案；英文 System-managed。
  ///
  /// In zh, this message translates to:
  /// **'系统管理'**
  String get permission_status_system_managed;

  /// 系统入口类条目的操作按钮文案（应用权限管理/应用信息两条共用）。
  ///
  /// In zh, this message translates to:
  /// **'打开'**
  String get permission_action_open;

  /// 「系统权限管理」分组第二个条目标题。
  ///
  /// In zh, this message translates to:
  /// **'应用信息 / 电池与后台'**
  String get permission_system_app_details_title;

  /// 「应用信息 / 电池与后台」条目副文案。
  ///
  /// In zh, this message translates to:
  /// **'自启动、省电策略、后台运行限制等由系统「应用信息」页管理。'**
  String get permission_system_app_details_subtitle;

  /// 「应用信息 / 电池与后台」条目的状态徽标文案（系统管理入口）。
  ///
  /// In zh, this message translates to:
  /// **'系统'**
  String get permission_status_system;

  /// 权限中心第二分组标题（运行时可申请权限）。
  ///
  /// In zh, this message translates to:
  /// **'可主动申请的权限'**
  String get permission_section_requestable;

  /// 通知权限条目标题。
  ///
  /// In zh, this message translates to:
  /// **'通知权限'**
  String get permission_notifications_title;

  /// 通知权限条目副文案（设备支持运行时申请时）。
  ///
  /// In zh, this message translates to:
  /// **'用于视频播放时显示通知栏 / 锁屏媒体控制与进度。不开启仍可正常在本机播放。'**
  String get permission_notifications_subtitle_runtime;

  /// 通知权限条目副文案（设备不支持运行时申请/需去系统设置时）。
  ///
  /// In zh, this message translates to:
  /// **'当前系统没有运行时通知权限；如通知被关闭，可到系统设置中重新允许。'**
  String get permission_notifications_subtitle_none;

  /// 权限状态徽标（已授予）；英文 Granted。与 security_status_enabled「已启用」区分。
  ///
  /// In zh, this message translates to:
  /// **'已允许'**
  String get permission_status_granted;

  /// 权限状态徽标（未授予）；英文 Not granted。
  ///
  /// In zh, this message translates to:
  /// **'未允许'**
  String get permission_status_denied;

  /// 通知权限条目的操作按钮文案（需跳系统通知设置时）。
  ///
  /// In zh, this message translates to:
  /// **'打开通知设置'**
  String get permission_action_open_notification_settings;

  /// 旧版存储权限条目的操作按钮文案（需跳系统应用设置时）。
  ///
  /// In zh, this message translates to:
  /// **'打开应用设置'**
  String get permission_action_open_app_settings;

  /// 权限条目的操作按钮文案（可直接发起系统授权时）；permission_intro 中引用同词。
  ///
  /// In zh, this message translates to:
  /// **'去开启'**
  String get permission_action_go_enable;

  /// 旧版存储权限条目标题（仅 Android 10 及以下适用时显示）。
  ///
  /// In zh, this message translates to:
  /// **'旧版存储读写权限'**
  String get permission_legacy_storage_title;

  /// 旧版存储权限条目副文案；Android 版本号保持原样。
  ///
  /// In zh, this message translates to:
  /// **'Android 10 及以下用于删除导入的原文件与兼容旧目录访问。Android 11+ 已改用系统选择器授权，无需此权限。'**
  String get permission_legacy_storage_subtitle;

  /// 权限中心第三分组标题（一次性/按次授权说明）。
  ///
  /// In zh, this message translates to:
  /// **'按次授权（无需常驻权限）'**
  String get permission_section_on_demand;

  /// 按次授权说明条目标题（相册/视频导入）。
  ///
  /// In zh, this message translates to:
  /// **'相册 / 视频导入'**
  String get permission_info_album_title;

  /// 相册/视频导入条目副文案。
  ///
  /// In zh, this message translates to:
  /// **'通过系统照片选择器只读取你本次勾选的项目，不会获得整个媒体库的访问权。'**
  String get permission_info_album_subtitle;

  /// 按次授权说明条目标题（文件/文件夹导入）。
  ///
  /// In zh, this message translates to:
  /// **'文件 / 文件夹导入'**
  String get permission_info_files_title;

  /// 文件/文件夹导入条目副文案。
  ///
  /// In zh, this message translates to:
  /// **'由系统文件选择器按次授予读取权限；删除原文件还需要来源支持写权限或系统删除确认。'**
  String get permission_info_files_subtitle;

  /// 按次授权说明条目标题（删除原文件）。
  ///
  /// In zh, this message translates to:
  /// **'删除原文件'**
  String get permission_info_delete_title;

  /// 删除原文件条目副文案；Android 版本号保持原样。
  ///
  /// In zh, this message translates to:
  /// **'Android 11+ 选择删除时会由系统弹出删除确认；取消/只读来源会保留原文件并明确提示。'**
  String get permission_info_delete_subtitle;

  /// 按次授权说明条目标题（生物识别确认）。
  ///
  /// In zh, this message translates to:
  /// **'生物识别确认'**
  String get permission_info_biometric_title;

  /// 生物识别确认条目副文案，说明用途边界。
  ///
  /// In zh, this message translates to:
  /// **'仅用于导出、永久删除等已解锁操作的二次确认，不会用作免密解锁入口。'**
  String get permission_info_biometric_subtitle;

  /// 权限中心第四分组标题（小米 ROM 专项逐项说明）。
  ///
  /// In zh, this message translates to:
  /// **'小米「其他权限」逐项说明'**
  String get permission_section_miui;

  /// 第四分组 caption（操作提示小字）。
  ///
  /// In zh, this message translates to:
  /// **'点按任一项打开系统权限页'**
  String get permission_section_miui_caption;

  /// 小米「其他权限」逐项行标题（剪贴板）。
  ///
  /// In zh, this message translates to:
  /// **'剪贴板（读取 / 写入）'**
  String get permission_clipboard_title;

  /// 剪贴板逐项行副文案（说明用途与开关位置）。
  ///
  /// In zh, this message translates to:
  /// **'复制密码、文本等使用系统剪贴板；具体开关在系统权限页'**
  String get permission_clipboard_subtitle;

  /// 小米「其他权限」逐项行标题（设备动作与方向）。
  ///
  /// In zh, this message translates to:
  /// **'获取设备动作与方向'**
  String get permission_motion_title;

  /// 设备动作与方向逐项行副文案；「接近感应防护」与设置页同词一致。
  ///
  /// In zh, this message translates to:
  /// **'接近感应防护会读取距离传感器；具体开关在系统权限页'**
  String get permission_motion_subtitle;

  /// 小米「其他权限」逐项行标题（应用列表）。
  ///
  /// In zh, this message translates to:
  /// **'获取应用列表'**
  String get permission_app_list_title;

  /// 应用列表逐项行副文案；「伪装壳」与设置页同词一致。
  ///
  /// In zh, this message translates to:
  /// **'伪装壳形象为内置原创图标清单；系统页可查看/管理'**
  String get permission_app_list_subtitle;

  /// 小米「其他权限」逐项行标题（媒体音量控制）。
  ///
  /// In zh, this message translates to:
  /// **'媒体音量控制'**
  String get permission_media_volume_title;

  /// 媒体音量控制逐项行副文案；MODIFY_AUDIO_SETTINGS 为权限常量名保持原样。
  ///
  /// In zh, this message translates to:
  /// **'视频手势调节媒体音量（MODIFY_AUDIO_SETTINGS，安装时授予）'**
  String get permission_media_volume_subtitle;

  /// 小米「其他权限」逐项行标题（桌面快捷方式）。
  ///
  /// In zh, this message translates to:
  /// **'桌面快捷方式'**
  String get permission_shortcut_title;

  /// 桌面快捷方式逐项行副文案（App 不申请类说明）。
  ///
  /// In zh, this message translates to:
  /// **'本 App 不创建桌面快捷方式；可在系统权限页查看'**
  String get permission_shortcut_subtitle;

  /// 小米「其他权限」逐项行标题（锁屏显示）。
  ///
  /// In zh, this message translates to:
  /// **'锁屏显示'**
  String get permission_lock_screen_title;

  /// 锁屏显示逐项行副文案。
  ///
  /// In zh, this message translates to:
  /// **'媒体播放通知/锁屏媒体控制由系统权限中心管理'**
  String get permission_lock_screen_subtitle;

  /// 小米「其他权限」逐项行标题（后台弹出界面）。
  ///
  /// In zh, this message translates to:
  /// **'后台弹出界面'**
  String get permission_background_popup_title;

  /// 后台弹出界面逐项行副文案；PiP 为技术术语保持原样。
  ///
  /// In zh, this message translates to:
  /// **'本 App 不申请后台弹出界面；PiP 小窗使用系统画中画能力'**
  String get permission_background_popup_subtitle;

  /// 小米「其他权限」逐项行标题（动态壁纸服务）。
  ///
  /// In zh, this message translates to:
  /// **'动态壁纸服务'**
  String get permission_wallpaper_title;

  /// 动态壁纸服务逐项行副文案（App 不申请类说明）。
  ///
  /// In zh, this message translates to:
  /// **'本 App 不提供动态壁纸服务'**
  String get permission_wallpaper_subtitle;

  /// 小米「其他权限」逐项行标题（链式启动管理）。
  ///
  /// In zh, this message translates to:
  /// **'链式启动管理'**
  String get permission_chain_launch_title;

  /// 链式启动管理逐项行副文案（App 不申请类说明）。
  ///
  /// In zh, this message translates to:
  /// **'本 App 不申请关联启动/链式启动；可在系统权限页查看'**
  String get permission_chain_launch_subtitle;

  /// 小米「其他权限」逐项行标题（短信/彩信/附近设备）。
  ///
  /// In zh, this message translates to:
  /// **'短信 / 彩信 / 附近设备'**
  String get permission_sms_nfc_title;

  /// 短信/彩信/附近设备逐项行副文案（App 不申请类说明）。
  ///
  /// In zh, this message translates to:
  /// **'本 App 不申请短信、彩信或附近设备权限'**
  String get permission_sms_nfc_subtitle;

  /// App 明确不申请的权限状态徽标文案；英文 Not requested。
  ///
  /// In zh, this message translates to:
  /// **'不申请'**
  String get permission_status_not_requested;

  /// 权限中心最后一个分组标题（克制清单）。
  ///
  /// In zh, this message translates to:
  /// **'不申请的敏感权限'**
  String get permission_section_restrained;

  /// 「不申请的敏感权限」分组内说明条目标题。
  ///
  /// In zh, this message translates to:
  /// **'保持克制'**
  String get permission_restrained_title;

  /// 「保持克制」条目副文案，列举不申请的敏感权限。
  ///
  /// In zh, this message translates to:
  /// **'不申请悬浮窗、后台弹窗、无障碍、设备管理、通讯录、定位、相机或麦克风权限。'**
  String get permission_restrained_subtitle;

  /// 权限中心底部居中 TextButton 文案（跳系统通知设置）。
  ///
  /// In zh, this message translates to:
  /// **'打开系统通知设置'**
  String get permission_action_open_system_notification_settings;

  /// 权限中心页脚灰色小字（可查询权限状态时）；sdk 为 API 级别数字，Android API 为技术词保持原样。
  ///
  /// In zh, this message translates to:
  /// **'当前 Android API {sdk}。权限状态会随系统设置变化，返回此页时自动刷新。'**
  String permission_footer_sdk(Object sdk);

  /// 权限中心页脚灰色小字（无法查询权限状态时）。
  ///
  /// In zh, this message translates to:
  /// **'当前环境不支持查询系统权限状态（桌面/测试会自动降级）。'**
  String get permission_footer_unsupported;

  /// 权限条目操作按钮在发起系统授权请求中的文案（替换按钮 label）。
  ///
  /// In zh, this message translates to:
  /// **'请求中…'**
  String get permission_action_requesting;

  /// 设置项「关闭」档位显示名，多处复用：① 片头跳过/片尾跳过条目 trailing（0 时）与选项弹层 label；② 响度增强条目 trailing（0 dB 时）与选项 label；③ 预览遮挡条目 trailing 与「关闭」选项 label。语气中性状态词。与 security 分片 security_unlock_delay_off 文案相同但场景不同，合并时如需归并可提升为通用 key。
  ///
  /// In zh, this message translates to:
  /// **'关闭'**
  String get settings_off;

  /// 选项弹层中标注默认档的副文案（SettingOption subtitle），多处复用：网格列数「3 列」、网格间距「5 dp」、快进/快退步长「10 秒」、大文件筛选阈值「10 MB」、回收站保留期「30 天」、双击缩放倍率「2.5x」。语气为中性标注；与「默认（推荐）」「默认（3.0x）」等带括号的完整文案是不同 key。
  ///
  /// In zh, this message translates to:
  /// **'默认'**
  String get settings_default;

  /// 「外观」文案两处共用：① 设置 → 外观二级页的 AppBar 标题（_SubPageScaffold title）；② 首页设置 Tab「设置分类」段的「外观」入口条目标题（home_shell，副标题归 home 分片）。英文 Appearance。
  ///
  /// In zh, this message translates to:
  /// **'外观'**
  String get settings_appearance_title;

  /// 外观页「主题」设置段的段标题（DsSection title），位于语言段之下、界面段之上。
  ///
  /// In zh, this message translates to:
  /// **'主题'**
  String get settings_theme_section_title;

  /// 「主题模式」文案两处共用：① 外观页主题段条目标题（DsListTile title，trailing 显示当前档）；② 主题模式三选弹层（showThemeModeSheet）标题。语气为设置项名称。
  ///
  /// In zh, this message translates to:
  /// **'主题模式'**
  String get settings_theme_mode_title;

  /// 主题模式三选弹层顶部的说明文字（showSettingOptionsSheet description），解释跟随系统的行为。
  ///
  /// In zh, this message translates to:
  /// **'选择界面外观；跟随系统会随系统深色模式自动切换'**
  String get settings_theme_mode_description;

  /// 主题模式档位显示名「浅色」（themeModeLabel 返回值与三选弹层 option label 共用）；英文 Light。与深色/跟随系统成组。
  ///
  /// In zh, this message translates to:
  /// **'浅色'**
  String get settings_theme_light;

  /// 主题模式三选弹层中「浅色」选项的副文案（SettingOption subtitle），说明默认背景色。
  ///
  /// In zh, this message translates to:
  /// **'默认白色背景'**
  String get settings_theme_light_subtitle;

  /// 主题模式档位显示名「深色」（themeModeLabel 与选项 label 共用）；英文 Dark。
  ///
  /// In zh, this message translates to:
  /// **'深色'**
  String get settings_theme_dark;

  /// 主题模式三选弹层中「深色」选项的副文案，说明默认背景色。
  ///
  /// In zh, this message translates to:
  /// **'默认黑色背景'**
  String get settings_theme_dark_subtitle;

  /// 主题模式档位「跟随系统」（themeModeLabel 与选项 label 共用）。与主 arb 的 settings_language_follow_system（语言段）文案相同但为不同 key，英文须同为 Follow system 保持一致。
  ///
  /// In zh, this message translates to:
  /// **'跟随系统'**
  String get settings_theme_follow_system;

  /// 主题模式三选弹层中「跟随系统」选项的副文案，说明跟随系统深色模式。
  ///
  /// In zh, this message translates to:
  /// **'随系统深色模式自动切换'**
  String get settings_theme_follow_system_subtitle;

  /// 外观页主题段「深色时间表」开关条目标题（DsSwitchTile title）；开启后下方展开深色开始/结束时间两个条目。
  ///
  /// In zh, this message translates to:
  /// **'深色时间表'**
  String get settings_dark_schedule_title;

  /// 「深色时间表」开关在开启态的副文案（st.darkScheduleEnabled=true）。
  ///
  /// In zh, this message translates to:
  /// **'到点自动切换深色，支持跨午夜'**
  String get settings_dark_schedule_on_subtitle;

  /// 「深色时间表」开关在关闭态的副文案，说明关闭后回到按主题模式判断。括号为全角中文括号，与原文一致。
  ///
  /// In zh, this message translates to:
  /// **'关闭（按主题模式）'**
  String get settings_dark_schedule_off_subtitle;

  /// 「深色开始时间」文案两处共用：① 深色时间表开启后显示的条目标题（trailing 为 HH:00 时间，时间格式不进 arb）；② 点开的 24 小时选项弹层标题。
  ///
  /// In zh, this message translates to:
  /// **'深色开始时间'**
  String get settings_dark_schedule_from_title;

  /// 「深色开始时间」24 小时选项弹层顶部说明（showSettingOptionsSheet description）。
  ///
  /// In zh, this message translates to:
  /// **'到点自动进入深色模式（支持跨午夜）'**
  String get settings_dark_schedule_from_description;

  /// 「深色结束时间」文案两处共用：条目标题与 24 小时选项弹层标题；trailing 为 HH:00 时间格式（不进 arb）。
  ///
  /// In zh, this message translates to:
  /// **'深色结束时间'**
  String get settings_dark_schedule_to_title;

  /// 「深色结束时间」24 小时选项弹层顶部说明；「浅色」「跟随系统」与主题模式档位同词（settings_theme_light / settings_theme_follow_system），译法须一致。
  ///
  /// In zh, this message translates to:
  /// **'到点自动切回浅色 / 跟随系统'**
  String get settings_dark_schedule_to_description;

  /// 外观页「界面」设置段的段标题（DsSection title），含液态玻璃、网格、缩略图、触感与动效等条目。
  ///
  /// In zh, this message translates to:
  /// **'界面'**
  String get settings_interface_section_title;

  /// 「液态玻璃」文案两处共用：① 界面条目标题（trailing 显示完整/轻量）；② 档位选项弹层标题。
  ///
  /// In zh, this message translates to:
  /// **'液态玻璃'**
  String get settings_glass_title;

  /// 「液态玻璃」两选弹层顶部说明，对比完整/轻量两档差异；GPU 为技术术语保持原样。
  ///
  /// In zh, this message translates to:
  /// **'完整档高光/折射更丰富但更耗 GPU；轻量档保留玻璃胶囊与弹簧，更流畅'**
  String get settings_glass_description;

  /// 液态玻璃档位显示名「完整」（条目 trailing 与选项 label 共用）；英文 Full。与轻量成对。
  ///
  /// In zh, this message translates to:
  /// **'完整'**
  String get settings_glass_full;

  /// 「液态玻璃」弹层中「完整」选项的副文案，说明效果与适用设备。
  ///
  /// In zh, this message translates to:
  /// **'高光/内容折射更丰富，高刷设备更佳'**
  String get settings_glass_full_subtitle;

  /// 液态玻璃档位显示名「轻量」（条目 trailing 与选项 label 共用）；英文 Lite（非 Light，避免与主题「浅色」混淆）。
  ///
  /// In zh, this message translates to:
  /// **'轻量'**
  String get settings_glass_lite;

  /// 「液态玻璃」弹层中「轻量」选项的副文案，标注推荐档；「·」分隔符与原文一致。
  ///
  /// In zh, this message translates to:
  /// **'推荐 · 流畅优先'**
  String get settings_glass_lite_subtitle;

  /// 「网格列数」文案两处共用：① 界面条目标题；② 2/3/4 列三选弹层标题。
  ///
  /// In zh, this message translates to:
  /// **'网格列数'**
  String get settings_grid_columns_title;

  /// 「网格列数」三选弹层顶部说明，提示手势快捷调整方式。
  ///
  /// In zh, this message translates to:
  /// **'也可在网格上双指捏合快速调整'**
  String get settings_grid_columns_description;

  /// 网格列数的数值显示（条目 trailing 与「2 列/3 列/4 列」选项 label 共用）；count 为列数（int）。中英均用 ICU plural 保证参数类型一致，中文仅 =1/other 分支，英文补单复数。
  ///
  /// In zh, this message translates to:
  /// **'{count,plural, =1{1 列} other{{count} 列}}'**
  String settings_grid_columns_value(num count);

  /// 「网格圆角」文案两处共用：① 界面条目标题（trailing 为「N dp」，dp 为技术单位不进 arb）；② 圆角档位选项弹层标题。
  ///
  /// In zh, this message translates to:
  /// **'网格圆角'**
  String get settings_grid_corner_title;

  /// 「网格圆角」档位弹层顶部说明，解释该设置作用的对象。
  ///
  /// In zh, this message translates to:
  /// **'图片/视频缩略图卡片的圆角大小'**
  String get settings_grid_corner_description;

  /// 「网格圆角」弹层中「8 dp」选项的副文案，说明小圆角观感。
  ///
  /// In zh, this message translates to:
  /// **'更方正'**
  String get settings_grid_corner_option_square_subtitle;

  /// 「网格圆角」弹层中「16 dp」选项的副文案，标注默认推荐档；与单字 settings_default「默认」是不同 key（文案含括号说明）。
  ///
  /// In zh, this message translates to:
  /// **'默认（推荐）'**
  String get settings_grid_corner_option_default_subtitle;

  /// 「网格圆角」弹层中「24 dp」选项的副文案，说明大圆角观感。
  ///
  /// In zh, this message translates to:
  /// **'更圆润'**
  String get settings_grid_corner_option_round_subtitle;

  /// 「网格间距」文案两处共用：① 界面条目标题（trailing 为「N dp」）；② 间距档位选项弹层标题。
  ///
  /// In zh, this message translates to:
  /// **'网格间距'**
  String get settings_grid_spacing_title;

  /// 「网格间距」档位弹层顶部说明，解释该设置的含义。
  ///
  /// In zh, this message translates to:
  /// **'相邻缩略图之间的留白'**
  String get settings_grid_spacing_description;

  /// 「网格间距」弹层中「2 dp」选项的副文案，说明小间距观感。
  ///
  /// In zh, this message translates to:
  /// **'更紧凑'**
  String get settings_grid_spacing_option_compact_subtitle;

  /// 「网格间距」弹层中「10 dp」选项的副文案，说明大间距观感。
  ///
  /// In zh, this message translates to:
  /// **'更疏朗'**
  String get settings_grid_spacing_option_spacious_subtitle;

  /// 「缩略图质量」文案两处共用：① 界面条目标题（含 subtitle，trailing 为「N px」）；② 档位选项弹层标题。
  ///
  /// In zh, this message translates to:
  /// **'缩略图质量'**
  String get settings_thumb_quality_title;

  /// 「缩略图质量」文案两处共用：① 界面条目的 subtitle（DsListTile subtitle）；② 档位选项弹层顶部说明（showSettingOptionsSheet description）。说明设置的生效范围。
  ///
  /// In zh, this message translates to:
  /// **'对之后导入的图片/视频缩略图生效'**
  String get settings_thumb_quality_description;

  /// 「缩略图质量」弹层中「256 px」选项的副文案，说明低分辨率省内存。
  ///
  /// In zh, this message translates to:
  /// **'更省内存'**
  String get settings_thumb_quality_option_memory_subtitle;

  /// 「缩略图质量」弹层中「512 px」选项的副文案，标注均衡推荐档。
  ///
  /// In zh, this message translates to:
  /// **'平衡（推荐）'**
  String get settings_thumb_quality_option_balanced_subtitle;

  /// 「缩略图质量」弹层中「1024 px」选项的副文案，说明高分辨率的取舍。
  ///
  /// In zh, this message translates to:
  /// **'更清晰，占内存更多'**
  String get settings_thumb_quality_option_sharp_subtitle;

  /// 界面段「时间轴分组」开关条目标题（DsSwitchTile title）。
  ///
  /// In zh, this message translates to:
  /// **'时间轴分组'**
  String get settings_timeline_grouped_title;

  /// 「时间轴分组」开关的副文案，说明分组维度；箭头「→」与原文一致。
  ///
  /// In zh, this message translates to:
  /// **'按年 → 日分组展示'**
  String get settings_timeline_grouped_subtitle;

  /// 界面段「触感反馈」开关条目标题（DsSwitchTile title）；开启后下方出现「触感强度」条目。
  ///
  /// In zh, this message translates to:
  /// **'触感反馈'**
  String get settings_haptic_title;

  /// 「触感反馈」开关的副文案，说明触发触觉反馈的操作类型。
  ///
  /// In zh, this message translates to:
  /// **'选择、多选等操作的触觉反馈'**
  String get settings_haptic_subtitle;

  /// 「触感强度」文案两处共用：① 触感反馈开启后显示的条目标题（trailing 显示 轻/中/强）；② 三选弹层标题。
  ///
  /// In zh, this message translates to:
  /// **'触感强度'**
  String get settings_haptic_strength_title;

  /// 触感强度档位「轻」（条目 trailing 与选项 label 共用）；英文 Light（与主题「浅色」Light 同词，语境不同）。
  ///
  /// In zh, this message translates to:
  /// **'轻'**
  String get settings_haptic_light;

  /// 触感强度档位「中」（条目 trailing 与选项 label 共用）；英文 Medium。与 viewer 分片 viewer_editor_brush_medium「中」文案相同但场景不同。
  ///
  /// In zh, this message translates to:
  /// **'中'**
  String get settings_haptic_medium;

  /// 触感强度档位「强」（条目 trailing 与选项 label 共用）；英文 Strong。
  ///
  /// In zh, this message translates to:
  /// **'强'**
  String get settings_haptic_heavy;

  /// 界面段「减少动效」开关条目标题（DsSwitchTile title）。
  ///
  /// In zh, this message translates to:
  /// **'减少动效'**
  String get settings_reduce_motion_title;

  /// 「减少动效」开关的副文案，说明关闭的动效范围与保留的淡化时长；数字范围与单位按原文（约 100–300ms）。
  ///
  /// In zh, this message translates to:
  /// **'取消位移/缩放/弹簧；Tab 切页与页面进入/返回仅保留淡化（约 100–300ms）'**
  String get settings_reduce_motion_subtitle;

  /// 「页面切换动效」文案两处共用：① 界面条目标题（ValueKey appearance.appTransition，trailing 显示当前风格）；② 风格三选弹层标题。
  ///
  /// In zh, this message translates to:
  /// **'页面切换动效'**
  String get settings_page_transition_title;

  /// 「页面切换动效」条目 subtitle，说明作用范围与减少动效开启时的行为；比弹层 description 多后半句，两者是不同 key。
  ///
  /// In zh, this message translates to:
  /// **'底部 Tab 切换与页面进入/返回的过渡风格；减少动效开启时统一退化为淡化'**
  String get settings_page_transition_subtitle;

  /// 「页面切换动效」三选弹层顶部说明（showSettingOptionsSheet description），为条目 subtitle 的前半句，无后半句。
  ///
  /// In zh, this message translates to:
  /// **'底部 Tab 切换与页面进入/返回的过渡风格'**
  String get settings_page_transition_description;

  /// 页面切换动效档位「淡入淡出」（条目 trailing 与选项 label 共用）；英文 Fade。
  ///
  /// In zh, this message translates to:
  /// **'淡入淡出'**
  String get settings_page_transition_fade;

  /// 「页面切换动效」弹层中「淡入淡出」选项的副文案，标注推荐档。
  ///
  /// In zh, this message translates to:
  /// **'旧页淡出、新页淡入叠加（推荐）'**
  String get settings_page_transition_fade_subtitle;

  /// 页面切换动效档位「滑动」（条目 trailing 与选项 label 共用）；英文 Slide。
  ///
  /// In zh, this message translates to:
  /// **'滑动'**
  String get settings_page_transition_slide;

  /// 「页面切换动效」弹层中「滑动」选项的副文案，描述运动方向。
  ///
  /// In zh, this message translates to:
  /// **'新页从右滑入、旧页左移'**
  String get settings_page_transition_slide_subtitle;

  /// 页面切换动效档位「缩放淡入」（条目 trailing 与选项 label 共用）；英文 Zoom fade。
  ///
  /// In zh, this message translates to:
  /// **'缩放淡入'**
  String get settings_page_transition_zoom;

  /// 「页面切换动效」弹层中「缩放淡入」选项的副文案，描述动效组成；「+」与原文一致。
  ///
  /// In zh, this message translates to:
  /// **'新页轻微缩放 + 淡入'**
  String get settings_page_transition_zoom_subtitle;

  /// 外观页底部「相册分类」设置段的段标题（DsSection title，ValueKey appearance.capsules）。
  ///
  /// In zh, this message translates to:
  /// **'相册分类'**
  String get settings_album_section_title;

  /// 「相册分类」段入口条目标题（DsListTile title），点击打开分类胶囊编辑面板（showCapsuleEditorSheet）。
  ///
  /// In zh, this message translates to:
  /// **'分类胶囊管理'**
  String get settings_capsule_manager_title;

  /// 「分类胶囊管理」条目的副文案，列举面板能力；「·」分隔符与原文一致。
  ///
  /// In zh, this message translates to:
  /// **'显示/隐藏预设 · 排序 · 新建自定义筛选胶囊'**
  String get settings_capsule_manager_subtitle;

  /// 「安全」文案三处共用：① 设置 → 安全二级页 AppBar 标题（_SubPageScaffold title）；② 页内首个设置段段标题（DsSection title）；③ 首页设置 Tab「设置分类」段的「安全」入口条目标题（home_shell，副标题归 home 分片）。英文 Security。与「安全（进阶）」段（security 分片 security_section_title）区分。
  ///
  /// In zh, this message translates to:
  /// **'安全'**
  String get settings_security_title;

  /// 安全页「自动锁定」文案两处共用：① 条目标题（trailing 为「N 秒」）；② 秒/分钟选项弹层标题。与安全评分项「自动锁定时间」（security 分片）同词近义，译法保持一致。
  ///
  /// In zh, this message translates to:
  /// **'自动锁定'**
  String get settings_auto_lock_title;

  /// 「自动锁定」选项弹层顶部说明，解释触发时机与延后条件；语气为中性说明。
  ///
  /// In zh, this message translates to:
  /// **'切到后台后经过该时间自动锁定；导入/导出、画中画或后台播放进行中会延后锁定'**
  String get settings_auto_lock_description;

  /// 秒数显示，多处复用：① 自动锁定条目 trailing（如 15 秒）与 15/30/60/120/300 秒选项 label；② 片头跳过/片尾跳过条目 trailing 与 3/5/10/15 秒选项 label；③ 快进/快退步长条目 trailing 与 5/10/15/30 秒选项 label。seconds 为整数秒数（int），中英均用 ICU plural 保证参数类型一致。
  ///
  /// In zh, this message translates to:
  /// **'{seconds,plural, =1{1 秒} other{{seconds} 秒}}'**
  String settings_seconds_value(num seconds);

  /// 分钟数显示：自动锁定选项弹层中 1/2/5 分钟三个选项的 label（及对应语境的数值展示）。minutes 为整数（int），中英均用 ICU plural。
  ///
  /// In zh, this message translates to:
  /// **'{minutes,plural, =1{1 分钟} other{{minutes} 分钟}}'**
  String settings_minutes_value(num minutes);

  /// 安全页「截屏保护」开关条目标题（DsSwitchTile title）；与 security 分片 security_score_item_screenshot_title（评分项标题）文案相同但场景不同，英文同为 Screenshot protection 保持一致。
  ///
  /// In zh, this message translates to:
  /// **'截屏保护'**
  String get settings_screenshot_protection_title;

  /// 「截屏保护」开关的副文案，说明保护范围；语气为功能说明。
  ///
  /// In zh, this message translates to:
  /// **'禁止截屏与最近任务预览；解锁/密码页面始终受保护'**
  String get settings_screenshot_protection_subtitle;

  /// 安全页「预览遮挡」文案两处共用：① 条目标题（ValueKey security.previewVeil，trailing 显示当前遮挡模式）；② 模式选项弹层标题。
  ///
  /// In zh, this message translates to:
  /// **'预览遮挡'**
  String get settings_preview_veil_title;

  /// 「预览遮挡」文案两处共用：① 条目 subtitle（DsListTile subtitle）；② 模式选项弹层顶部说明（showSettingOptionsSheet description）。FLAG_SECURE 为 Android 常量名保持原样。
  ///
  /// In zh, this message translates to:
  /// **'遮挡缩略图内容防肩窥；截图防泄由截屏保护（FLAG_SECURE）负责'**
  String get settings_preview_veil_description;

  /// 「预览遮挡」弹层中「关闭」选项（settings_off）的副文案，说明关闭态行为。
  ///
  /// In zh, this message translates to:
  /// **'缩略图原样显示'**
  String get settings_preview_veil_off_subtitle;

  /// 预览遮挡模式显示名「马赛克」（条目 trailing 用）；英文 Mosaic。选项 label 为带推荐后缀的 settings_preview_veil_mosaic_option。
  ///
  /// In zh, this message translates to:
  /// **'马赛克'**
  String get settings_preview_veil_mosaic;

  /// 「预览遮挡」弹层中马赛克选项的 label（带「（推荐）」后缀），与条目 trailing 的纯「马赛克」（settings_preview_veil_mosaic）是不同 key。
  ///
  /// In zh, this message translates to:
  /// **'马赛克（推荐）'**
  String get settings_preview_veil_mosaic_option;

  /// 「预览遮挡」弹层中马赛克选项的副文案，说明遮挡效果与开销；GPU 为技术术语。
  ///
  /// In zh, this message translates to:
  /// **'硬边像素块遮挡，几乎零 GPU 开销'**
  String get settings_preview_veil_mosaic_subtitle;

  /// 预览遮挡模式显示名「软边马赛克」（条目 trailing 与选项 label 共用）；英文 Soft-edge mosaic。
  ///
  /// In zh, this message translates to:
  /// **'软边马赛克'**
  String get settings_preview_veil_mosaic_soft;

  /// 「预览遮挡」弹层中软边马赛克选项的副文案。
  ///
  /// In zh, this message translates to:
  /// **'柔和像素块遮挡，零 GPU 开销'**
  String get settings_preview_veil_mosaic_soft_subtitle;

  /// 预览遮挡模式显示名「色块化」（条目 trailing 与选项 label 共用）；英文 Color blocks。
  ///
  /// In zh, this message translates to:
  /// **'色块化'**
  String get settings_preview_veil_block;

  /// 「预览遮挡」弹层中色块化选项的副文案，说明效果与解码开销。
  ///
  /// In zh, this message translates to:
  /// **'纯色块拼贴，遮挡更强、解码更省'**
  String get settings_preview_veil_block_subtitle;

  /// 预览遮挡模式显示名「涂抹」（条目 trailing 与选项 label 共用）；英文 Smear。
  ///
  /// In zh, this message translates to:
  /// **'涂抹'**
  String get settings_preview_veil_smear;

  /// 「预览遮挡」弹层中涂抹选项的副文案，说明处理方式为一次性。
  ///
  /// In zh, this message translates to:
  /// **'流动涂抹遮挡，一次性处理无持续开销'**
  String get settings_preview_veil_smear_subtitle;

  /// 预览遮挡模式显示名「油画」（条目 trailing 与选项 label 共用）；英文 Oil painting。
  ///
  /// In zh, this message translates to:
  /// **'油画'**
  String get settings_preview_veil_oil;

  /// 「预览遮挡」弹层中油画选项的副文案，说明处理方式为一次性。
  ///
  /// In zh, this message translates to:
  /// **'油画色块遮挡，一次性处理无持续开销'**
  String get settings_preview_veil_oil_subtitle;

  /// 预览遮挡模式显示名「半色调」（条目 trailing 与选项 label 共用）；英文 Halftone（印刷网点术语）。
  ///
  /// In zh, this message translates to:
  /// **'半色调'**
  String get settings_preview_veil_halftone;

  /// 「预览遮挡」弹层中半色调选项的副文案，说明处理方式为一次性。
  ///
  /// In zh, this message translates to:
  /// **'彩色网点遮挡，一次性处理无持续开销'**
  String get settings_preview_veil_halftone_subtitle;

  /// 预览遮挡模式显示名「高斯模糊」（条目 trailing 与选项 label 共用）；英文 Gaussian blur。
  ///
  /// In zh, this message translates to:
  /// **'高斯模糊'**
  String get settings_preview_veil_blur;

  /// 「预览遮挡」弹层中高斯模糊选项的副文案，说明观感与开销取舍。
  ///
  /// In zh, this message translates to:
  /// **'更柔和的小纹理模糊，开销略高'**
  String get settings_preview_veil_blur_subtitle;

  /// 安全页「导出时剥离 EXIF」开关条目标题（DsSwitchTile title）；EXIF 为技术术语保持原样。security 分片评分项为「导出剥离 EXIF」（少一个「时」），译法保持一致。
  ///
  /// In zh, this message translates to:
  /// **'导出时剥离 EXIF'**
  String get settings_strip_exif_title;

  /// 「导出时剥离 EXIF」开关的副文案，说明生效条件与范围；≤64MB、JPEG、EXIF 按原文保留。
  ///
  /// In zh, this message translates to:
  /// **'≤64MB 且可解码的 JPEG 重编码去除 EXIF/定位；其他格式原样导出'**
  String get settings_strip_exif_subtitle;

  /// 安全页「修改主密码」入口条目标题（DsListTile title，仅非伪装模式显示），点击打开 ChangePasswordSheet；与 change_password_sheet 弹层标题、安全日志操作名文案相同，译法保持一致。
  ///
  /// In zh, this message translates to:
  /// **'修改主密码'**
  String get settings_change_password_title;

  /// 「修改主密码」条目的副文案，说明操作流程。
  ///
  /// In zh, this message translates to:
  /// **'验证原密码后设置新密码'**
  String get settings_change_password_subtitle;

  /// 「立即锁定」文案两处共用：① 安全页条目标题（DsListTile title，点击立即回锁屏）；② 伪装设置「会话」段的入口条目标题（home_shell，ValueKey decoy.lockNow）。与首页菜单同名词条文案相同，译法保持一致（lead 裁决：标题归本分片，副标题归 home 分片）。
  ///
  /// In zh, this message translates to:
  /// **'立即锁定'**
  String get settings_lock_now_title;

  /// 「立即锁定」条目的副文案，说明锁定时的清理动作。
  ///
  /// In zh, this message translates to:
  /// **'关闭会话并清除内存密钥'**
  String get settings_lock_now_subtitle;

  /// 「播放与查看器」文案两处共用：① 设置 → 播放与查看器二级页的 AppBar 标题（_SubPageScaffold title）；② 首页设置 Tab「设置分类」段的入口条目标题（home_shell，副标题归 home 分片）。英文 Playback & viewer。
  ///
  /// In zh, this message translates to:
  /// **'播放与查看器'**
  String get settings_playback_page_title;

  /// 播放与查看器页「播放」设置段的段标题（DsSection title）；与 video 分片 video_tooltip_play「播放」（按钮 tooltip）文案相同但场景不同，段标题英文用 Playback。
  ///
  /// In zh, this message translates to:
  /// **'播放'**
  String get settings_playback_section_title;

  /// 「默认倍速」文案两处共用：① 播放段条目标题（trailing 为「1.0x」等数值，x 与数字不进 arb）；② 倍速选项弹层标题。
  ///
  /// In zh, this message translates to:
  /// **'默认倍速'**
  String get settings_default_speed_title;

  /// 「默认倍速」选项弹层顶部说明，解释该设置的生效时机。
  ///
  /// In zh, this message translates to:
  /// **'新打开视频时的初始播放速度'**
  String get settings_default_speed_description;

  /// 「长按倍速」文案两处共用：① 播放段条目标题；② 倍速选项弹层标题。
  ///
  /// In zh, this message translates to:
  /// **'长按倍速'**
  String get settings_long_press_speed_title;

  /// 「长按倍速」选项弹层顶部说明，解释临时速度与恢复行为。
  ///
  /// In zh, this message translates to:
  /// **'播放中长按画面时的临时播放速度，松手恢复'**
  String get settings_long_press_speed_description;

  /// 「长按倍速」弹层中默认档选项的 label（value='0.0' 表示跟随默认）；与条目 trailing 的「3.0x（默认）」（settings_long_press_speed_default_value）词序不同，是两个 key。
  ///
  /// In zh, this message translates to:
  /// **'默认（3.0x）'**
  String get settings_long_press_speed_default_label;

  /// 「长按倍速」条目在未自定义（longPressSpeed<=0）时的 trailing 显示文案；数字与 x 按原文，括号为全角。
  ///
  /// In zh, this message translates to:
  /// **'3.0x（默认）'**
  String get settings_long_press_speed_default_value;

  /// 「片头跳过」文案两处共用：① 播放段条目标题（trailing 显示 关闭 或 N 秒）；② 秒数选项弹层标题。
  ///
  /// In zh, this message translates to:
  /// **'片头跳过'**
  String get settings_intro_skip_title;

  /// 「片头跳过」选项弹层顶部说明，解释生效条件。
  ///
  /// In zh, this message translates to:
  /// **'打开视频且没有合法续播点时，自动从该秒数开始播放'**
  String get settings_intro_skip_description;

  /// 「片尾跳过」文案两处共用：① 播放段条目标题（trailing 显示 关闭 或 N 秒）；② 秒数选项弹层标题。
  ///
  /// In zh, this message translates to:
  /// **'片尾跳过'**
  String get settings_end_skip_title;

  /// 「片尾跳过」选项弹层顶部说明，解释生效条件与优先级；「自动连播」与本页开关同词（settings_auto_play_next_title），译法一致。
  ///
  /// In zh, this message translates to:
  /// **'临近结尾时自动跳到下一集（需开启自动连播；单集循环优先）'**
  String get settings_end_skip_description;

  /// 播放段「自动连播」开关条目标题（DsSwitchTile title，无 subtitle）；与片尾跳过说明中引用的同词保持一致。
  ///
  /// In zh, this message translates to:
  /// **'自动连播'**
  String get settings_auto_play_next_title;

  /// 播放段「记忆播放位置」开关条目标题（DsSwitchTile title，无 subtitle）。
  ///
  /// In zh, this message translates to:
  /// **'记忆播放位置'**
  String get settings_remember_position_title;

  /// 「快进 / 快退步长」文案两处共用：① 播放段条目标题（含 subtitle，trailing 为「N 秒」）；② 秒数选项弹层标题。斜杠两侧空格与原文一致。
  ///
  /// In zh, this message translates to:
  /// **'快进 / 快退步长'**
  String get settings_seek_step_title;

  /// 「快进 / 快退步长」条目的副文案，说明步长的作用范围与联动。
  ///
  /// In zh, this message translates to:
  /// **'双击画面或使用控制条快进/快退时的步长，画中画按钮同步生效'**
  String get settings_seek_step_subtitle;

  /// 播放段「后台播放」开关条目标题（DsSwitchTile title）。
  ///
  /// In zh, this message translates to:
  /// **'后台播放'**
  String get settings_background_play_title;

  /// 「后台播放」开关的副文案，说明后台行为与音频混音；App 为常用词按原文。
  ///
  /// In zh, this message translates to:
  /// **'画中画始终继续；开启后切到后台也继续（与其他 App 混音、互不抢焦点）'**
  String get settings_background_play_subtitle;

  /// 播放段「画中画小窗」开关条目标题（DsSwitchTile title）；与 video 分片 video_tooltip_pip「画中画」相关但不相同词，译法保持关联一致。
  ///
  /// In zh, this message translates to:
  /// **'画中画小窗'**
  String get settings_pip_title;

  /// 「画中画小窗」开关的副文案；Home 为系统按键名、PIP 为技术缩写按原文保留。
  ///
  /// In zh, this message translates to:
  /// **'播放中按 Home 自动进入小窗（PIP）'**
  String get settings_pip_subtitle;

  /// 播放段「静音启动」开关条目标题（DsSwitchTile title）。
  ///
  /// In zh, this message translates to:
  /// **'静音启动'**
  String get settings_mute_start_title;

  /// 「静音启动」开关的副文案，说明默认状态与恢复方式。
  ///
  /// In zh, this message translates to:
  /// **'每次打开新视频先静音，进入播放器后可手动开启声音'**
  String get settings_mute_start_subtitle;

  /// 播放段「记住播放亮度」开关条目标题（DsSwitchTile title）。
  ///
  /// In zh, this message translates to:
  /// **'记住播放亮度'**
  String get settings_remember_brightness_title;

  /// 「记住播放亮度」开关的副文案，说明恢复行为与关闭态差异。
  ///
  /// In zh, this message translates to:
  /// **'打开视频时恢复上次播放器窗口亮度；关闭后不跨次恢复'**
  String get settings_remember_brightness_subtitle;

  /// 「响度增强」文案两处共用：① 播放段条目标题（trailing 显示 关闭 或 N dB，dB 与数字不进 arb）；② dB 档位选项弹层标题。
  ///
  /// In zh, this message translates to:
  /// **'响度增强'**
  String get settings_loudness_boost_title;

  /// 「响度增强」条目的 subtitle（DsListTile subtitle）；LoudnessEnhancer 为 Android 系统组件名保持原样。与弹层 description 相比无句尾补充，两者是不同 key。
  ///
  /// In zh, this message translates to:
  /// **'经系统 LoudnessEnhancer 提升媒体输出增益；部分机型/播放器可能不支持'**
  String get settings_loudness_boost_subtitle;

  /// 「响度增强」dB 档位选项弹层顶部说明（showSettingOptionsSheet description），比条目 subtitle 多「需以实际听感为准」的提示。
  ///
  /// In zh, this message translates to:
  /// **'经系统 LoudnessEnhancer 提升媒体输出增益；部分机型/播放器可能不支持，需以实际听感为准'**
  String get settings_loudness_boost_description;

  /// 播放与查看器页「查看器」设置段的段标题（DsSection title）；英文 Viewer，与 viewer 分片的查看器功能 key 同词。
  ///
  /// In zh, this message translates to:
  /// **'查看器'**
  String get settings_viewer_section_title;

  /// 「查看器留白浓度」文案两处共用：① 查看器段条目标题（trailing 为「N%」，百分号与数字不进 arb）；② 百分比选项弹层标题。
  ///
  /// In zh, this message translates to:
  /// **'查看器留白浓度'**
  String get settings_viewer_dim_title;

  /// 「查看器留白浓度」选项弹层顶部说明，解释数值含义。
  ///
  /// In zh, this message translates to:
  /// **'图片外背景的遮罩浓度；数值越低越能透出下层界面'**
  String get settings_viewer_dim_description;

  /// 「查看器留白浓度」弹层中「100%」选项的副文案，说明完全遮罩。
  ///
  /// In zh, this message translates to:
  /// **'不透视下层界面'**
  String get settings_viewer_dim_option_full_subtitle;

  /// 「查看器留白浓度」弹层中「25%」选项的副文案，说明低遮罩效果。
  ///
  /// In zh, this message translates to:
  /// **'透视更多背景'**
  String get settings_viewer_dim_option_more_subtitle;

  /// 查看器段「查看器手势提示」开关条目标题（DsSwitchTile title）。
  ///
  /// In zh, this message translates to:
  /// **'查看器手势提示'**
  String get settings_gesture_hints_title;

  /// 「查看器手势提示」开关的副文案，说明提示的出现时机；对应 viewer 分片 viewer_gesture_hint 提示胶囊。
  ///
  /// In zh, this message translates to:
  /// **'打开查看器时短暂显示手势说明'**
  String get settings_gesture_hints_subtitle;

  /// 查看器段「底部胶片条」开关条目标题（DsSwitchTile title）。
  ///
  /// In zh, this message translates to:
  /// **'底部胶片条'**
  String get settings_film_strip_title;

  /// 「底部胶片条」开关的副文案，说明显示位置与交互。
  ///
  /// In zh, this message translates to:
  /// **'图片查看器底部显示可滑动的缩略图条'**
  String get settings_film_strip_subtitle;

  /// 「双击缩放倍率」文案两处共用：① 查看器段条目标题（trailing 为「2.5x」等数值，x 与数字不进 arb）；② 倍率选项弹层标题。
  ///
  /// In zh, this message translates to:
  /// **'双击缩放倍率'**
  String get settings_double_tap_zoom_title;

  /// 「双击缩放倍率」选项弹层顶部说明，解释触发手势与结果。
  ///
  /// In zh, this message translates to:
  /// **'在图片查看器双击画面时放大到的倍率'**
  String get settings_double_tap_zoom_description;

  /// 「数据与备份」文案三处共用（非伪装模式）：① 设置 → 数据与备份二级页 AppBar 标题；② 页内设置段段标题（DsSection title）；③ 首页设置 Tab「设置分类」段的入口条目标题（home_shell，副标题归 home 分片）。英文 Data & backup。伪装模式见 settings_data_title_decoy。
  ///
  /// In zh, this message translates to:
  /// **'数据与备份'**
  String get settings_data_title;

  /// 「数据」文案三处共用（伪装模式 decoy=true）：① 数据页 AppBar 标题；② 页内设置段段标题；③ 伪装设置 Tab「设置分类」段的「数据」入口条目标题（home_shell _DecoySettingsTab）。简化标题避免暴露「备份」字样；英文 Data。
  ///
  /// In zh, this message translates to:
  /// **'数据'**
  String get settings_data_title_decoy;

  /// 数据段「导入后询问删除原文件」开关条目标题（DsSwitchTile title）。
  ///
  /// In zh, this message translates to:
  /// **'导入后询问删除原文件'**
  String get settings_import_ask_delete_title;

  /// 「导入后询问删除原文件」开关的副文案，说明交互流程与失败兜底；「」引号样式与原文一致。
  ///
  /// In zh, this message translates to:
  /// **'成功导入后提供「保留 / 删除」选择；删除时显示进度，失败或隔离文件保留'**
  String get settings_import_ask_delete_subtitle;

  /// 「大文件筛选阈值」文案两处共用：① 数据段条目标题（含 subtitle，trailing 为「N MB」，MB 与数字不进 arb）；② MB 档位选项弹层标题。
  ///
  /// In zh, this message translates to:
  /// **'大文件筛选阈值'**
  String get settings_large_file_threshold_title;

  /// 「大文件筛选阈值」条目的副文案，说明该阈值的用途；「大文件」为筛选胶囊名与相册胶囊管理一致。
  ///
  /// In zh, this message translates to:
  /// **'「大文件」筛选胶囊使用的体积阈值'**
  String get settings_large_file_threshold_subtitle;

  /// 数据段「整库备份（CBBX）」入口条目标题（仅非伪装模式显示），点击进入备份页；CBBX 为备份格式名保持原样，括号为全角。
  ///
  /// In zh, this message translates to:
  /// **'整库备份（CBBX）'**
  String get settings_full_backup_title;

  /// 「整库备份（CBBX）」条目的副文案，说明入口能力；斜杠两侧空格与原文一致。
  ///
  /// In zh, this message translates to:
  /// **'创建整库备份 / 从备份恢复'**
  String get settings_full_backup_subtitle;

  /// 「存储分析」条目的副文案，列举分析维度；「回收站」「密文」与相关页面同词。条目标题复用 album 分片 storage_title（同文案同译，不重复定义）。
  ///
  /// In zh, this message translates to:
  /// **'分类占用、回收站与密文占盘'**
  String get settings_storage_analysis_subtitle;

  /// 「回收站保留期」文案两处共用：① 数据段条目标题（trailing 为「N 天」）；② 天数选项弹层标题。与「回收站」条目（复用 album 分片 trash_title）相关但不同词。
  ///
  /// In zh, this message translates to:
  /// **'回收站保留期'**
  String get settings_recycle_retention_title;

  /// 「回收站保留期」条目的副文案，说明自动清理时机；与弹层 description 相比无警示后半句，两者是不同 key。
  ///
  /// In zh, this message translates to:
  /// **'到期项目会在下次解锁或修改保留期时自动彻底删除'**
  String get settings_recycle_retention_subtitle;

  /// 「回收站保留期」天数选项弹层顶部说明（showSettingOptionsSheet description），含不可恢复的警示语气。
  ///
  /// In zh, this message translates to:
  /// **'到期项目将自动彻底删除且无法恢复；缩短保留期会立即清理已超期的项目'**
  String get settings_recycle_retention_description;

  /// 「回收站保留期」弹层中「7 天」选项的副文案，说明短保留期的收益。
  ///
  /// In zh, this message translates to:
  /// **'更快释放空间'**
  String get settings_recycle_retention_option_faster_subtitle;

  /// 天数显示，多处复用：① 回收站保留期条目 trailing 与 7/30/60/90 天选项 label；② 回收站条目 subtitle 中的保留天数。days 为整数天数（int），中英均用 ICU plural 保证参数类型一致。
  ///
  /// In zh, this message translates to:
  /// **'{days,plural, =1{1 天} other{{days} 天}}'**
  String settings_days_value(num days);

  /// 「回收站」条目的副文案，含当前保留期天数插值；days 为 recycleRetentionDays（int），用 ICU plural 保证中英单复数正确；「·」分隔符与原文一致。条目标题复用 album 分片 trash_title（同文案同译，不重复定义）。
  ///
  /// In zh, this message translates to:
  /// **'到期自动清理 · 保留 {days,plural, =1{1 天} other{{days} 天}}'**
  String settings_recycle_subtitle(num days);

  /// 「查重清理」条目的副文案，说明查重范围；斜杠两侧空格与原文一致。条目标题复用 album 分片 dedup_title（同文案，英文统一为 Duplicate cleanup）。
  ///
  /// In zh, this message translates to:
  /// **'完全重复 / 相似图片'**
  String get settings_dedup_clean_subtitle;

  /// 「关于」文案三处共用：① 设置 → 关于二级页 AppBar 标题；② 页内设置段段标题（DsSection title）；③ 首页设置 Tab「设置分类」段的「关于」入口条目标题（home_shell，副标题归 home 分片）。英文 About。
  ///
  /// In zh, this message translates to:
  /// **'关于'**
  String get settings_about_title;

  /// 关于页「版本」条目标题（DsListTile title）；trailing 为版本号字符串（versionName (versionCode)），版本号不进 arb。
  ///
  /// In zh, this message translates to:
  /// **'版本'**
  String get settings_about_version_title;

  /// 应用显示名，两处共用：① 关于页「密盾 CipherShield」条目标题；② 开源许可页（showLicensePage）applicationName。品牌名英文侧用 CipherShield（去中文前缀），与 video 分片 video_media_title 的英文应用名译法一致。该条目 subtitle「AES-256-GCM · Argon2id · 仅本机回环」复用 home 分片 home_vault_desc（同文案同译，不重复定义）。
  ///
  /// In zh, this message translates to:
  /// **'密盾 CipherShield'**
  String get settings_about_app_name;

  /// 关于页「开源许可」入口条目标题（DsListTile title），点击打开 showLicensePage。
  ///
  /// In zh, this message translates to:
  /// **'开源许可'**
  String get settings_about_license_title;

  /// 「开源许可」条目的副文案，说明许可页内容；SecLists、MIT 为项目/许可证名保持原样。
  ///
  /// In zh, this message translates to:
  /// **'SecLists 等第三方组件许可（MIT）'**
  String get settings_about_license_subtitle;

  /// 开源许可页（showLicensePage）底部的 applicationLegalese 署名行文案，位于许可列表下方。
  ///
  /// In zh, this message translates to:
  /// **'本地加密保险箱'**
  String get settings_about_legalese;

  /// 关于页底部加密图解卡片的主标题（加粗 Text，点击进入 EncryptionGuidePage）；「·」分隔符与原文一致。
  ///
  /// In zh, this message translates to:
  /// **'加密方式 · 交互式图解'**
  String get settings_about_guide_title;

  /// 加密图解卡片标题下方的摘要行；Argon2id/VMK/DEK 为密钥链术语保持原样，箭头「→」与原文一致。
  ///
  /// In zh, this message translates to:
  /// **'5 步看懂：主密码 → Argon2id → VMK → 每对象 DEK → 密文/销毁'**
  String get settings_about_guide_summary;

  /// 加密图解卡片迷你流程图第一个节点标签（_MiniNode label，9.5px 小字）；与 security 分片 security_label_master_password「主密码」文案相同但场景不同，译法保持一致（Master password）。
  ///
  /// In zh, this message translates to:
  /// **'主密码'**
  String get settings_about_step_master_password;

  /// 加密图解卡片迷你流程图最后一个节点标签（_MiniNode label）；流程节点中 Argon2id、VMK 为技术术语不进 arb，代码保留字面量。
  ///
  /// In zh, this message translates to:
  /// **'密文'**
  String get settings_about_step_ciphertext;

  /// 加密图解卡片底部的说明小字（11px 灰字），提示可点击进入交互页；句尾句号保留。
  ///
  /// In zh, this message translates to:
  /// **'点按进入交互页：可切换 5 个步骤，查看每一步的密钥链、算法与安全边界。'**
  String get settings_about_guide_hint;

  /// 创建向导右上角步骤指示（setup_page.dart 顶栏，返回箭头右侧）；step 为当前步骤 1–3（由 _step+1 传入），总数 3 固定不插值。小号灰色辅助文字。
  ///
  /// In zh, this message translates to:
  /// **'步骤 {step} / 3'**
  String setup_step_indicator(Object step);

  /// 创建向导底部主按钮（DsButton），第 1、2 步显示；第 3 步换成 setup_finish_button。语气：推进流程的动作按钮。
  ///
  /// In zh, this message translates to:
  /// **'下一步'**
  String get setup_next_button;

  /// 创建向导第 3 步（KDF 档位）底部主按钮文案；点击创建保险箱并进入主壳。与 setup_next_button 同位置互斥显示。
  ///
  /// In zh, this message translates to:
  /// **'完成创建'**
  String get setup_finish_button;

  /// 向导第 1 步大标题（26 号加粗），位于语言行（setup_language_label）下方、说明文字上方。注意：主 arb 中 setup_language_label 的 description 引用了本标题，中英文需与之呼应（英文 'Set master password'）。
  ///
  /// In zh, this message translates to:
  /// **'设置主密码'**
  String get setup_title;

  /// 第 1 步标题下的说明段（次级灰字），警示语气：强调忘记主密码只能靠恢复密钥。与恢复页 recovery_footer_note 讲的是同一件事，用词保持一致（恢复密钥）。
  ///
  /// In zh, this message translates to:
  /// **'主密码是解密的唯一根。忘记密码将无法找回数据，只能通过恢复密钥恢复。'**
  String get setup_password_intro;

  /// 第 1 步第一个密码输入框（SecretField）的占位提示；min 为常量 kMinMasterPasswordLength（当前 12），由代码传参，勿把数字写死进 arb。语气：中性提示。
  ///
  /// In zh, this message translates to:
  /// **'主密码（至少 {min} 位，避免常见口令和简单模式）'**
  String setup_password_hint(Object min);

  /// 第 1 步第二个密码输入框（确认密码）的占位提示，位于第一个输入框与强度条之后。与 recovery_confirm_password_hint 措辞对应。
  ///
  /// In zh, this message translates to:
  /// **'再次输入主密码'**
  String get setup_confirm_password_hint;

  /// 第 1 步两次输入不一致时的红色错误提示（Semantics liveRegion 播报），位于确认输入框下方。语气：明确的校验失败警告。
  ///
  /// In zh, this message translates to:
  /// **'两次输入的主密码不一致'**
  String get setup_mismatch_error;

  /// 点「生成强密码」成功后的状态提示（PasswordGeneratorActions 的 notice 区，liveRegion 播报）；length 为常量 kGeneratedPasswordLength（当前 20），代码传参。安全警告语气：强调只展示一次。
  ///
  /// In zh, this message translates to:
  /// **'已生成并填入 {length} 位随机密码（内容已隐藏）；请先复制保存，离开后无法再次查看。'**
  String setup_generator_filled_notice(Object length);

  /// 生成器抛异常时的提示（同一 notice 区）；语气：可恢复的错误，引导重试或手输。
  ///
  /// In zh, this message translates to:
  /// **'生成失败，请重试或手动输入强密码'**
  String get setup_generator_failed_notice;

  /// 点「复制密码」成功后的提示（同一 notice 区）；安全提醒语气，提示剪贴板风险。
  ///
  /// In zh, this message translates to:
  /// **'已复制到剪贴板；可能被其他应用或输入法读取，使用后请尽快清除剪贴板。'**
  String get setup_copy_done_notice;

  /// 复制到剪贴板抛异常时的提示（同一 notice 区）；警告语气，要求先复制成功再离开本步。
  ///
  /// In zh, this message translates to:
  /// **'复制失败，请重试；复制成功前请勿继续'**
  String get setup_copy_failed_notice;

  /// 第 3 步创建保险箱失败时的 SnackBar 文案；message 为控制器 lastError（数据层文案，data_ 分片负责）或 setup_create_failed_fallback。冒号连接，勿改结构。
  ///
  /// In zh, this message translates to:
  /// **'创建失败：{message}'**
  String setup_create_failed(Object message);

  /// setup_create_failed 的 message 兜底值（controller lastError 为 null 时）。注意：数据层可能已有同义「请重试」key，合并时如冲突按同义复用去重。
  ///
  /// In zh, this message translates to:
  /// **'请重试'**
  String get setup_create_failed_fallback;

  /// 向导第 2 步大标题（26 号加粗），与 setup_title 同样式同位置。语气：行动指令。
  ///
  /// In zh, this message translates to:
  /// **'保存恢复密钥'**
  String get setup_recovery_title;

  /// 第 2 步标题下的说明段（次级灰字），警示语气：只展示一次、离线保存。与 lock_recover_* 文案中「恢复密钥」用词一致。
  ///
  /// In zh, this message translates to:
  /// **'恢复密钥只展示这一次。它是忘记主密码后找回数据的唯一方式，请抄写并离线保存。'**
  String get setup_recovery_intro;

  /// 第 2 步复选框行（DsCard 内 Checkbox + 文案），勾选后才能进入下一步；语气：用户确认声明。
  ///
  /// In zh, this message translates to:
  /// **'我已抄写并妥善保存恢复密钥'**
  String get setup_recovery_saved_confirm;

  /// 向导第 3 步大标题（26 号加粗），与前两步标题同位置同样式。
  ///
  /// In zh, this message translates to:
  /// **'密钥派生强度'**
  String get setup_kdf_title;

  /// 第 3 步标题下的说明段（次级灰字）；Argon2id 为技术术语保持原样。语气：解释性说明。
  ///
  /// In zh, this message translates to:
  /// **'Argon2id 让离线爆破成本尽可能高；设备首次创建时会自动校准耗时。'**
  String get setup_kdf_intro;

  /// 第 3 步第一张档位卡片标题（15 号加粗，单选卡）；括号内「推荐」与绿色徽标 setup_kdf_standard_tag 同义重复出现，英文同用 recommended。语气：主推档位名。
  ///
  /// In zh, this message translates to:
  /// **'标准档（推荐）'**
  String get setup_kdf_standard_title;

  /// 第 3 步「标准档」卡片标题行右侧的绿色胶囊徽标（11 号加粗绿字），单个词。语气：推荐标记。
  ///
  /// In zh, this message translates to:
  /// **'推荐'**
  String get setup_kdf_standard_tag;

  /// 第 3 步「标准档」卡片描述行（次级小字）；参数 256 MiB / t=4 / p=2 为技术常量保持原样，仅后半句「解锁约 1–2 秒」为自然语言需翻译。
  ///
  /// In zh, this message translates to:
  /// **'Argon2id · 256 MiB · t=4 · p=2，解锁约 1–2 秒'**
  String get setup_kdf_standard_desc;

  /// 第 3 步第二张档位卡片标题（与「标准档（推荐）」并列的单选项）；语气：中性档位名。
  ///
  /// In zh, this message translates to:
  /// **'低配档'**
  String get setup_kdf_low_title;

  /// 第 3 步「低配档」卡片描述行；32 MiB / t=3 / p=1 技术常量保持原样，后半句为自然语言。与标准档描述句式对应。
  ///
  /// In zh, this message translates to:
  /// **'Argon2id · 32 MiB · t=3 · p=1，低内存设备可选，抗爆破能力较弱'**
  String get setup_kdf_low_desc;

  /// 第 3 步底部硬件绑定说明卡（DsCard，指纹图标旁）的标题，仅硬件可用时显示；语气：功能名。
  ///
  /// In zh, this message translates to:
  /// **'本机硬件绑定'**
  String get setup_hardware_binding_title;

  /// 硬件绑定卡片正文（次级小字）；Android Keystore 为平台技术名词保持原样。警示语气：说明主密码失效场景与恢复密钥出路，与 lock_locked_subtitle 场景呼应，「恢复密钥」用词一致。
  ///
  /// In zh, this message translates to:
  /// **'创建时自动用 Android Keystore 保护主密钥；换机、卸载重装或清除应用数据后，主密码不再可用，需用恢复密钥重置主密码。'**
  String get setup_hardware_binding_desc;

  /// 锁屏页顶栏品牌名右侧的胶囊徽标（手机图标 + 蓝色小字），表示数据只存本机。语气：短标签。
  ///
  /// In zh, this message translates to:
  /// **'仅本机'**
  String get lock_local_only_badge;

  /// 锁屏页主视觉大标题（30 号加粗居中），非锁定态显示；与 lock_locked_title 互斥。语气：友好问候。
  ///
  /// In zh, this message translates to:
  /// **'欢迎回来'**
  String get lock_welcome_title;

  /// 锁屏页主大标题，连续失败锁定态（isFailLocked）时替换 lock_welcome_title。语气：状态警告。注意数据层 kErrLocked 文案含同样「账户已锁定」，中英措辞需一致。
  ///
  /// In zh, this message translates to:
  /// **'账户已锁定'**
  String get lock_locked_title;

  /// 锁屏页大标题下的副标题（居中次级灰字），非锁定态。与 lock_password_hint、lock_password_card_title 是同一动作的不同位置表述，英文用词统一 master password / vault。
  ///
  /// In zh, this message translates to:
  /// **'输入主密码，解锁你的本地加密保险箱'**
  String get lock_subtitle;

  /// 锁定态副标题（居中次级灰字），引导用恢复密钥重置；语气：警告 + 安抚（数据未被删除）。与数据层 kErrLocked 文案语义重叠，用词保持一致。
  ///
  /// In zh, this message translates to:
  /// **'尝试次数过多，账户已锁定；请用恢复密钥重置主密码后重新解锁。数据未被删除。'**
  String get lock_locked_subtitle;

  /// 登录卡片顶部行（锁图标 + 15 号加粗标题）。语气：卡片标题。英文与 lock_subtitle 的动作措辞一致（Enter master password）。
  ///
  /// In zh, this message translates to:
  /// **'输入主密码'**
  String get lock_password_card_title;

  /// 锁屏密码输入框（SecretField）占位提示；锁定态下仍显示（逃生密码路径可用）。语气：中性提示。
  ///
  /// In zh, this message translates to:
  /// **'请输入主密码'**
  String get lock_password_hint;

  /// 解锁失败且控制器 lastError 为 null 时的兜底错误（卡片内红色居中文字，liveRegion）。语气：简短错误。注意数据层 kErrBadPassword 也是「密码错误」，合并时如已有同义 key 按复用去重，英文需同译。
  ///
  /// In zh, this message translates to:
  /// **'密码错误'**
  String get lock_password_error;

  /// 连续失败后的重试倒计时错误文案（替换正常错误显示于卡片内）；seconds 为剩余秒数（int，由 _retrySeconds 传入）。英文需用 ICU plural 处理 1 秒/多秒形态。
  ///
  /// In zh, this message translates to:
  /// **'请 {seconds} 秒后重试'**
  String lock_retry_countdown(Object seconds);

  /// 锁屏页主按钮（DsButton，开锁图标），卡片下方。语气：主要动作按钮。
  ///
  /// In zh, this message translates to:
  /// **'解锁'**
  String get lock_unlock_button;

  /// 锁定态下升级为第二主按钮（ValueKey lock.recover），进入恢复页；与 lock_recover_button 为同一入口的锁定/非锁定两态，英文保持同一动词。
  ///
  /// In zh, this message translates to:
  /// **'用恢复密钥恢复并重置'**
  String get lock_recover_reset_button;

  /// 锁定态恢复按钮下方的居中小号灰字引导；语气：安抚 + 说明后果（数据不受影响）。
  ///
  /// In zh, this message translates to:
  /// **'恢复密钥重置主密码后可立即重新解锁，数据不受影响'**
  String get lock_recover_reset_hint;

  /// 非锁定态下卡片底部的次级文字按钮（TextButton，钥匙图标），进入恢复页；与 lock_recover_reset_button 互斥显示。
  ///
  /// In zh, this message translates to:
  /// **'用恢复密钥恢复'**
  String get lock_recover_button;

  /// 锁屏页底部信任脚注（小号灰字，盾牌图标右侧）；AES-256-GCM / Argon2id 技术名词保持原样，仅「数据仅保存在本机」为自然语言，与 lock_local_only_badge 语义一致。
  ///
  /// In zh, this message translates to:
  /// **'AES-256-GCM · Argon2id · 数据仅保存在本机'**
  String get lock_footer_trust;

  /// 锁屏页 root 风险提示卡（RootRiskNotice，黄色警告框）标题，13 号加粗；root 为技术词保持原样。语气：风险警告。
  ///
  /// In zh, this message translates to:
  /// **'检测到设备可能存在 root 风险'**
  String get lock_root_warning_title;

  /// root 风险提示卡正文（警告框内次级小字）；su / Magisk / test-keys 特征名词保持原样。语气：明确的免责声明 + 操作建议（勿承诺 100% 准确）。
  ///
  /// In zh, this message translates to:
  /// **'发现 su / Magisk / test-keys 等特征。检测结果仅供参考，不保证 100% 准确，可能误报或漏报。Root 设备可能降低本机防护效果，请确认设备可信后再输入主密码。'**
  String get lock_root_warning_desc;

  /// RootRiskNotice 在检测进行中（posture==null）时显示的居中脚注小字；语气：进行中状态 + 免责。省略号「…」保留。
  ///
  /// In zh, this message translates to:
  /// **'设备环境检测中…检测结果仅供参考，不保证 100% 准确。'**
  String get lock_root_checking;

  /// RootRiskNotice 在设备环境无法确认（available=false）时的居中脚注小字；语气：安全提示 + 免责。与 lock_root_none_found 同句式。
  ///
  /// In zh, this message translates to:
  /// **'安全提示：暂时无法确认设备环境；检测结果仅供参考，不保证 100% 准确。'**
  String get lock_root_unavailable;

  /// RootRiskNotice 正常但未发现 root（available=true 且无风险）时的居中脚注小字；语气：安全提示 + 免责（保留「可能漏报」，勿删）。
  ///
  /// In zh, this message translates to:
  /// **'安全提示：未发现 root 迹象；检测结果仅供参考，不保证 100% 准确，可能漏报。'**
  String get lock_root_none_found;

  /// 恢复页顶栏标题（返回箭头右侧，17 号加粗）。语气：页面标题。与锁屏按钮 lock_recover_button「用恢复密钥恢复」为同一功能，英文措辞保持一致。
  ///
  /// In zh, this message translates to:
  /// **'恢复密钥恢复'**
  String get recovery_page_title;

  /// 恢复页顶部说明段（次级灰字），位于恢复密钥输入框上方；64 / 8 组 × 8 位为格式事实数字，随句翻译但不得改动含义。语气：操作指引。
  ///
  /// In zh, this message translates to:
  /// **'输入 64 位恢复密钥（8 组 × 8 位十六进制），可忽略横线与大小写。'**
  String get recovery_key_input_desc;

  /// 恢复页中段小标题（16 号加粗），位于恢复密钥输入框与新密码输入框之间。语气：小节标题。与 setup_title「设置主密码」区分：此处强调「新」。
  ///
  /// In zh, this message translates to:
  /// **'设置新主密码'**
  String get recovery_new_password_title;

  /// 「设置新主密码」小节下的说明段（次级小字）；警示语气：旧密码失效 + 安抚（数据不被改写）。与 setup_hardware_binding_desc 的失效场景用词一致。
  ///
  /// In zh, this message translates to:
  /// **'恢复后需设置新主密码并重新绑定本机硬件密钥；旧主密码随即失效。已加密的数据不会被改写。'**
  String get recovery_new_password_desc;

  /// 新主密码输入框（SecretField）占位提示；min 为常量 kMinMasterPasswordLength（当前 12），代码传参勿写死。与 setup_password_hint 句式对应，仅「主密码」变「新主密码」。
  ///
  /// In zh, this message translates to:
  /// **'新主密码（至少 {min} 位，避免常见口令和简单模式）'**
  String recovery_new_password_hint(Object min);

  /// 确认新密码输入框占位提示，位于强度条之后。与 setup_confirm_password_hint 措辞对应。
  ///
  /// In zh, this message translates to:
  /// **'再次输入新主密码'**
  String get recovery_confirm_password_hint;

  /// 两次新密码不一致时的红色错误提示（Semantics liveRegion），位于确认输入框下方。与 setup_mismatch_error 同句式，仅对象为「新主密码」。
  ///
  /// In zh, this message translates to:
  /// **'两次输入的新主密码不一致'**
  String get recovery_mismatch_error;

  /// 恢复页底部次级灰字说明（错误区上方）；语气：范围澄清 + 操作指引。与 setup_recovery_intro、recovery_new_password_desc 的「恢复密钥 / 已加密的数据」用词一致。
  ///
  /// In zh, this message translates to:
  /// **'恢复密钥只用于重建保险箱访问权，不会修改已加密的数据；换机或本机硬件密钥丢失后，请在此重置主密码并重新绑定本机。'**
  String get recovery_footer_note;

  /// 恢复密钥校验失败的错误文案（红色错误区，recovery.error）；两处兜底复用同一 key（outcome==invalidRecoveryKey 与 _recoverOnly 失败）。语气：简短错误。控制器 lastError 非空时优先显示数据层文案。
  ///
  /// In zh, this message translates to:
  /// **'恢复密钥无效'**
  String get recovery_error_invalid_key;

  /// 重置失败且控制器 lastError 为 null 时的兜底错误（红色错误区）。语气：可重试错误。数据层可能有同义「重置失败…请重试」文案，合并时注意复用。
  ///
  /// In zh, this message translates to:
  /// **'重置失败，请重试'**
  String get recovery_error_reset_failed;

  /// 硬件恢复失败后出现的次级说明（ValueKey recovery.only.hint，位于错误区下方），配合「仅恢复访问」按钮；语气：降级路径指引。
  ///
  /// In zh, this message translates to:
  /// **'下次解锁仍需恢复密钥；硬件恢复后请回此页重置主密码并重新绑定本机。当前可先仅恢复访问以导出数据。'**
  String get recovery_only_hint;

  /// 硬件恢复失败时的次级按钮（ValueKey recovery.only，tonal 样式，位于主按钮上方）；语气：明确标注不做什么（括号说明），勿删括号内容。
  ///
  /// In zh, this message translates to:
  /// **'仅恢复访问（不重置主密码）'**
  String get recovery_only_button;

  /// 恢复页底部主按钮（ValueKey recovery.reset），验证恢复密钥并重置；语气：主要动作按钮，与 recovery_only_button 主次分明。
  ///
  /// In zh, this message translates to:
  /// **'验证并重置主密码'**
  String get recovery_reset_button;

  /// 视频播放器底部控制条第二行「倍速」胶囊按钮（ValueKey('video.speed')）打开的选项弹层（showSettingOptionsSheet）标题。设置类弹层标题，语气中性；与设置页若出现同名词条保持一致。
  ///
  /// In zh, this message translates to:
  /// **'播放速度'**
  String get video_speed_title;

  /// 播放速度弹层标题下方的说明正文（showSettingOptionsSheet description），解释三件事：选中值立即生效、成为后续默认、长按倍速松手后回到此速度。说明性文字，非按钮。
  ///
  /// In zh, this message translates to:
  /// **'立即应用到当前视频，并作为之后打开视频的默认速度。长按倍速松手后也恢复到此速度。'**
  String get video_speed_description;

  /// 播放速度弹层中 0.5x 选项的副标题（SettingOption subtitle，显示在「0.5x」下方）；描述该档位为慢速播放。
  ///
  /// In zh, this message translates to:
  /// **'慢放'**
  String get video_speed_slow;

  /// 播放速度弹层中 1.0x 选项的副标题；表示原速播放。与其它设置项里表示「原速/正常」的措辞保持一致。
  ///
  /// In zh, this message translates to:
  /// **'正常'**
  String get video_speed_normal;

  /// 播放速度弹层中 3.0x 选项的副标题；表示高倍速快看/跳看。
  ///
  /// In zh, this message translates to:
  /// **'快速浏览'**
  String get video_speed_browse;

  /// 通知栏 MediaSession 媒体标题（video_player_page._syncMedia → MediaBridge.update），耳机/蓝牙/锁屏媒体控件同用；通用文案，绝不含文件名。英文侧应用名暂译 CipherShield，若 lead 已有既定英文应用名请统一替换。
  ///
  /// In zh, this message translates to:
  /// **'密盾 · 加密视频'**
  String get video_media_title;

  /// 视频播放器页中央的错误提示（_error → 白色正文 Text）；打开视频时库句柄/目录为空（保险箱未解锁）时显示。语气：直接的状态告知，非警告样式。
  ///
  /// In zh, this message translates to:
  /// **'保险箱未解锁'**
  String get video_error_vault_locked;

  /// 视频播放器页中央的错误提示；播放器打开或初始化失败时显示。error 为异常消息字符串（err.toString()）原样传入，占位符中英同名。语气：失败告知，冒号后接具体原因。
  ///
  /// In zh, this message translates to:
  /// **'无法播放：{error}'**
  String video_error_playback(Object error);

  /// 播放器顶部文件名下方的相簿归属状态行（ValueKey('video.albumStatus')，白色 11 号小字）在未加入任何相簿时的文案；与图片查看器信息面板「未加入相簿」语义相同，合并时若 viewer 分片已有同义 key 可统一复用。
  ///
  /// In zh, this message translates to:
  /// **'未加入相簿'**
  String get video_album_none;

  /// 同 video_album_none 的状态行，在已加入相簿时显示；names 为该条目所属相簿名列表（中英分隔符 、/, 由调用处按 locale join 后作为整体传入，勿在 arb 内写死分隔符）。语气：中性状态标签。
  ///
  /// In zh, this message translates to:
  /// **'相簿：{names}'**
  String video_album_names(Object names);

  /// 播放器顶部右侧相簿按钮（ValueKey('video.moveToAlbum')，相册图标）的 tooltip；打开与图片查看器共用的移入相簿弹层。语气：动作按钮提示。
  ///
  /// In zh, this message translates to:
  /// **'移入相簿'**
  String get video_tooltip_move_to_album;

  /// 播放器顶部右侧导出按钮（下载图标）的 tooltip；播放未就绪时按钮禁用。与导出/备份分片的同文案合并时可统一为一个 key。语气：动作按钮提示。
  ///
  /// In zh, this message translates to:
  /// **'导出文件'**
  String get video_tooltip_export;

  /// 顶部显示模式按钮在当前为「铺满」（videoFillScreen=true）时的 tooltip；提示当前状态并告知点击切回适应。与 video_tooltip_fit 成对互斥，两者的「适应/铺满」译词必须一致。
  ///
  /// In zh, this message translates to:
  /// **'铺满显示 · 点击切回适应'**
  String get video_tooltip_fill;

  /// 顶部显示模式按钮在当前为「适应」（videoFillScreen=false）时的 tooltip；提示当前状态并告知点击切换铺满。与 video_tooltip_fill 成对互斥显示。
  ///
  /// In zh, this message translates to:
  /// **'适应显示 · 点击切换铺满'**
  String get video_tooltip_fit;

  /// 底部控制条第一行最左「上一集」按钮的 tooltip；无上一集时按钮禁用。与通知栏/小窗媒体控制的「上一集」措辞保持一致。
  ///
  /// In zh, this message translates to:
  /// **'上一集'**
  String get video_tooltip_previous;

  /// 底部控制条「快退」按钮的 tooltip；seconds 为当前「双击步长」设置值（seekStepSeconds，如 5/10/30）。中英均用 ICU plural 以保证参数类型一致（int），中文仅 other 分支，英文补 =1 单数。
  ///
  /// In zh, this message translates to:
  /// **'快退 {seconds,plural, other{{seconds} 秒}}'**
  String video_tooltip_rewind(num seconds);

  /// 底部控制条中央主按钮在暂停态（图标为播放三角）时的 tooltip。与 video_tooltip_pause 成对互斥。
  ///
  /// In zh, this message translates to:
  /// **'播放'**
  String get video_tooltip_play;

  /// 底部控制条中央主按钮在播放态（图标为暂停双竖条）时的 tooltip。与 video_tooltip_play 成对互斥。
  ///
  /// In zh, this message translates to:
  /// **'暂停'**
  String get video_tooltip_pause;

  /// 底部控制条「快进」按钮的 tooltip；seconds 同 video_tooltip_rewind（当前双击步长设置值）。中英均用 ICU plural 保证参数类型一致（int）。
  ///
  /// In zh, this message translates to:
  /// **'快进 {seconds,plural, other{{seconds} 秒}}'**
  String video_tooltip_forward(num seconds);

  /// 底部控制条第一行最右「下一集」按钮的 tooltip；无下一集时按钮禁用。与通知栏/小窗媒体控制的「下一集」措辞保持一致。
  ///
  /// In zh, this message translates to:
  /// **'下一集'**
  String get video_tooltip_next;

  /// 底部控制条第二行音量按钮在未静音（有声）状态的 tooltip，点击后静音。与 video_tooltip_unmute 成对互斥。
  ///
  /// In zh, this message translates to:
  /// **'静音'**
  String get video_tooltip_mute;

  /// 底部控制条第二行音量按钮在已静音状态的 tooltip，点击后恢复声音。与 video_tooltip_mute 成对互斥。
  ///
  /// In zh, this message translates to:
  /// **'取消静音'**
  String get video_tooltip_unmute;

  /// 底部控制条「单集循环」按钮在循环未开启时的 tooltip（点击开启本集循环）。与 video_tooltip_loop_off 成对互斥；「单集循环」为设置/播放术语，与设置页同词保持一致。
  ///
  /// In zh, this message translates to:
  /// **'单集循环'**
  String get video_tooltip_loop_off;

  /// 底部控制条「单集循环」按钮在循环已开启时的 tooltip（点击取消本集循环）。与 video_tooltip_loop_off 成对互斥显示。
  ///
  /// In zh, this message translates to:
  /// **'取消单集循环'**
  String get video_tooltip_loop_on;

  /// 底部控制条第二行「画中画」按钮（小窗图标）的 tooltip；仅设备支持画中画时显示。术语与设置项「画中画/自动进入小窗」保持一致。
  ///
  /// In zh, this message translates to:
  /// **'画中画'**
  String get video_tooltip_pip;

  /// 进度条拖动松手后定位超过 300ms 时，时间行上方固定高度小号提示（ValueKey('video.locating')，10.5 号灰白字）；提示正在 seek 定位。省略号用单字符「…」，勿用三个句点。
  ///
  /// In zh, this message translates to:
  /// **'定位中…'**
  String get video_locating;

  /// 精细拖动（长按进度条 1/4 灵敏度）时左侧时间文本的展示文案；time 为 fmtVideoMs 格式化的 mm:ss 字符串整体传入（时间格式不进 arb）。非精细态直接显示 time、不带前缀；用本 key 避免在代码里拼接可翻译前缀。
  ///
  /// In zh, this message translates to:
  /// **'精细 {time}'**
  String video_time_fine(Object time);

  /// 左半屏亮度 / 右半屏音量竖滑 HUD（玻璃胶囊）到达上边界（顶）时替代百分比显示的文案，主色高亮。与 video_hud_min 成对互斥。
  ///
  /// In zh, this message translates to:
  /// **'最大'**
  String get video_hud_max;

  /// 同 video_hud_max 的 HUD，到达下边界（底）时显示。与 video_hud_max 成对互斥。
  ///
  /// In zh, this message translates to:
  /// **'最小'**
  String get video_hud_min;

  /// 图片查看器内容区与文件查看器页面在解密失败/读不出明文时，破图图标下方居中显示的错误文案。英文 'This item cannot be decrypted'。
  ///
  /// In zh, this message translates to:
  /// **'无法解密该条目'**
  String get viewer_item_undecryptable;

  /// 文件查看器读取条目抛异常时显示在页面中央的红色错误（file_viewer_page）；{error} 为异常 toString()，保留其技术前缀。英文 'Decryption failed: {error}'。
  ///
  /// In zh, this message translates to:
  /// **'解密失败：{error}'**
  String viewer_decrypt_error(Object error);

  /// 图片查看器在无可查看图片（空列表/异常输入）时的整屏空态提示，黑底白字居中，不崩溃。英文 'No images to view'。
  ///
  /// In zh, this message translates to:
  /// **'没有可查看的图片'**
  String get viewer_empty;

  /// 查看器顶部 chrome 计数行，形如「1/12 · 2.3 MB」；current=当前页序号（从 1 起）、total=图片总数、size=格式化文件大小（B/KB/MB 单位为技术写法保持原样）。中英格式相同。
  ///
  /// In zh, this message translates to:
  /// **'{current}/{total} · {size}'**
  String viewer_top_counter(Object current, Object size, Object total);

  /// 查看器打开后顶部短暂显示的操作提示胶囊（「手势提示」设置开启时显示，4 秒后自动消失，IgnorePointer 不可点击）。英文 'Swipe left or right to turn pages · side arrows or taps · swipe down to close'。
  ///
  /// In zh, this message translates to:
  /// **'画面内左右滑翻页 · 两侧箭头/点按 · 下滑关闭'**
  String get viewer_gesture_hint;

  /// 查看器左侧翻页圆形箭头按钮的 tooltip（ValueKey viewer.prev，第一张时禁用）。英文 'Previous image'。
  ///
  /// In zh, this message translates to:
  /// **'上一张'**
  String get viewer_previous_image;

  /// 查看器右侧翻页圆形箭头按钮的 tooltip（ValueKey viewer.next，最后一张时禁用）。英文 'Next image'。
  ///
  /// In zh, this message translates to:
  /// **'下一张'**
  String get viewer_next_image;

  /// 图片查看器长按操作面板（或右上角菜单）中的「收藏」菜单项，条目未收藏时显示，心形图标。英文 'Add to favorites'。
  ///
  /// In zh, this message translates to:
  /// **'收藏'**
  String get viewer_favorite_add;

  /// 图片查看器操作面板中条目已收藏时显示的「取消收藏」菜单项（实心心形图标）。英文 'Remove from favorites'。
  ///
  /// In zh, this message translates to:
  /// **'取消收藏'**
  String get viewer_favorite_remove;

  /// 图片查看器操作面板菜单项，点击打开移动到底部相簿选择弹层；省略号表示进入下一层选择。英文 'Add to album…'。
  ///
  /// In zh, this message translates to:
  /// **'添加到相簿…'**
  String get viewer_add_to_album;

  /// 「重命名」动作文案，两处相同共用一个 key：① 图片查看器长按操作面板菜单项；② 文件查看器 AppBar 编辑图标 tooltip。英文 'Rename'。
  ///
  /// In zh, this message translates to:
  /// **'重命名'**
  String get viewer_rename;

  /// 图片查看器操作面板菜单项，点击打开「条目信息」底部弹层。英文 'View info'。
  ///
  /// In zh, this message translates to:
  /// **'查看信息'**
  String get viewer_view_info;

  /// 「编辑图片」文案，三处相同共用一个 key：① 查看器操作面板菜单项；② 查看器顶部工具条编辑按钮 tooltip（ValueKey viewer.edit）；③ 图片编辑器页顶栏标题。英文 'Edit image'。
  ///
  /// In zh, this message translates to:
  /// **'编辑图片'**
  String get viewer_edit_image;

  /// 查看器操作面板「编辑图片」项的副标题，列举编辑器能力。英文 'Crop, rotate, color adjustments, filters and doodles'。
  ///
  /// In zh, this message translates to:
  /// **'裁剪、旋转、调色、滤镜与涂鸦'**
  String get viewer_edit_image_description;

  /// 点击「编辑图片」但读不出原图明文字节时的 SnackBar 提示（自动消失型）。英文 'Cannot read the original image; editing is unavailable for now'。
  ///
  /// In zh, this message translates to:
  /// **'无法读取原图，暂时不能编辑'**
  String get viewer_edit_source_unreadable;

  /// 图片查看器操作面板的「导出文件…」菜单项（带省略号，点击打开导出确认/进度弹层）。英文 'Export file…'。
  ///
  /// In zh, this message translates to:
  /// **'导出文件…'**
  String get viewer_export_file;

  /// 文件查看器 AppBar 下载图标的 tooltip，文案与查看器操作面板「导出文件…」相同但不带省略号（两处并非逐字相同，故单独成 key）。英文 'Export file'。
  ///
  /// In zh, this message translates to:
  /// **'导出文件'**
  String get viewer_export_file_tooltip;

  /// 查看器操作面板「导出文件…」项的副标题，说明导出方式。英文 'Choose where to save; streamed decryption export'。
  ///
  /// In zh, this message translates to:
  /// **'选择保存位置，流式解密导出'**
  String get viewer_export_description;

  /// 图片查看器操作面板的删除项（danger 红色文字），点击后条目移入回收站并关闭查看器。英文 'Move to recycle bin'。注：若其他分片出现完全相同文案，合并时应归并为一个 key。
  ///
  /// In zh, this message translates to:
  /// **'移入回收站'**
  String get viewer_move_to_trash;

  /// 图片查看器信息底部弹层的标题（18px w800，把手条下方）；入口为上滑手势或操作面板「查看信息」。英文 'Entry info'。
  ///
  /// In zh, this message translates to:
  /// **'条目信息'**
  String get viewer_info_title;

  /// 信息弹层「文件名」行的左列标签（固定 76px 宽，右列为可选择文本的文件名本身）。英文 'File name'。
  ///
  /// In zh, this message translates to:
  /// **'文件名'**
  String get viewer_info_file_name;

  /// 「大小」行标签，两处相同共用一个 key：① 图片查看器信息弹层；② 文件查看器元数据卡。右列值为格式化大小（B/KB/MB 技术单位）。英文 'Size'。
  ///
  /// In zh, this message translates to:
  /// **'大小'**
  String get viewer_info_size;

  /// 信息弹层「尺寸」行标签，仅原图宽高 > 0 时显示；值为「宽 × 高」数字（数字不进 arb）。英文 'Dimensions'。
  ///
  /// In zh, this message translates to:
  /// **'尺寸'**
  String get viewer_info_dimensions;

  /// 「导入时间」行标签，两处相同共用一个 key：① 图片查看器信息弹层；② 文件查看器元数据卡。值为格式化时间字符串（日期格式化不进 arb，由调用处处理）。英文 'Imported at'。
  ///
  /// In zh, this message translates to:
  /// **'导入时间'**
  String get viewer_info_import_time;

  /// 信息弹层「相簿」行的左列标签。英文 'Album'。
  ///
  /// In zh, this message translates to:
  /// **'相簿'**
  String get viewer_info_album;

  /// 信息弹层「相簿」行在条目未加入任何相簿时显示的值。英文 'Not in any album'。
  ///
  /// In zh, this message translates to:
  /// **'未加入相簿'**
  String get viewer_info_album_none;

  /// 信息弹层「相簿」行多个相簿名之间的连接符：中文用顿号「、」，英文用「, 」（逗号+空格）；由 join() 使用，不是可拼接的句子成分。
  ///
  /// In zh, this message translates to:
  /// **'、'**
  String get viewer_info_album_separator;

  /// 信息弹层「备注」行的左列标签。英文 'Note'。
  ///
  /// In zh, this message translates to:
  /// **'备注'**
  String get viewer_info_note;

  /// 信息弹层「备注」行在条目无备注时显示的值（有备注时显示备注原文，不翻译）。英文 'None'。
  ///
  /// In zh, this message translates to:
  /// **'无'**
  String get viewer_info_note_none;

  /// 文件查看器元数据卡「类型」行的标签。英文 'Type'。
  ///
  /// In zh, this message translates to:
  /// **'类型'**
  String get viewer_info_type;

  /// 文件查看器「类型」行的值：非 PDF、非文本的二进制文件没有内置预览时的说明。英文 'Binary file / built-in preview not supported'。
  ///
  /// In zh, this message translates to:
  /// **'二进制文件 / 暂不支持内置预览'**
  String get viewer_info_binary_preview;

  /// 文件查看器元数据卡「来源路径」行的标签（仅 relPath 非空时显示；右列的路径值本身不翻译）。英文 'Source path'。
  ///
  /// In zh, this message translates to:
  /// **'来源路径'**
  String get viewer_info_source_path;

  /// 图片编辑器初始预览加载失败时画布中央的错误文案（破图图标下方）；{error} 为异常 toString()，可能带 'FormatException: ' 等技术前缀。英文 'Cannot open image: {error}'。
  ///
  /// In zh, this message translates to:
  /// **'无法打开图片：{error}'**
  String viewer_editor_open_error(Object error);

  /// 编辑器应用某个编辑操作渲染失败时的 SnackBar；{error} 为异常信息。英文 'Processing failed, please retry: {error}'。
  ///
  /// In zh, this message translates to:
  /// **'处理失败，请重试：{error}'**
  String viewer_editor_process_error(Object error);

  /// 编辑器返回/关闭且存在未保存修改时的确认对话框标题（AlertDialog title）。英文 'Discard these edits?'。
  ///
  /// In zh, this message translates to:
  /// **'放弃此次编辑？'**
  String get viewer_editor_discard_title;

  /// 放弃编辑确认对话框的正文，说明丢失范围并安抚原图安全。英文 'Unsaved adjustments, crops and doodles will be lost; the original in the vault is not affected.'。
  ///
  /// In zh, this message translates to:
  /// **'尚未保存的调整、裁剪和涂鸦都会丢失，保险箱中的原图不会受影响。'**
  String get viewer_editor_discard_message;

  /// 放弃编辑确认对话框左侧按钮，取消放弃、留在编辑器。英文 'Keep editing'。
  ///
  /// In zh, this message translates to:
  /// **'继续编辑'**
  String get viewer_editor_continue_editing;

  /// 放弃编辑确认对话框右侧确认按钮（ValueKey editor.discard.confirm），确认丢弃修改并退出编辑器。英文 'Discard'。
  ///
  /// In zh, this message translates to:
  /// **'放弃'**
  String get viewer_editor_discard;

  /// 点击「保存」时检测到保险箱句柄已锁定（未解锁）的 SnackBar 提示。英文 'The vault is locked; the edited copy cannot be saved'。
  ///
  /// In zh, this message translates to:
  /// **'保险箱已锁定，无法保存编辑副本'**
  String get viewer_editor_save_locked;

  /// 编辑器保存失败 SnackBar 的文案模板，{error} 为异常 toString() 或像素上限校验文案（可能含技术前缀）。英文 'Save failed: {error}'。
  ///
  /// In zh, this message translates to:
  /// **'保存失败：{error}'**
  String viewer_editor_save_error(Object error);

  /// 保存中途发现保险箱被锁定时抛出的 StateError 消息，最终经「保存失败：」SnackBar 展示给用户。注意：当前经 $e 拼接会带 'Bad state: ' 前缀，阶段 2 替换时建议改为直接 _showError 本 key。英文 'The vault is locked; the edit was not saved'。
  ///
  /// In zh, this message translates to:
  /// **'保险箱已锁定，编辑结果未保存'**
  String get viewer_editor_save_interrupted;

  /// 保存全屏遮罩的阶段文案第一段（渲染全分辨率中），显示在「正在保存编辑副本」标题下方。英文 'Rendering full-resolution image…'。
  ///
  /// In zh, this message translates to:
  /// **'正在渲染全分辨率图像…'**
  String get viewer_editor_stage_render;

  /// 保存全屏遮罩的阶段文案第二段（加密写入保险箱中）。英文 'Encrypting and writing to the vault…'。
  ///
  /// In zh, this message translates to:
  /// **'正在加密写入保险箱…'**
  String get viewer_editor_stage_encrypt;

  /// 图片编辑器左上角关闭（×）按钮的 tooltip（ValueKey editor.back）。英文 'Back'（与 Material 内置返回 tooltip 同词）。
  ///
  /// In zh, this message translates to:
  /// **'返回'**
  String get viewer_editor_back;

  /// 图片编辑器顶栏撤销按钮的 tooltip（ValueKey editor.undo）。英文 'Undo'。
  ///
  /// In zh, this message translates to:
  /// **'撤销'**
  String get viewer_editor_undo;

  /// 图片编辑器顶栏重做按钮的 tooltip（ValueKey editor.redo）。英文 'Redo'。
  ///
  /// In zh, this message translates to:
  /// **'重做'**
  String get viewer_editor_redo;

  /// 图片编辑器顶栏右侧「保存」主按钮；同时作为「图片过大」错误消息中 action 参数的默认值（文案完全相同，共用一个 key）。英文 'Save'。若合并期其他分片需要通用「保存」，可由 lead 提升为 common_save。
  ///
  /// In zh, this message translates to:
  /// **'保存'**
  String get viewer_editor_save;

  /// 编辑器画布在无致命错误但预览字节为空时的兜底错误文案（_fatalError 为 null 时显示）。英文 'Image unavailable'。
  ///
  /// In zh, this message translates to:
  /// **'图片不可用'**
  String get viewer_editor_unavailable;

  /// 编辑器画布加载失败时的「重试」按钮，重新加载初始预览。英文 'Retry'。若合并期需要通用「重试」可由 lead 提升为 common_retry。
  ///
  /// In zh, this message translates to:
  /// **'重试'**
  String get viewer_editor_retry;

  /// 编辑器底部工具页签「调整」（ValueKey editor.tool.adjust），色彩调节滑杆面板。英文 'Adjust'。
  ///
  /// In zh, this message translates to:
  /// **'调整'**
  String get viewer_editor_tool_adjust;

  /// 编辑器工具页签「滤镜」与其面板分组标题（同一文案两处共用一个 key）。英文 'Filters'。
  ///
  /// In zh, this message translates to:
  /// **'滤镜'**
  String get viewer_editor_tool_filter;

  /// 编辑器工具页签「裁剪」（ValueKey editor.tool.crop）。英文 'Crop'。
  ///
  /// In zh, this message translates to:
  /// **'裁剪'**
  String get viewer_editor_tool_crop;

  /// 编辑器工具页签「涂鸦」（ValueKey editor.tool.draw）。英文 'Doodle'。
  ///
  /// In zh, this message translates to:
  /// **'涂鸦'**
  String get viewer_editor_tool_draw;

  /// 编辑器工具页签「旋转」（ValueKey editor.tool.transform）；该页签面板同时含旋转与翻转按钮，英文界面用 'Rotate'。
  ///
  /// In zh, this message translates to:
  /// **'旋转'**
  String get viewer_editor_tool_transform;

  /// 调整（adjust）面板顶部的分组标题，右侧为「重置」按钮。英文 'Color adjustments'。
  ///
  /// In zh, this message translates to:
  /// **'色彩调整'**
  String get viewer_editor_color_adjust;

  /// 调整面板右上角「重置」文字按钮（ValueKey editor.adjust.reset），把四项调色恢复为 0。英文 'Reset'。
  ///
  /// In zh, this message translates to:
  /// **'重置'**
  String get viewer_editor_adjust_reset;

  /// 调整面板「亮度」滑杆标签（slider ValueKey 由该标签拼接，阶段 2 替换后 key 会随语言变化，需注意测试）。英文 'Brightness'。
  ///
  /// In zh, this message translates to:
  /// **'亮度'**
  String get viewer_editor_adjust_brightness;

  /// 调整面板「对比度」滑杆标签（同上，ValueKey 拼接自标签）。英文 'Contrast'。
  ///
  /// In zh, this message translates to:
  /// **'对比度'**
  String get viewer_editor_adjust_contrast;

  /// 调整面板「饱和度」滑杆标签。英文 'Saturation'。
  ///
  /// In zh, this message translates to:
  /// **'饱和度'**
  String get viewer_editor_adjust_saturation;

  /// 调整面板「色温」滑杆标签。英文 'Warmth'。
  ///
  /// In zh, this message translates to:
  /// **'色温'**
  String get viewer_editor_adjust_warmth;

  /// 裁剪（crop）面板顶部的分组标题，右侧为比例胶囊行。英文 'Crop ratio'。
  ///
  /// In zh, this message translates to:
  /// **'裁剪比例'**
  String get viewer_editor_crop_ratio_title;

  /// 裁剪比例胶囊「自由」（不锁定宽高比；ValueKey editor.crop.ratio.自由 由该标签拼接，阶段 2 需注意）。英文 'Free'。
  ///
  /// In zh, this message translates to:
  /// **'自由'**
  String get viewer_editor_crop_free;

  /// 裁剪比例胶囊「原始」（按原图宽高比裁剪）。英文 'Original'。
  ///
  /// In zh, this message translates to:
  /// **'原始'**
  String get viewer_editor_crop_original;

  /// 裁剪面板比例胶囊下方的操作提示小字。英文 'Drag the corners to resize; drag inside the box to move it.'。
  ///
  /// In zh, this message translates to:
  /// **'拖动四角调整范围，拖动框内移动位置。'**
  String get viewer_editor_crop_hint;

  /// 裁剪面板右侧主按钮（FilledButton.icon，ValueKey editor.crop.apply）；左侧「取消」按钮复用主 arb 的 common_cancel，不在此定义。英文 'Apply crop'。
  ///
  /// In zh, this message translates to:
  /// **'应用裁剪'**
  String get viewer_editor_crop_apply;

  /// 涂鸦（draw）面板「画笔颜色」分组标题，右侧为颜色圆点行。英文 'Brush color'。
  ///
  /// In zh, this message translates to:
  /// **'画笔颜色'**
  String get viewer_editor_brush_color;

  /// 涂鸦面板「笔触粗细」分组标题，右侧为细/中/粗胶囊行。英文 'Stroke width'。
  ///
  /// In zh, this message translates to:
  /// **'笔触粗细'**
  String get viewer_editor_brush_size;

  /// 涂鸦面板笔触粗细胶囊「细」（最小笔宽档）。英文 'Thin'。
  ///
  /// In zh, this message translates to:
  /// **'细'**
  String get viewer_editor_brush_thin;

  /// 涂鸦面板笔触粗细胶囊「中」（默认档）。英文 'Medium'。
  ///
  /// In zh, this message translates to:
  /// **'中'**
  String get viewer_editor_brush_medium;

  /// 涂鸦面板笔触粗细胶囊「粗」（最大笔宽档）。英文 'Thick'。
  ///
  /// In zh, this message translates to:
  /// **'粗'**
  String get viewer_editor_brush_thick;

  /// 涂鸦面板底部的操作说明小字。英文 'Drag on the image to doodle; release to finish a stroke. Use undo/redo at the top right.'。
  ///
  /// In zh, this message translates to:
  /// **'在图片上拖动即可涂鸦；松开完成一笔，可用右上角撤销/重做。'**
  String get viewer_editor_draw_hint;

  /// 变换（transform）面板左侧按钮，逆时针旋转 90°（ValueKey editor.transform.rotateLeft）。英文 'Rotate left 90°'。
  ///
  /// In zh, this message translates to:
  /// **'向左旋转 90°'**
  String get viewer_editor_rotate_left;

  /// 变换面板右侧按钮，顺时针旋转 90°（ValueKey editor.transform.rotateRight）。英文 'Rotate right 90°'。
  ///
  /// In zh, this message translates to:
  /// **'向右旋转 90°'**
  String get viewer_editor_rotate_right;

  /// 变换面板「水平翻转」按钮（ValueKey editor.transform.flipH）。英文 'Flip horizontally'。
  ///
  /// In zh, this message translates to:
  /// **'水平翻转'**
  String get viewer_editor_flip_h;

  /// 变换面板「垂直翻转」按钮（ValueKey editor.transform.flipV）。英文 'Flip vertically'。
  ///
  /// In zh, this message translates to:
  /// **'垂直翻转'**
  String get viewer_editor_flip_v;

  /// 变换面板底部的说明小字，说明非破坏编辑与另存策略。英文 'Rotation and flipping can be combined freely; the original stays unchanged and saving creates a new encrypted copy.'。
  ///
  /// In zh, this message translates to:
  /// **'旋转与翻转可任意组合；原图保持不变，保存时生成新的加密副本。'**
  String get viewer_editor_transform_hint;

  /// 保存全屏遮罩卡片的主标题（进度圈下方，ValueKey editor.saving）。英文 'Saving the edited copy'。
  ///
  /// In zh, this message translates to:
  /// **'正在保存编辑副本'**
  String get viewer_editor_saving_title;

  /// 保存遮罩卡片底部的说明小字，安抚原图安全。英文 'The original will not be overwritten.'。
  ///
  /// In zh, this message translates to:
  /// **'原图不会被覆盖。'**
  String get viewer_editor_saving_note;

  /// 文件查看器 PDF 面板（pdf_pane.dart）在传入的解密数据为空时的居中空态提示（14px 次级文字）。英文 'PDF data is empty; cannot preview'。
  ///
  /// In zh, this message translates to:
  /// **'PDF 数据为空，无法预览'**
  String get viewer_pdf_empty;

  /// PDF 面板底部页码角标在当前页未知（page == null，渲染未就绪）时显示的总页数文案，形如「共 12 页」；count=总页数。中文无形态变化仅用 other 分支（渲染结果与原文逐字一致）；英文侧用 plural =1/other，中英占位符同名 count。
  ///
  /// In zh, this message translates to:
  /// **'{count,plural, other{共 {count} 页}}'**
  String viewer_pdf_total_pages(num count);

  /// PDF 面板底部页码角标在已就绪时的当前页文案，形如「第 3 / 12 页」；page=当前页码（从 1 起）、total=总页数。英文 'Page {page} of {total}'。
  ///
  /// In zh, this message translates to:
  /// **'第 {page} / {total} 页'**
  String viewer_pdf_page_indicator(Object page, Object total);

  /// 备份页（backup_page.dart）AppBar 标题。
  ///
  /// In zh, this message translates to:
  /// **'整库备份与恢复'**
  String get backup_title;

  /// 备份页顶部红底警示条正文（ValueKey backup.clearDataWarning.text），语气为警告，提醒内部备份不是安全网。
  ///
  /// In zh, this message translates to:
  /// **'备份保存在应用内部存储，系统「清除应用数据」或卸载会一并删除；请定期导出到系统文件夹/云盘保存。'**
  String get backup_clear_data_warning;

  /// 备份页说明段（警示条下方），解释备份格式与离线爆破风险。CBBX v1/vault.meta/index.enc/Argon2id 为协议与技术术语，各语言保持原样。
  ///
  /// In zh, this message translates to:
  /// **'CBBX v1 整库备份：包含 vault.meta、index.enc、全部密文对象与缩略图。备份仅由主密码保护（不含硬件绑定）：换机、清除数据或本机硬件密钥失效后，主密码可直接恢复；请妥善保管备份文件与主密码。⚠ 备份可被离线爆破主密码（仅 Argon2id 口令门槛），请设置强主密码。'**
  String get backup_format_description;

  /// 备份页说明段（ValueKey backup.hardwareHint），解释恢复后硬件绑定重建与旧版兼容性。
  ///
  /// In zh, this message translates to:
  /// **'恢复到本机后，首次解锁成功会自动重建硬件绑定（新的硬件密钥随机会话密钥）。旧版 v1 备份同样仅由主密码保护，可直接恢复；旧版 App 不能解锁新格式备份。'**
  String get backup_hardware_hint;

  /// 备份页状态行，time 为已格式化的日期时间字符串，或 backup_last_none 的「尚未备份」。
  ///
  /// In zh, this message translates to:
  /// **'上次成功备份：{time}'**
  String backup_last_backup_at(Object time);

  /// 备份页「上次成功备份」的空态值（lastBackupAt<=0 时），作为 backup_last_backup_at 的 time 参数传入。
  ///
  /// In zh, this message translates to:
  /// **'尚未备份'**
  String get backup_last_none;

  /// 备份页主操作按钮（DsButton），语气为按钮动作。
  ///
  /// In zh, this message translates to:
  /// **'创建整库备份'**
  String get backup_create_button;

  /// 备份页次操作按钮（DsButton tonal），把最新备份导出到系统位置。
  ///
  /// In zh, this message translates to:
  /// **'导出最新备份到系统文件夹'**
  String get backup_export_latest_button;

  /// 备份页列表分组标题（加粗小标题）。
  ///
  /// In zh, this message translates to:
  /// **'可用的备份'**
  String get backup_list_title;

  /// 备份列表为空时的空态文案，语气中性。
  ///
  /// In zh, this message translates to:
  /// **'暂无备份'**
  String get backup_list_empty;

  /// 备份页底部红色提示行（danger 色），警告恢复会覆盖当前数据。
  ///
  /// In zh, this message translates to:
  /// **'提示：恢复前请先保存当前保险箱的备份；恢复操作会替换当前数据。'**
  String get backup_restore_tip;

  /// 备份列表项与完成 SnackBar 上的「导出」动作（TextButton / SnackBarAction），按钮文案。
  ///
  /// In zh, this message translates to:
  /// **'导出'**
  String get backup_action_export;

  /// 备份列表项删除 IconButton 的 tooltip，也是删除确认弹窗里的危险按钮文案（同一文案复用一个 key）。
  ///
  /// In zh, this message translates to:
  /// **'删除备份'**
  String get backup_delete_action;

  /// 备份页初始化异常时的状态行；error 为异常文本。
  ///
  /// In zh, this message translates to:
  /// **'初始化失败：{error}'**
  String backup_init_failed(Object error);

  /// 点击「创建整库备份」后、进度回调前的状态文案。
  ///
  /// In zh, this message translates to:
  /// **'正在生成解绑备份…'**
  String get backup_status_creating;

  /// 备份进度状态行；percent 为 0-100 整数字符串，current/total 为已格式化大小（如 1.2 MB）。
  ///
  /// In zh, this message translates to:
  /// **'正在备份 {percent}%（{current} / {total}）'**
  String backup_status_backup_progress(
    Object current,
    Object percent,
    Object total,
  );

  /// 备份成功后的状态行；count 为文件数，before/after 为原始与备份大小字符串。语气为完成+提醒。
  ///
  /// In zh, this message translates to:
  /// **'备份完成：{count} 个文件，{before} → {after}；备份仍在应用内部存储，请导出到系统文件夹/云盘保存'**
  String backup_status_backup_done(Object after, Object before, Object count);

  /// 备份完成后的 SnackBar（8 秒，带「导出」action）；path 为备份文件路径（运行时值）。\n 为换行。
  ///
  /// In zh, this message translates to:
  /// **'整库备份完成：{path}\n备份保存在应用内部存储，系统「清除应用数据」或卸载会一并删除，请导出到系统文件夹/云盘保存。'**
  String backup_snack_created(Object path);

  /// 备份异常时的状态行；error 为异常文本。
  ///
  /// In zh, this message translates to:
  /// **'备份失败：{error}'**
  String backup_status_failed(Object error);

  /// 恢复确认 AlertDialog 的标题，语气为询问/警告。
  ///
  /// In zh, this message translates to:
  /// **'从备份恢复整库？'**
  String get backup_restore_title;

  /// 恢复确认 AlertDialog 正文；fileName 为备份文件名。多段以 \n 分隔，⚠ 为警告标记，语气为强警告。
  ///
  /// In zh, this message translates to:
  /// **'将用备份 {fileName} 替换当前整个保险箱，当前会话会立即锁定。\n\n恢复后请用「备份创建时」的主密码 / 恢复密钥 / 胁迫密码解锁。\n备份仅由主密码保护（不含硬件绑定）：换机、卸载重装、清除应用数据后，用备份创建时的主密码即可直接恢复；恢复成功首次解锁会自动重建本机硬件绑定。\n⚠ 备份可被离线爆破主密码，请妥善保管备份文件与主密码。\n此操作会覆盖当前所有数据，无法撤销。'**
  String backup_restore_content(Object fileName);

  /// 恢复确认 AlertDialog 的危险确认按钮（FilledButton），按钮文案。
  ///
  /// In zh, this message translates to:
  /// **'确认恢复'**
  String get backup_restore_confirm;

  /// 确认恢复后、进度回调前的状态文案。
  ///
  /// In zh, this message translates to:
  /// **'正在校验并恢复…'**
  String get backup_status_restoring;

  /// 恢复进度状态行；percent 为 0-100 整数字符串，current/total 为已格式化大小。
  ///
  /// In zh, this message translates to:
  /// **'正在恢复 {percent}%（{current} / {total}）'**
  String backup_status_restore_progress(
    Object current,
    Object percent,
    Object total,
  );

  /// 恢复成功后的 SnackBar（随后跳回锁屏）；语气为完成+后续指引。
  ///
  /// In zh, this message translates to:
  /// **'恢复完成，请用备份的主密码解锁；若密码无法解锁，请用恢复密钥重置（本机硬件密钥可能不匹配）'**
  String get backup_snack_restored;

  /// 备份文件不完整时的状态行；backup truncated 为异常标识，各语言保留原样，括号内中文解释需翻译。
  ///
  /// In zh, this message translates to:
  /// **'恢复失败：backup truncated（备份不完整）'**
  String get backup_error_truncated;

  /// 恢复异常时的状态行；error 为异常文本。
  ///
  /// In zh, this message translates to:
  /// **'恢复失败：{error}'**
  String backup_status_restore_failed(Object error);

  /// 点击导出时备份文件已被删除的状态行与 SnackBar；fileName 为备份文件名。
  ///
  /// In zh, this message translates to:
  /// **'导出失败：备份文件已不存在：{fileName}'**
  String backup_export_missing(Object fileName);

  /// 打开系统保存位置选择器（SAF）期间的状态文案。
  ///
  /// In zh, this message translates to:
  /// **'请选择导出保存位置…'**
  String get backup_status_pick_location;

  /// 导出进度状态行；percent 为 0-100 整数字符串，current/total 为已格式化大小。
  ///
  /// In zh, this message translates to:
  /// **'正在导出 {percent}%（{current} / {total}）'**
  String backup_status_export_progress(
    Object current,
    Object percent,
    Object total,
  );

  /// 备份页导出成功后的状态行；dest 为目标位置描述，size 为导出大小。\n 为换行。
  ///
  /// In zh, this message translates to:
  /// **'导出完成：{dest}（{size}）\n导出的副本在系统文件夹/云盘，清除应用数据不会影响它。'**
  String backup_status_export_done(Object dest, Object size);

  /// 备份导出成功后的 SnackBar；dest 为目标位置描述。
  ///
  /// In zh, this message translates to:
  /// **'备份已导出到：{dest}'**
  String backup_snack_exported(Object dest);

  /// 删除备份确认 AlertDialog 的标题，语气为询问/警告。
  ///
  /// In zh, this message translates to:
  /// **'删除这份备份？'**
  String get backup_delete_title;

  /// 删除备份确认 AlertDialog 正文；fileName 为备份文件名，size 为格式化大小。\n 为换行。
  ///
  /// In zh, this message translates to:
  /// **'{fileName}\n大小：{size}\n\n将对该备份做 3 遍覆写（随机→零→随机）后删除，降低被恢复工具找回的概率；当前保险箱里的数据不受影响。'**
  String backup_delete_content(Object fileName, Object size);

  /// 删除备份成功后的状态行；fileName 为备份文件名。
  ///
  /// In zh, this message translates to:
  /// **'已删除备份：{fileName}'**
  String backup_status_deleted(Object fileName);

  /// 删除备份异常时的状态行；error 为异常文本。
  ///
  /// In zh, this message translates to:
  /// **'删除备份失败：{error}'**
  String backup_status_delete_failed(Object error);

  /// 创建备份前主密码确认弹窗（_BackupPasswordDialog）标题。
  ///
  /// In zh, this message translates to:
  /// **'验证主密码'**
  String get backup_verify_master_title;

  /// 主密码确认弹窗内 SecretField 的输入提示（hint）。
  ///
  /// In zh, this message translates to:
  /// **'输入主密码，生成仅由主密码保护的备份'**
  String get backup_verify_master_hint;

  /// 导出前生物识别二次确认（confirmSensitive）的提示文案；fileName 为要导出的文件名。export_sheet 与 partial_export_sheet 共用。
  ///
  /// In zh, this message translates to:
  /// **'确认导出「{fileName}」？'**
  String backup_biometric_confirm(Object fileName);

  /// 用户取消导出（生物识别取消/保存位置取消/密码弹层取消）时的 SnackBar；三处导出入口共用。
  ///
  /// In zh, this message translates to:
  /// **'已取消导出'**
  String get backup_export_cancelled;

  /// 导出进度弹层（ExportProgressSheet）处理中的大标题。
  ///
  /// In zh, this message translates to:
  /// **'正在导出'**
  String get backup_progress_title_exporting;

  /// 导出进度弹层尚未产生进度回调时的阶段文案；export 与 partial 两个进度弹层共用。
  ///
  /// In zh, this message translates to:
  /// **'准备导出…'**
  String get backup_status_preparing;

  /// 导出进度弹层进度条下方的字节进度行；current/total 为已格式化大小。
  ///
  /// In zh, this message translates to:
  /// **'已导出 {current} / {total}'**
  String backup_progress_bytes(Object current, Object total);

  /// 导出进度弹层底部的小字提示（textTertiary），语气为操作提醒。
  ///
  /// In zh, this message translates to:
  /// **'正在流式解密到目标位置，请勿锁屏或退出。'**
  String get backup_progress_hint;

  /// 导出进度弹层完成态大标题；export 与 partial 两个弹层共用。
  ///
  /// In zh, this message translates to:
  /// **'导出完成'**
  String get backup_title_done;

  /// 导出进度弹层失败态大标题；export 与 partial 两个弹层共用。
  ///
  /// In zh, this message translates to:
  /// **'导出失败'**
  String get backup_title_failed;

  /// 导出完成弹层的结果详情行；fileName 为文件名，size 为导出大小，exifStripped 传 'true'/'false' 字符串，true 时追加 EXIF 剥离说明（ICU select，避免代码拼接）。
  ///
  /// In zh, this message translates to:
  /// **'{fileName}\n共 {size}{exifStripped, select, true{\' · 已剥离 EXIF\'} other{}}'**
  String backup_result_summary(
    String exifStripped,
    Object fileName,
    Object size,
  );

  /// 导出完成弹层底部小字警告（textTertiary），提醒导出物是明文。
  ///
  /// In zh, this message translates to:
  /// **'导出的文件是解密后的明文，请妥善保管。'**
  String get backup_result_plain_warning;

  /// 多选批量「加密导出」前的生物识别确认文案；count 为选中文件数。英文侧用 ICU plural 处理单复数（1 file / N files）。
  ///
  /// In zh, this message translates to:
  /// **'确认加密导出 {count,plural, other{{count} 个文件}}？'**
  String backup_confirm_partial_export(num count);

  /// 部分导出的独立密码设置弹层（_ExportPasswordSheet）标题。
  ///
  /// In zh, this message translates to:
  /// **'设置导出密码'**
  String get backup_set_export_password_title;

  /// 设置导出密码弹层的说明文字；count 为文件数。**…** 为原文中的强调星号，原样保留。
  ///
  /// In zh, this message translates to:
  /// **'将导出 {count} 个文件的加密包（.cbbx）。导出密码独立于主密码：解密工具 / 恢复时凭此密码打开，**遗忘后无法找回**，请妥善保管。'**
  String backup_set_export_password_desc(Object count);

  /// 设置导出密码弹层第一个 SecretField 的输入提示；12 与当前策略最小长度一致（原文为字面量）。
  ///
  /// In zh, this message translates to:
  /// **'导出密码（至少 12 位）'**
  String get backup_export_password_hint;

  /// 设置导出密码弹层第二个 SecretField（确认框）的输入提示。
  ///
  /// In zh, this message translates to:
  /// **'再次输入导出密码'**
  String get backup_export_password_confirm_hint;

  /// 设置导出密码弹层两次输入不一致时的内联错误，语气为错误提示。
  ///
  /// In zh, this message translates to:
  /// **'两次输入的导出密码不一致'**
  String get backup_export_password_mismatch;

  /// 设置导出密码弹层的主操作按钮（DsButton），按钮文案。
  ///
  /// In zh, this message translates to:
  /// **'开始导出'**
  String get backup_start_export;

  /// 部分导出进度弹层转加密阶段文案（无当前文件名时）；current/total 为已处理条目序号。
  ///
  /// In zh, this message translates to:
  /// **'正在加密打包 {current} / {total}'**
  String backup_status_packing(Object current, Object total);

  /// 部分导出进度弹层转加密阶段文案（带当前文件名时）；与 backup_status_packing 按 name 是否为空二选一。
  ///
  /// In zh, this message translates to:
  /// **'正在加密打包 {current} / {total}：{name}'**
  String backup_status_packing_named(Object current, Object name, Object total);

  /// 部分导出进度弹层 packing 阶段文案。
  ///
  /// In zh, this message translates to:
  /// **'正在写入加密包…'**
  String get backup_status_writing;

  /// 部分导出从本地临时包复制到目标位置阶段的状态文案。
  ///
  /// In zh, this message translates to:
  /// **'正在保存到目标位置…'**
  String get backup_status_saving;

  /// 部分导出完成后的状态行（仅目标与大小，无后缀说明）；与 backup_status_export_done 为不同文案。
  ///
  /// In zh, this message translates to:
  /// **'导出完成：{dest}（{size}）'**
  String backup_status_done_dest(Object dest, Object size);

  /// 部分导出进度弹层 transcode 阶段的大标题。
  ///
  /// In zh, this message translates to:
  /// **'正在加密导出'**
  String get backup_title_encrypting;

  /// 部分导出进度弹层 copy 阶段的大标题。
  ///
  /// In zh, this message translates to:
  /// **'正在保存'**
  String get backup_title_saving;

  /// 部分导出完成态进度条下方的小字提醒（textTertiary），语气为警告。
  ///
  /// In zh, this message translates to:
  /// **'加密包由导出密码保护；请牢记密码——遗忘后无法打开。'**
  String get backup_done_password_reminder;

  /// 多选底部批量条（SelBatchBar）上的「加密导出」操作按钮文案。
  ///
  /// In zh, this message translates to:
  /// **'加密导出'**
  String get backup_export_encrypted;

  /// 修改主密码弹层标题下的说明文字，语气为中性解释。
  ///
  /// In zh, this message translates to:
  /// **'验证原密码后设置新密码；已加密数据不受影响（仅重新包裹根密钥）。'**
  String get password_change_desc;

  /// 修改主密码弹层第一个 SecretField（原密码）的输入提示。
  ///
  /// In zh, this message translates to:
  /// **'原密码'**
  String get password_old_hint;

  /// 修改主密码弹层新密码 SecretField 的输入提示；minLength 为策略最小长度（kMinMasterPasswordLength）。
  ///
  /// In zh, this message translates to:
  /// **'新密码（至少 {minLength} 位，避免常见口令和简单模式）'**
  String password_new_hint(Object minLength);

  /// 修改主密码弹层确认新密码 SecretField 的输入提示。
  ///
  /// In zh, this message translates to:
  /// **'再次输入新密码'**
  String get password_confirm_new_hint;

  /// 修改主密码弹层主操作按钮（DsButton），按钮文案。
  ///
  /// In zh, this message translates to:
  /// **'确认修改'**
  String get password_change_confirm;

  /// 修改主密码成功后的 SnackBar，语气为完成。
  ///
  /// In zh, this message translates to:
  /// **'主密码已修改'**
  String get password_changed_snack;

  /// 修改主密码弹层点击生成器后的状态提示（liveRegion 播报）；与 setup 片的 setup_generator_filled_notice 场景不同（此处为修改流程），单独定义。
  ///
  /// In zh, this message translates to:
  /// **'已生成并填入新密码与确认框（内容已隐藏）；请先复制保存，确认修改后无法再次查看。'**
  String get password_generator_filled_notice;

  /// 密码生成器操作区（PasswordGeneratorActions）首次生成按钮文案；SetupPage 与修改主密码弹层共用。
  ///
  /// In zh, this message translates to:
  /// **'生成强密码'**
  String get password_generate;

  /// 密码生成器操作区已有生成值后的再次生成按钮文案。
  ///
  /// In zh, this message translates to:
  /// **'重新生成'**
  String get password_regenerate;

  /// 密码生成器操作区「复制密码」按钮文案（唯一明文出口）。
  ///
  /// In zh, this message translates to:
  /// **'复制密码'**
  String get password_copy;

  /// 密码强度条（PasswordStrengthMeter）在输入为空时进度条右侧的中性占位标签。
  ///
  /// In zh, this message translates to:
  /// **'强度'**
  String get password_strength_empty_label;

  /// 密码强度条空态的无障碍语义标签（Semantics），不播报口令本身。
  ///
  /// In zh, this message translates to:
  /// **'密码强度：尚未输入'**
  String get password_strength_semantic_empty;

  /// 密码强度条非空态的无障碍语义标签；label 为强度档位词（来自 password_policy 的 strengthLabel，如 弱/一般/强）。
  ///
  /// In zh, this message translates to:
  /// **'密码强度：{label}'**
  String password_strength_semantic(Object label);

  /// 胁迫密码管理弹层（DuressPasswordSheet）标题下方的说明文字。
  ///
  /// In zh, this message translates to:
  /// **'用于被胁迫时进入独立的保险箱；它不能用于找回真实数据。'**
  String get password_duress_desc;

  /// 胁迫密码已启用时的说明段；minLength 为 kMinDuressPasswordLength。
  ///
  /// In zh, this message translates to:
  /// **'输入新的胁迫密码可更新当前设置；更新会重置独立诱饵保险箱中的内容。它应与主密码明显不同，至少 {minLength} 位；忘记后无法找回。'**
  String password_duress_update_hint(Object minLength);

  /// 胁迫密码未启用时的说明段；minLength 为 kMinDuressPasswordLength。
  ///
  /// In zh, this message translates to:
  /// **'请设置至少 {minLength} 位、与主密码不同的胁迫密码。输入它会打开一个独立的诱饵保险箱，可正常导入自己的内容；真实索引、文件与密钥都不会打开。'**
  String password_duress_create_hint(Object minLength);

  /// 胁迫密码已启用时第一个 SecretField 的输入提示（更新场景）。
  ///
  /// In zh, this message translates to:
  /// **'新的胁迫密码（至少 {minLength} 位）'**
  String password_duress_new_hint(Object minLength);

  /// 胁迫密码未启用时第一个 SecretField 的输入提示（首次设置场景）。
  ///
  /// In zh, this message translates to:
  /// **'胁迫密码（至少 {minLength} 位）'**
  String password_duress_hint(Object minLength);

  /// 胁迫密码弹层确认框 SecretField 的输入提示。
  ///
  /// In zh, this message translates to:
  /// **'再次输入胁迫密码'**
  String get password_duress_confirm_hint;

  /// 胁迫密码已启用时主操作按钮（DsButton）文案。
  ///
  /// In zh, this message translates to:
  /// **'更新胁迫密码'**
  String get password_duress_update_btn;

  /// 胁迫密码未启用时主操作按钮（DsButton）文案。
  ///
  /// In zh, this message translates to:
  /// **'启用胁迫密码'**
  String get password_duress_enable_btn;

  /// 胁迫密码已启用时下方危险文字按钮（TextButton.icon，danger 色）文案。
  ///
  /// In zh, this message translates to:
  /// **'关闭并清除胁迫密码'**
  String get password_duress_clear_btn;

  /// validateDuressPassword 校验失败提示：密码为空；内联错误显示。
  ///
  /// In zh, this message translates to:
  /// **'请输入胁迫密码'**
  String get password_duress_required;

  /// validateDuressPassword 校验失败提示：两次输入不一致；内联错误显示。
  ///
  /// In zh, this message translates to:
  /// **'两次输入的胁迫密码不一致'**
  String get password_duress_mismatch;

  /// 胁迫密码更新成功后的 SnackBar（wasEnabled=true 分支），语气为完成。
  ///
  /// In zh, this message translates to:
  /// **'胁迫密码已更新'**
  String get password_duress_updated;

  /// 胁迫密码首次启用成功后的 SnackBar（wasEnabled=false 分支），语气为完成。
  ///
  /// In zh, this message translates to:
  /// **'胁迫密码已启用'**
  String get password_duress_enabled;

  /// 关闭胁迫密码成功后的 SnackBar，语气为完成。
  ///
  /// In zh, this message translates to:
  /// **'胁迫密码已关闭'**
  String get password_duress_cleared;

  /// 关闭胁迫密码确认 AlertDialog 的标题，语气为询问。
  ///
  /// In zh, this message translates to:
  /// **'关闭胁迫密码？'**
  String get password_duress_clear_title;

  /// 关闭胁迫密码确认 AlertDialog 的正文，语气为解释影响范围。
  ///
  /// In zh, this message translates to:
  /// **'之后输入这个密码会作为普通错误密码处理，不再进入空的保险箱。独立的诱饵保险箱内容会一并清除；真实主密码、恢复密钥和真实数据都不会改变。'**
  String get password_duress_clear_content;

  /// 关闭胁迫密码/关闭删除密码两个确认弹窗共用的危险确认按钮（TextButton，danger 色）。
  ///
  /// In zh, this message translates to:
  /// **'确认关闭'**
  String get password_confirm_close;

  /// 删除密码管理弹层（DeletePasswordSheet）标题下方的说明文字。
  ///
  /// In zh, this message translates to:
  /// **'输入即全量销毁主账号数据；界面伪装为空壳诱饵，不显示销毁提示。'**
  String get password_delete_desc;

  /// 删除密码弹层内的红底高风险警示框正文（danger 色），语气为强警告；\n 为换行。
  ///
  /// In zh, this message translates to:
  /// **'高风险：输入删除密码会永久销毁真实保险库、独立诱饵库、应用内备份、安全日志与设置；主密码与恢复密钥都无法找回。外部导出的文件不在控制范围。\n先毁密钥材料再后台三遍覆写（随机→零→随机）；过程中界面与普通诱饵一致，不显示进度/提示；即使被强杀，下次启动也会继续。'**
  String get password_delete_risk_warning;

  /// 删除密码已启用时的说明段；minLength 为 kMinDuressPasswordLength（删除密码沿用同一最小长度常量）。
  ///
  /// In zh, this message translates to:
  /// **'输入新的删除密码可更新当前设置；不要与主密码、胁迫密码相同，至少 {minLength} 位。'**
  String password_delete_update_hint(Object minLength);

  /// 删除密码未启用时的说明段；minLength 为 kMinDuressPasswordLength。
  ///
  /// In zh, this message translates to:
  /// **'请设置至少 {minLength} 位、与主密码/胁迫密码不同的删除密码。忘记后无法关闭（只能继续用主密码解锁后设置新的）。'**
  String password_delete_create_hint(Object minLength);

  /// 删除密码已启用时第一个 SecretField 的输入提示（更新场景）。
  ///
  /// In zh, this message translates to:
  /// **'新的删除密码（至少 {minLength} 位）'**
  String password_delete_new_hint(Object minLength);

  /// 删除密码未启用时第一个 SecretField 的输入提示（首次设置场景）。
  ///
  /// In zh, this message translates to:
  /// **'删除密码（至少 {minLength} 位）'**
  String password_delete_hint(Object minLength);

  /// 删除密码弹层确认框 SecretField 的输入提示。
  ///
  /// In zh, this message translates to:
  /// **'再次输入删除密码'**
  String get password_delete_confirm_hint;

  /// 删除密码已启用时主操作按钮（DsButton）文案。
  ///
  /// In zh, this message translates to:
  /// **'更新删除密码'**
  String get password_delete_update_btn;

  /// 删除密码未启用时主操作按钮（DsButton）文案。
  ///
  /// In zh, this message translates to:
  /// **'启用删除密码'**
  String get password_delete_enable_btn;

  /// 删除密码已启用时下方危险文字按钮（TextButton.icon，danger 色）文案；括号内为安抚说明。
  ///
  /// In zh, this message translates to:
  /// **'关闭删除密码（不会删除数据）'**
  String get password_delete_clear_btn;

  /// validateDeletePassword 校验失败提示：密码为空；内联错误显示。
  ///
  /// In zh, this message translates to:
  /// **'请输入删除密码'**
  String get password_delete_required;

  /// validateDeletePassword 校验失败提示：两次输入不一致；内联错误显示。
  ///
  /// In zh, this message translates to:
  /// **'两次输入的删除密码不一致'**
  String get password_delete_mismatch;

  /// 更新删除密码确认 AlertDialog 的标题（wasEnabled=true），语气为询问/警告。
  ///
  /// In zh, this message translates to:
  /// **'更新删除密码？'**
  String get password_delete_update_confirm_title;

  /// 启用删除密码确认 AlertDialog 的标题（wasEnabled=false），语气为询问/警告。
  ///
  /// In zh, this message translates to:
  /// **'启用删除密码？'**
  String get password_delete_enable_confirm_title;

  /// 启用/更新删除密码确认 AlertDialog 的正文，语气为强警告；\n 为换行。
  ///
  /// In zh, this message translates to:
  /// **'在锁屏输入删除密码会立即开始全量销毁真实主账号数据：真实保险库、独立诱饵库、应用内备份、安全日志与设置；不可恢复，也无法用主密码/恢复密钥找回。\n\n销毁先毁密钥材料再后台三遍覆写。界面会进入空壳诱饵且不显示任何销毁提示。'**
  String get password_delete_confirm_content;

  /// 启用/更新删除密码确认弹窗的危险确认按钮（TextButton，danger 色），语气为知情确认。
  ///
  /// In zh, this message translates to:
  /// **'我明白，保存'**
  String get password_delete_confirm_save;

  /// 删除密码更新成功后的 SnackBar（wasEnabled=true 分支），语气为完成。
  ///
  /// In zh, this message translates to:
  /// **'删除密码已更新'**
  String get password_delete_updated;

  /// 删除密码首次启用成功后的 SnackBar（wasEnabled=false 分支），语气为完成。
  ///
  /// In zh, this message translates to:
  /// **'删除密码已启用'**
  String get password_delete_enabled;

  /// 关闭删除密码成功后的 SnackBar，语气为完成。
  ///
  /// In zh, this message translates to:
  /// **'删除密码已关闭'**
  String get password_delete_cleared;

  /// 关闭删除密码确认 AlertDialog 的标题，语气为询问。
  ///
  /// In zh, this message translates to:
  /// **'关闭删除密码？'**
  String get password_delete_clear_title;

  /// 关闭删除密码确认 AlertDialog 的正文，语气为安抚（明确不删数据）。
  ///
  /// In zh, this message translates to:
  /// **'只会移除删除密码验证器，不会删除任何数据、备份或密钥。之后输入这个密码将作为普通错误密码处理。'**
  String get password_delete_clear_content;

  /// 重命名对话框（rename_dialog.dart → showTextPromptDialog）的输入提示；标题复用 viewer_rename。
  ///
  /// In zh, this message translates to:
  /// **'新的文件名'**
  String get rename_hint;

  /// 重命名成功后的 SnackBar；name 为新文件名。「」为中文引号，各语言保留引号风格。
  ///
  /// In zh, this message translates to:
  /// **'已重命名为「{name}」'**
  String rename_done(Object name);

  /// 多选批量条（SelBatchBar）「全选」链接按钮；跨模块通用词，新增于 common_ 前缀。
  ///
  /// In zh, this message translates to:
  /// **'全选'**
  String get common_select_all;

  /// 多选批量条（SelBatchBar）「取消全选」链接按钮（allSelected 时显示）。
  ///
  /// In zh, this message translates to:
  /// **'取消全选'**
  String get common_deselect_all;

  /// 多选批量条（SelBatchBar）右上角退出多选的链接按钮。
  ///
  /// In zh, this message translates to:
  /// **'退出'**
  String get common_exit;

  /// DS 搜索框组件（DsSearchField）的默认输入提示（hint）；调用方未传 hint 时显示。
  ///
  /// In zh, this message translates to:
  /// **'搜索'**
  String get common_search;

  /// 导出失败弹层的「关闭」按钮（DsButton）；通用关闭按钮文案。注意 security_unlock_delay_off 值同为「关闭」但语义是档位开关，lead 合并时可仲裁是否统一。
  ///
  /// In zh, this message translates to:
  /// **'关闭'**
  String get common_close;

  /// 多选批量条（SelBatchBar）「加入相簿」操作按钮；与 home/viewer 的「添加到相簿…」原文不同，故单独定义。
  ///
  /// In zh, this message translates to:
  /// **'加入相簿'**
  String get batch_add_to_album;

  /// 设置首页「运行内存」卡片（MemoryUsageCard）的标题。
  ///
  /// In zh, this message translates to:
  /// **'运行内存'**
  String get memory_card_title;

  /// 运行内存卡片右上刷新 IconButton 的 tooltip。
  ///
  /// In zh, this message translates to:
  /// **'重新测量运行内存'**
  String get memory_refresh_tooltip;

  /// 运行内存卡片大数字右侧的说明小字。
  ///
  /// In zh, this message translates to:
  /// **'应用当前占用'**
  String get memory_usage_caption;

  /// 运行内存卡片图例（实色段）；size 为格式化内存大小（如 256.0 MB）。
  ///
  /// In zh, this message translates to:
  /// **'私有 {size}'**
  String memory_legend_private(Object size);

  /// 运行内存卡片图例（浅色段）；size 为格式化内存大小。
  ///
  /// In zh, this message translates to:
  /// **'共享 {size}'**
  String memory_legend_shared(Object size);

  /// 运行内存卡片无 PSS 明细时的单段图例；size 为格式化内存大小。
  ///
  /// In zh, this message translates to:
  /// **'应用 {size}'**
  String memory_legend_app(Object size);

  /// 全屏导入进度遮罩（ImportProgressOverlay）当前文件的字节进度行（无百分比时）；current/total 为已格式化大小。
  ///
  /// In zh, this message translates to:
  /// **'{current} / {total}'**
  String import_bytes_progress(Object current, Object total);

  /// 全屏导入进度遮罩当前文件的字节进度行（有百分比时）；percent 为 0-100 整数字符串。与 import_bytes_progress 按是否有百分比二选一。
  ///
  /// In zh, this message translates to:
  /// **'{current} / {total} · {percent}%'**
  String import_bytes_progress_pct(
    Object current,
    Object percent,
    Object total,
  );

  /// 时间轴日期分组标题（timeline_grouping.dart 的 timelineDayLabel 非今天/昨天分支）；month/day 为数字。「今天/昨天」复用 home_timeline_today/home_timeline_yesterday。
  ///
  /// In zh, this message translates to:
  /// **'{month}月{day}日'**
  String timeline_date(Object day, Object month);

  /// 应用背景预设选择器中 classic 预设的显示名（backdrop.dart kBackdropPresets）。
  ///
  /// In zh, this message translates to:
  /// **'经典浅色'**
  String get backdrop_preset_classic;

  /// 应用背景预设 dawn 的显示名。
  ///
  /// In zh, this message translates to:
  /// **'晨曦'**
  String get backdrop_preset_dawn;

  /// 应用背景预设 ocean 的显示名。
  ///
  /// In zh, this message translates to:
  /// **'海雾'**
  String get backdrop_preset_ocean;

  /// 应用背景预设 forest 的显示名。
  ///
  /// In zh, this message translates to:
  /// **'松林'**
  String get backdrop_preset_forest;

  /// 应用背景预设 dusk 的显示名。
  ///
  /// In zh, this message translates to:
  /// **'暮色'**
  String get backdrop_preset_dusk;

  /// 应用背景预设 sand 的显示名。
  ///
  /// In zh, this message translates to:
  /// **'暖沙'**
  String get backdrop_preset_sand;

  /// 通用「保存」按钮（重命名对话框确认等）；English: Save.
  ///
  /// In zh, this message translates to:
  /// **'保存'**
  String get common_save;

  /// 安全设置页「连续失败处置」tile 的副文案（三档说明）；档位措辞与 failPolicySummary/failPolicyLabel 保持一致。
  ///
  /// In zh, this message translates to:
  /// **'三档：锁定（推荐·数据不销毁）/ 锁定并销毁（旧“自毁”·不可恢复）/ 仅延迟累加（不锁不毁）'**
  String get security_fail_policy_options_summary;

  /// 运行内存详情页 AppBar 刷新 IconButton 的 tooltip；与卡片上的 memory_refresh_tooltip（重新测量运行内存）为不同文案。
  ///
  /// In zh, this message translates to:
  /// **'重新测量'**
  String get memory_detail_refresh_tooltip;

  /// 详情页点击「释放图片缓存」成功后的 SnackBar；count 为清理的图片数（英文侧用 ICU plural）。
  ///
  /// In zh, this message translates to:
  /// **'已清理 {count} 张图片解码缓存（内存可能延后回落）'**
  String memory_cache_cleared(num count);

  /// 详情页点击「释放图片缓存」时图片缓存为空的 SnackBar。
  ///
  /// In zh, this message translates to:
  /// **'当前没有可清理的图片缓存'**
  String get memory_cache_none;

  /// 详情页首卡大数字上方的小节标签；RSS 为技术术语保留。
  ///
  /// In zh, this message translates to:
  /// **'总计 · 常驻内存（RSS）'**
  String get memory_rss_total_label;

  /// 详情页构成条下方的说明（有 PSS 明细时显示），语气为解释。
  ///
  /// In zh, this message translates to:
  /// **'条长为常驻内存总量，按私有 / 共享拆分。私有页只属于本进程；共享页与 Flutter 引擎、系统库共用，清不掉也不该清。'**
  String get memory_legend_hint_split;

  /// 详情页构成条下方的说明（无 PSS 明细时显示）；/proc/self/smaps_rollup 为路径保留原样。
  ///
  /// In zh, this message translates to:
  /// **'本机型当前不允许读取 /proc/self/smaps_rollup 明细，因此只显示 RSS 总量，不做拆分估算。'**
  String get memory_legend_hint_plain;

  /// 详情页「内存构成」分组标题（DsSection title）。
  ///
  /// In zh, this message translates to:
  /// **'内存构成'**
  String get memory_section_composition;

  /// 「内存构成」分组的 caption（有明细时）；smaps_rollup 为技术名词保留。
  ///
  /// In zh, this message translates to:
  /// **'smaps_rollup 实测'**
  String get memory_caption_measured;

  /// 「内存构成」分组的 caption（无明细时）。
  ///
  /// In zh, this message translates to:
  /// **'明细不可读'**
  String get memory_caption_unreadable;

  /// 「内存构成」私有内存行的标签。
  ///
  /// In zh, this message translates to:
  /// **'私有内存'**
  String get memory_row_private;

  /// 私有内存行下方注释；Private_Clean/Private_Dirty 为内核字段名保留。
  ///
  /// In zh, this message translates to:
  /// **'仅本进程可用的页（Private_Clean + Private_Dirty）'**
  String get memory_note_private;

  /// 「内存构成」共享内存行的标签。
  ///
  /// In zh, this message translates to:
  /// **'共享内存'**
  String get memory_row_shared;

  /// 共享内存行下方注释；Shared_Clean/Shared_Dirty 为内核字段名保留。
  ///
  /// In zh, this message translates to:
  /// **'与系统及 Flutter 引擎共享的页（Shared_Clean + Shared_Dirty）'**
  String get memory_note_shared;

  /// 「内存构成」PSS 行的标签；PSS 为技术术语保留。
  ///
  /// In zh, this message translates to:
  /// **'按比例实际占用（PSS）'**
  String get memory_row_pss;

  /// PSS 行下方注释；原文含中文弯引号，各语言保持对应引号风格。
  ///
  /// In zh, this message translates to:
  /// **'共享页按共享进程数均摊，更接近系统眼里的“应用占用”'**
  String get memory_note_pss;

  /// 无明细时「内存构成」中 RSS 行的标签。
  ///
  /// In zh, this message translates to:
  /// **'常驻内存（RSS）'**
  String get memory_row_rss;

  /// 无明细时 RSS 行下方注释；/proc 为路径保留。
  ///
  /// In zh, this message translates to:
  /// **'当前系统不允许读取 /proc 明细'**
  String get memory_note_rss;

  /// 详情页「进程概况」分组标题（DsSection title）。
  ///
  /// In zh, this message translates to:
  /// **'进程概况'**
  String get memory_section_process;

  /// 「进程概况」当前占用行的标签；注意与卡片上的 memory_usage_caption（应用当前占用）为不同文案。
  ///
  /// In zh, this message translates to:
  /// **'当前占用'**
  String get memory_row_current;

  /// 当前占用行下方注释；ProcessInfo.currentRss 为 API 名保留，括号本地化。
  ///
  /// In zh, this message translates to:
  /// **'ProcessInfo.currentRss（RSS）'**
  String get memory_note_current;

  /// 「进程概况」峰值占用行的标签。
  ///
  /// In zh, this message translates to:
  /// **'峰值占用'**
  String get memory_row_peak;

  /// 峰值占用行下方注释；MaxRSS/VmHWM 为技术术语保留。
  ///
  /// In zh, this message translates to:
  /// **'进程启动至今最高（MaxRSS / VmHWM）'**
  String get memory_note_peak;

  /// 「进程概况」峰值余量行的标签。
  ///
  /// In zh, this message translates to:
  /// **'峰值余量'**
  String get memory_row_headroom;

  /// 峰值余量行下方注释。
  ///
  /// In zh, this message translates to:
  /// **'峰值与当前 RSS 的差值'**
  String get memory_note_headroom;

  /// 详情页「运行时缓存」分组标题（DsSection title）。
  ///
  /// In zh, this message translates to:
  /// **'运行时缓存'**
  String get memory_section_cache;

  /// 「运行时缓存」图片解码缓存行的标签。
  ///
  /// In zh, this message translates to:
  /// **'图片解码缓存'**
  String get memory_row_image_cache;

  /// 图片解码缓存为 0 时的行注释；ImageCache 为 API 名保留。
  ///
  /// In zh, this message translates to:
  /// **'暂无（Flutter ImageCache 当前 0 张）'**
  String get memory_note_cache_empty;

  /// 图片解码缓存非 0 时的行注释；count 为图片数。中英均用 ICU plural（zh other 分支）保证参数类型一致。
  ///
  /// In zh, this message translates to:
  /// **'{count,plural, other{{count} 张 · 可用下方按钮清理}}'**
  String memory_note_cache_count(num count);

  /// 「运行时缓存」缩略图内存 LRU 行的标签；LRU 为技术术语保留。
  ///
  /// In zh, this message translates to:
  /// **'缩略图内存 LRU'**
  String get memory_row_thumb_cache;

  /// 缩略图内存 LRU 行下方注释；「密盾」为应用名保留，32 MB 为上限数值。
  ///
  /// In zh, this message translates to:
  /// **'密盾加密缩略图内存缓存（上限 32 MB）；离开图库后可重新加载'**
  String get memory_note_thumb_cache;

  /// 「释放图片缓存」按钮进行中的文案（按钮 loading 态）。
  ///
  /// In zh, this message translates to:
  /// **'清理中…'**
  String get memory_cache_releasing;

  /// 详情页底部「释放图片缓存」主操作按钮（DsButton tonal）文案。
  ///
  /// In zh, this message translates to:
  /// **'释放图片缓存'**
  String get memory_release_cache_btn;

  /// 详情页底部灰色小字说明（textTertiary），语气为解释与安抚；原文含中文弯引号，各语言保持对应引号风格。
  ///
  /// In zh, this message translates to:
  /// **'RSS 包含 Flutter 引擎、图形库等公共映射，通常比系统设置里显示的“应用占用”偏大；PSS 把共享页按比例均摊，更接近实际占用。内存明细每 3 秒自动刷新，也可下拉重测。清理图片缓存只影响解码后的位图，不会删除缩略图密文或图库数据。'**
  String get memory_detail_footnote;

  /// 确认按钮（备份页主密码弹窗等语境，区别于 common_ok「确定」）；英文 Confirm。
  ///
  /// In zh, this message translates to:
  /// **'确认'**
  String get common_confirm;

  /// 文件 Tab 顶部命令条的「新建文件夹」入口按钮（create_new_folder 图标，位于「排序」与「多选」之间），同时是点击后弹出的新建文件夹对话框的标题——同一文案两处共用一个 key。语气为按钮/标题动作。英文 'New folder'。
  ///
  /// In zh, this message translates to:
  /// **'新建文件夹'**
  String get folder_create;

  /// 新建文件夹与重命名文件夹两个文本输入弹窗（showTextPromptDialog）的输入提示 hint，位于对话框标题下方。语气为中性提示。与相簿的 album_name_hint（相簿名称）为不同语境，不复用。英文 'Folder name'。
  ///
  /// In zh, this message translates to:
  /// **'输入文件夹名称'**
  String get folder_name_hint;

  /// 新建文件夹时数据层抛错后的 SnackBar（文件 Tab 顶部命令条点「新建文件夹」→ 输入名称 → 创建失败）。error 为异常文本，原样拼在冒号后。语气为错误提示。英文 'Failed to create folder: {error}'。
  ///
  /// In zh, this message translates to:
  /// **'新建文件夹失败：{error}'**
  String folder_create_failed(Object error);

  /// 文件夹卡长按菜单点「重命名」后弹出的重命名对话框标题（输入框内预填当前文件夹名，确认按钮复用 common_save「保存」）。语气为标题。与相簿的 album_rename_title（重命名相簿）同句式不同对象。英文 'Rename folder'。
  ///
  /// In zh, this message translates to:
  /// **'重命名文件夹'**
  String get folder_rename_title;

  /// 重命名文件夹时数据层抛错后的 SnackBar（长按菜单 → 重命名 → 保存失败）。error 为异常文本。语气为错误提示。与新建/删除失败的 SnackBar 句式保持一致（动词 + 失败：{error}）。英文 'Failed to rename: {error}'。
  ///
  /// In zh, this message translates to:
  /// **'重命名失败：{error}'**
  String folder_rename_failed(Object error);

  /// 文件夹卡长按菜单的「删除文件夹」菜单项（danger 红色），以及非空文件夹删除确认 AlertDialog 的标题——同一文案两处共用一个 key。语气为危险操作。与相簿的 album_delete（删除相簿）同句式不同对象。英文 'Delete folder'。
  ///
  /// In zh, this message translates to:
  /// **'删除文件夹'**
  String get folder_delete_title;

  /// 非空文件夹删除确认 AlertDialog 的正文（标题为 folder_delete_title，下方按钮为 common_cancel 与 folder_delete_confirm）。name=文件夹名；files=直接文件数、subfolders=直接子文件夹数，用 ICU plural 嵌套还原原代码的条件拼接（files=0 时只显示子文件夹段、subfolders=0 时只显示文件段、两者都非空用「、」连接），代码里不再手拼 counts。语气为警告 + 安全语义说明（条目进回收站可恢复），与回收站/查重文案的「移入回收站，可随时恢复」口径一致。英文 'Folder "{name}" contains …, and its files will be moved to the trash so you can restore them at any time.'。
  ///
  /// In zh, this message translates to:
  /// **'文件夹「{name}」内有 {files, plural, =0{{subfolders, plural, =0{} other{{subfolders} 个子文件夹}}} other{{files} 个文件{subfolders, plural, =0{} other{、{subfolders} 个子文件夹}}}}，删除后其中的文件将移入回收站，可随时恢复。'**
  String folder_delete_message(num files, Object name, num subfolders);

  /// 非空文件夹删除确认 AlertDialog 右侧的 danger 确认按钮（红色加粗文字，左侧为 common_cancel「取消」）。主 arb 无通用「删除」按钮 key，故新建。语气为危险确认。英文 'Delete'。
  ///
  /// In zh, this message translates to:
  /// **'删除'**
  String get folder_delete_confirm;

  /// 删除文件夹成功后的 SnackBar（长按菜单 → 删除文件夹 → 确认后）。name=被删文件夹名。语气为完成。与 album_created_snack 等「已…「名字」」句式一致。英文 'Deleted folder "{name}"'。
  ///
  /// In zh, this message translates to:
  /// **'已删除文件夹「{name}」'**
  String folder_deleted_snack(Object name);

  /// 删除文件夹时数据层抛错后的 SnackBar。error 为异常文本。语气为错误提示，句式与 folder_create_failed / folder_rename_failed 保持一致。英文 'Failed to delete folder: {error}'。
  ///
  /// In zh, this message translates to:
  /// **'删除文件夹失败：{error}'**
  String folder_delete_failed(Object error);

  /// 移动目标选择的统一文案，三处共用一个 key：① 文件夹卡长按菜单的「移动到文件夹」项；② 文件夹选择弹层（folderPicker）顶部标题；③ 文件 Tab 底部批量条的「移动到文件夹」操作按钮。语气为按钮/标题动作。英文 'Move to folder'。
  ///
  /// In zh, this message translates to:
  /// **'移动到文件夹'**
  String get folder_move_to;

  /// folderPicker 弹层顶部标题右侧的说明小字：移动文件夹（改父级）时显示「选择新的上级目录」，移动条目时改显已选数量（复用 home_count_items）。语气为中性指引。英文 'Choose a new parent folder'。
  ///
  /// In zh, this message translates to:
  /// **'选择新的上级目录'**
  String get folder_pick_parent_hint;

  /// folderPicker 弹层列表的第一项（home 图标，点按即移到根），以及移动成功 SnackBar 里目标为根时的显示名（folder_default_name 的对位）。语气为名词。与面包屑的 folder_crumb_root「根」为不同语境的两个文案，分别保留。英文 'Root'。
  ///
  /// In zh, this message translates to:
  /// **'根目录'**
  String get folder_root;

  /// 移动成功 SnackBar 的目标显示名兜底：目标 id 在 folders 中查不到时显示「文件夹」（正常路径显示文件夹实际名或「根目录」）。语气为名词兜底。英文 'Folder'。
  ///
  /// In zh, this message translates to:
  /// **'文件夹'**
  String get folder_default_name;

  /// 移动条目或移动文件夹成功后的 SnackBar（folderPicker 点选目标后，弹层已关闭，用外层 context 弹出）。name=目标显示名（文件夹名 / 「根目录」/「文件夹」兜底）。语气为完成。与 album_moved_into_snack（已移入「{name}」）句式一致但措辞不同（此处为「移动到」）。英文 'Moved to "{name}"'。
  ///
  /// In zh, this message translates to:
  /// **'已移动到「{name}」'**
  String folder_moved_snack(Object name);

  /// 移动条目/文件夹到目标失败时的 SnackBar（folderPicker 点选后数据层抛错，如目标不存在、防成环校验失败）。error 为异常文本。语气为错误提示。英文 'Move failed: {error}'。
  ///
  /// In zh, this message translates to:
  /// **'移动失败：{error}'**
  String folder_move_failed(Object error);

  /// 文件 Tab 顶部命令条「新建文件夹」创建成功后的 SnackBar（home_shell._createFolder）。name=新文件夹名。语气为完成。与 album_created_snack（已创建相簿「{name}」）同句式不同对象。英文 'Created folder "{name}"'。
  ///
  /// In zh, this message translates to:
  /// **'已创建文件夹「{name}」'**
  String folder_created_snack(Object name);

  /// 进入某子文件夹后该目录无文件也无子文件夹时的空态标题（DsEmptyState，folder_open 图标，下方按钮为「导入文件」）。根目录空态用 home_empty_files_title「还没有文件」，两者分支显示、互不替代。语气为中性陈述。英文 'This folder is empty'。
  ///
  /// In zh, this message translates to:
  /// **'此文件夹为空'**
  String get folder_empty_title;

  /// 子文件夹空态（folder_empty_title）下方的说明文字，解释 M8 的两条入夹路径：手动多选移动、在本文件夹内直接导入。语气为引导。英文 'Move files here, or imported files will land in this folder.'。
  ///
  /// In zh, this message translates to:
  /// **'可以把文件移动到这里，导入的文件也会落在当前文件夹。'**
  String get folder_empty_message;

  /// 子文件夹内有子文件夹但没有文件时，列表底部的灰色小字提示（13px textSecondary，位于文件夹卡片区下方、导入按钮上方）。根目录同位置显示 home_empty_files_title「还没有文件」（三元分支）。语气为中性陈述。英文 'This folder has no files yet'。
  ///
  /// In zh, this message translates to:
  /// **'此文件夹还没有文件'**
  String get folder_no_files;

  /// 文件 Tab 面包屑导航的第一段文字（点按回退到根），以及文件夹名解析失败时的兜底显示；当前级加粗。分隔符「›」为符号不翻译。与 folderPicker 的 folder_root「根目录」为不同位置的两个文案（面包屑更短）。英文 'Root'。
  ///
  /// In zh, this message translates to:
  /// **'根'**
  String get folder_crumb_root;

  /// 文件夹卡（DsListTile subtitle，文件名下方）的内容计数：恒显示文件数，子文件夹数大于 0 时追加「 · N 个子文件夹」。ICU plural 还原原三元拼接，中文侧 files 用 other（0 也显示「0 个文件」）、subfolders 用 =0 分支（0 时不显示后段）。测试断言「1 个文件」须逐字保留。英文 '{files} file(s) · {n} subfolder(s)'。
  ///
  /// In zh, this message translates to:
  /// **'{files,plural, other{{files} 个文件}}{subfolders, plural, =0{} other{ · {subfolders} 个子文件夹}}'**
  String folder_card_counts(num files, num subfolders);

  /// 数据层，gL10n 模式（library_controller.createFolder，无 context，接线用 gL10n?.folder_unnamed ?? '未命名文件夹'）：新建文件夹时名称去空白后为空的兜底名。与 data_album_unnamed「未命名相簿」同句式不同对象，兜底中文须与 arb 值逐字一致。英文 'Untitled folder'。
  ///
  /// In zh, this message translates to:
  /// **'未命名文件夹'**
  String get folder_unnamed;

  /// 数据层，gL10n 模式（library_controller 的 createFolder / moveEntriesToFolder / moveFolder 三处 StateError，无 context，接线用 gL10n?.folder_err_not_found(id) ?? '目标文件夹不存在：$id'）：目标 id 在 folders 中不存在时抛出，会经 UI 层「操作失败：{error}」包装展示给用户。id=目标文件夹 id（运行时值，不翻译）。语气为错误提示。英文 'Target folder does not exist: {id}'。
  ///
  /// In zh, this message translates to:
  /// **'目标文件夹不存在：{id}'**
  String folder_err_not_found(Object id);

  /// 数据层，gL10n 模式（library_controller.moveFolder 的 StateError，无 context，接线用 gL10n?.folder_err_cycle ?? '不能把文件夹移动到自身或它的子文件夹'）：防成环校验失败（目标父级在自身子树内）时抛出，会经 UI 层「操作失败：{error}」展示。语气为错误提示。英文 'Cannot move a folder into itself or its subfolders'。
  ///
  /// In zh, this message translates to:
  /// **'不能把文件夹移动到自身或它的子文件夹'**
  String get folder_err_cycle;

  /// 音频播放页（audio_player_page.dart）中央错误态的标题：白色 error_outline 图标下方 15 号加粗灰白文字（ValueKey audio.error）。触发场景：内存 loopback 服务绑定失败、切换曲目读字节失败、播放器初始化/播放失败、播放器 hasError。与视频页 video_error_playback「无法播放：{error}」区分：本页是无参数的通用标题，不带错误详情；配套说明见 audio_error_detail。
  ///
  /// In zh, this message translates to:
  /// **'音频无法播放'**
  String get audio_error_title;

  /// 音频播放页错误态标题（audio_error_title）正下方的说明文字（12 号浅灰、居中单行）；当错误为通用的「音频无法播放」时显示本句。语气：简短的失败解释，不暴露技术细节。
  ///
  /// In zh, this message translates to:
  /// **'文件可能已损坏或格式暂不支持'**
  String get audio_error_detail;

  /// 音频播放页顶部文件名下方的曲目序号（白色 54% 透明、11 号加粗），仅播放列表模式（传入同目录曲目）显示；index 为当前曲序号（从 1 开始），total 为曲目总数，如「3/12 首」。
  ///
  /// In zh, this message translates to:
  /// **'{index}/{total} 首'**
  String audio_track_index(Object index, Object total);

  /// 音频播放页底部控制条最左侧「上一曲」按钮（skip_previous 图标）的 tooltip/无障碍提示；单曲模式下按钮禁用置灰时仍显示。与视频页 video_tooltip_previous「上一集」区分：音频按「曲」计数。
  ///
  /// In zh, this message translates to:
  /// **'上一曲'**
  String get audio_tooltip_prev;

  /// 音频播放页底部控制条最右侧「下一曲」按钮（skip_next 图标）的 tooltip/无障碍提示；单曲模式下按钮禁用置灰时仍显示。与视频页 video_tooltip_next「下一集」区分：音频按「曲」计数。
  ///
  /// In zh, this message translates to:
  /// **'下一曲'**
  String get audio_tooltip_next;

  /// archive_pane.dart 不支持格式信息页（rar/bz2/xz/zst 源文件打开时整屏居中）正文，对应顶层 const archiveUnsupportedText；文件名下方、导出按钮上方。英文 'Preview not available; export the file and open it with an external app'。
  ///
  /// In zh, this message translates to:
  /// **'暂不支持预览，可导出后用外部工具打开'**
  String get archive_unsupported;

  /// archive_pane.dart 损坏包错误态整屏文案，对应顶层 const archiveCorruptText；也作 parseArchive/readEntry 各类解析异常的兜底文案。英文 'Cannot open archive: the file is damaged or not a valid archive format'。
  ///
  /// In zh, this message translates to:
  /// **'无法打开压缩包：文件损坏或不是有效的压缩格式'**
  String get archive_corrupt;

  /// archive_pane.dart 空包错误态 DsEmptyState 标题，对应顶层 const archiveEmptyText。英文 'No files in this archive'。
  ///
  /// In zh, this message translates to:
  /// **'压缩包内没有文件'**
  String get archive_empty_title;

  /// archive_pane.dart 空包 DsEmptyState 的补充说明（archiveEmptyHintText），以及进入某空目录时列表中央的居中提示。英文 'This archive has no browsable entries'。
  ///
  /// In zh, this message translates to:
  /// **'该压缩包没有任何可浏览的条目'**
  String get archive_empty_hint;

  /// archive_pane.dart 扩展名与魔数都无法识别时的错误态文案，对应顶层 const archiveUnknownFormatText。英文 'Unrecognized archive format; preview is not available'。
  ///
  /// In zh, this message translates to:
  /// **'无法识别的压缩格式，暂不支持预览'**
  String get archive_unknown_format;

  /// archive_pane.dart 目录列表行右侧黄色小角标（音视频/老格式等暂无查看器的条目），对应顶层 const archivePreviewPendingText；语气：短标签。英文 'Not previewable'。
  ///
  /// In zh, this message translates to:
  /// **'暂不可预览'**
  String get archive_preview_pending;

  /// archive_pane.dart 点开「暂不可预览」条目时弹出的 SnackBar，对应顶层 const archiveNotPreviewableToast。英文 'Not previewable; extract it and open it with an external app'。
  ///
  /// In zh, this message translates to:
  /// **'暂不可预览，可解压后用外部工具打开'**
  String get archive_not_previewable;

  /// archive_pane.dart 未解锁就点「解压到保险库」时的 SnackBar，对应顶层 const archiveLockedToast。英文 'The vault is locked. Unlock it and try again.'。
  ///
  /// In zh, this message translates to:
  /// **'保险库已锁定，请先解锁后重试'**
  String get archive_locked;

  /// archive_pane.dart 打开包内文本条目失败（超 256 KiB / 非 UTF-8）时的 SnackBar，对应顶层 const archiveTextUnreadableToast。英文 'Cannot preview this file: too large or not plain text'。
  ///
  /// In zh, this message translates to:
  /// **'无法预览该文件：内容过大或不是文本'**
  String get archive_text_unreadable;

  /// archive_pane.dart 解压进度弹层进行中状态的大标题（锁图标下方），对应顶层 const archiveExtractingTitle。英文 'Extracting to vault…'。
  ///
  /// In zh, this message translates to:
  /// **'正在解压到保险库…'**
  String get archive_extracting_title;

  /// archive_pane.dart 解压进度弹层进度条下方的小字说明，对应顶层 const archiveExtractingHint；语气：安全承诺。英文 'Plaintext stays in memory only; entries are encrypted when saved to the vault'。
  ///
  /// In zh, this message translates to:
  /// **'明文仅在内存中处理，完成后加密入库'**
  String get archive_extracting_hint;

  /// archive_pane.dart 解压进度弹层成功态大标题（绿色对勾下方），对应顶层 const archiveExtractDoneTitle；与 archive_extract_failed_title 成对。英文 'Extraction complete'。
  ///
  /// In zh, this message translates to:
  /// **'解压完成'**
  String get archive_extract_done_title;

  /// archive_pane.dart 解压进度弹层失败态大标题，对应顶层 const archiveExtractFailedTitle；也作为解压结果 SnackBar 的前缀语义（见 archive_extract_failed_summary）。英文 'Extraction failed'。
  ///
  /// In zh, this message translates to:
  /// **'解压失败'**
  String get archive_extract_failed_title;

  /// archive_pane.dart 批量导出全部成功后的 SnackBar；由顶层 const archiveExportDonePrefix + archiveExportDoneSuffix 拼接而来，按 §4.2 改为 ICU 插值，count=导出文件数。英文 '{count} files exported to the system folder'。
  ///
  /// In zh, this message translates to:
  /// **'已导出 {count} 个文件到系统文件夹'**
  String archive_export_done(Object count);

  /// archive_pane.dart 用户在系统保存位置选择器取消后（或中途取消）的 SnackBar；由顶层 const archiveExportCancelledPrefix 拼接而来，count=已导出文件数。英文 'Export cancelled ({count} files exported)'。
  ///
  /// In zh, this message translates to:
  /// **'已取消导出（已导出 {count} 个）'**
  String archive_export_cancelled(Object count);

  /// archive_pane.dart 解压到保险库全部成功后的 SnackBar；由顶层 const archiveExtractSnackPrefix + archiveExtractSnackSuffix 拼接而来，count=入库文件数。英文 '{count} files extracted to the vault'。
  ///
  /// In zh, this message translates to:
  /// **'已解压 {count} 个文件到保险库'**
  String archive_extract_snack(Object count);

  /// archive_pane.dart 底部多选操作栏顶部居中的已选计数行；由顶层 const archiveSelectedPrefix + archiveSelectedSuffix 拼接而来，count=已选文件数。英文 '{count} files selected'。
  ///
  /// In zh, this message translates to:
  /// **'已选择 {count} 个文件'**
  String archive_selected_count(Object count);

  /// archive_pane.dart 目录浏览头部右侧进入多选模式的 TextButton 文字，对应顶层 const archiveSelectText；与多选态下的 common_select_all / common_cancel 并排。值与主 arb home_header_select 相同但语义属压缩包面板，如 lead 要求可改复用。英文 'Select'。
  ///
  /// In zh, this message translates to:
  /// **'选择'**
  String get archive_select;

  /// archive_pane.dart 底部多选操作栏左侧主按钮（锁图标）文字，对应顶层 const archiveExtractActionText；语气：主操作按钮。英文 'Extract to vault'。
  ///
  /// In zh, this message translates to:
  /// **'解压到保险库'**
  String get archive_extract_action;

  /// archive_pane.dart 底部多选操作栏右侧次按钮（下载图标）文字，以及不支持格式信息页的导出按钮，对应顶层 const archiveExportActionText。英文 'Export to system folder'。
  ///
  /// In zh, this message translates to:
  /// **'导出到系统文件夹'**
  String get archive_export_action;

  /// archive_pane.dart 目录面包屑左侧向上箭头 IconButton 的 tooltip（位于子目录时显示），对应顶层 const archiveBackUpTooltip。英文 'Up one level'。
  ///
  /// In zh, this message translates to:
  /// **'返回上一级'**
  String get archive_back_up_tooltip;

  /// archive_pane.dart 包内图片预览页（_ArchiveImagePage）图片解码失败时破图图标下方的文案，对应顶层 const archiveImageDecodeErrorText。英文 'Cannot decode this image'。
  ///
  /// In zh, this message translates to:
  /// **'无法解码该图片'**
  String get archive_image_decode_error;

  /// archive_pane.dart 目录列表行右侧的副标题（目录行显示「文件夹」，文件行显示大小），对应顶层 const archiveFolderLabel。英文 'Folder'。
  ///
  /// In zh, this message translates to:
  /// **'文件夹'**
  String get archive_folder_label;

  /// archive_pane.dart 解压炸弹防护：条目数超限（kArchiveMaxEntries 默认 20000）时的错误态/异常文案，由 archiveBombEntriesText(int max) 生成，max=限额值。英文 'Archive has more than {max} entries; opening was refused (suspected zip bomb)'。
  ///
  /// In zh, this message translates to:
  /// **'压缩包条目数超过 {max} 个，已拒绝打开（疑似解压炸弹）'**
  String archive_bomb_entries(Object max);

  /// archive_pane.dart 解压炸弹防护：单条目解压后超限（默认 512 MiB）的错误态/异常文案，由 archiveBombEntrySizeText 生成；{size} 为 archiveLimitSizeText 格式化后的限额（如 512 MB，单位为技术写法不翻译）。英文 'A single file expands beyond {size}; extraction was refused (suspected zip bomb)'。
  ///
  /// In zh, this message translates to:
  /// **'单个文件解压后超过 {size}，已拒绝解压（疑似解压炸弹）'**
  String archive_bomb_entry_size(Object size);

  /// archive_pane.dart 解压炸弹防护：累计解压字节超限（默认 2 GiB）的错误态/异常文案，由 archiveBombTotalText 生成；{size} 同 archive_bomb_entry_size。英文 'Total expanded size exceeds {size}; extraction was refused (suspected zip bomb)'。
  ///
  /// In zh, this message translates to:
  /// **'解压后总大小超过 {size}，已拒绝解压（疑似解压炸弹）'**
  String archive_bomb_total(Object size);

  /// archive_pane.dart ArchiveListing.readEntry 读取不存在条目时抛 ArchiveParseException 的文案（会显示在错误态/Toast）；{path} 为包内相对路径，作为变量传入不逐字翻译。英文 'Entry not found in archive: {path}'。
  ///
  /// In zh, this message translates to:
  /// **'压缩包内不存在该条目：{path}'**
  String archive_entry_missing(Object path);

  /// archive_pane.dart 解压弹层返回后有失败明细时的结果 SnackBar（_extractSelected）；{error} 为第一条失败原因，count=已入库文件数。英文 'Extraction failed: {error} ({count} files imported)'。
  ///
  /// In zh, this message translates to:
  /// **'解压失败：{error}（已入库 {count} 个）'**
  String archive_extract_failed_summary(Object count, Object error);

  /// archive_pane.dart 批量导出中途写入失败的结果 SnackBar（_exportItems）；{error} 为「文件名: 异常」明细，count=已导出文件数。英文 'Export interrupted: {error} ({count} files exported)'。
  ///
  /// In zh, this message translates to:
  /// **'导出中断：{error}（已导出 {count} 个）'**
  String archive_export_interrupted(Object count, Object error);

  /// archive_pane.dart 解压进度弹层 _start 捕获非炸弹/非解析类异常时的错误文案；{error} 为异常 toString()。英文 'Extraction failed: {error}'。
  ///
  /// In zh, this message translates to:
  /// **'解压失败：{error}'**
  String archive_extract_error(Object error);

  /// archive_pane.dart 解压进度弹层成功态对勾标题下方的摘要行（_buildDone）；count=本次入库文件数。英文 '{count} files encrypted and saved to the vault'。
  ///
  /// In zh, this message translates to:
  /// **'已加密入库 {count} 个文件'**
  String archive_extract_done_summary(Object count);

  /// archive_pane.dart 解压进度弹层成功态下方的红色失败明细行（最多列前 3 条，条目间用中文分号连接）；count=失败条目数，details=已拼好的明细串。英文 '{count} failed: {details}'。
  ///
  /// In zh, this message translates to:
  /// **'{count} 个失败：{details}'**
  String archive_extract_failed_list(Object count, Object details);

  /// office_pane.dart 打不开时的统一错误态正文（zip 损坏 / XML 损坏 / 结构缺失），对应顶层 const officeErrorCorruptText，也作 OfficeFormatException 默认文案。英文 'The file is damaged or not a valid Office document'。
  ///
  /// In zh, this message translates to:
  /// **'文件已损坏，或不是有效的 Office 文档'**
  String get office_error_corrupt;

  /// office_pane.dart 三种 OOXML 容器都不匹配时的错误态正文，对应顶层 const officeErrorUnsupportedText。英文 'This Office file type is not supported yet'。
  ///
  /// In zh, this message translates to:
  /// **'暂不支持该 Office 文件类型'**
  String get office_error_unsupported;

  /// office_pane.dart 空文档/空演示的占位正文（_EmptyView 默认文案、pptx 空页卡片中央），对应顶层 const officeEmptyText。英文 'This file has no displayable content'。
  ///
  /// In zh, this message translates to:
  /// **'该文件不包含可显示的内容'**
  String get office_empty;

  /// office_pane.dart xlsx 工作表无行或无列时的占位正文，对应顶层 const officeSheetEmptyText。英文 'This worksheet has no content'。
  ///
  /// In zh, this message translates to:
  /// **'该工作表没有内容'**
  String get office_sheet_empty;

  /// office_pane.dart pptx 底部页码导航中间的文字，由顶层 const officePageIndicatorText(index, total) 生成（index 从 0 起，current=index+1）；与 viewer_pdf_page_indicator 措辞相同但归属 Office 面板。英文 'Page {current} of {total}'。
  ///
  /// In zh, this message translates to:
  /// **'第 {current} / {total} 页'**
  String office_page_indicator(Object current, Object total);

  /// office_pane.dart pptx 页码导航左侧箭头 IconButton 的 tooltip（第一页时禁用），对应顶层 const officePrevPageText。英文 'Previous page'。
  ///
  /// In zh, this message translates to:
  /// **'上一页'**
  String get office_prev_page;

  /// office_pane.dart pptx 页码导航右侧箭头 IconButton 的 tooltip（最后一页时禁用），对应顶层 const officeNextPageText。英文 'Next page'。
  ///
  /// In zh, this message translates to:
  /// **'下一页'**
  String get office_next_page;

  /// office_pane.dart xlsx 解析兜底：workbook 未给出工作表名时的默认标签（_parseXlsx 中三处兜底），index 从 1 起，显示在顶部工作表切换标签。英文 'Sheet {index}'。
  ///
  /// In zh, this message translates to:
  /// **'工作表 {index}'**
  String office_sheet_default_name(Object index);

  /// epub_pane.dart 打开失败时的整屏错误态正文（损坏/非 EPUB/结构缺失），对应顶层 const epubErrorText，也是 EpubException 的默认 reason。英文 'The file is damaged or not a valid EPUB file'。
  ///
  /// In zh, this message translates to:
  /// **'文件损坏或不是有效的 EPUB 文件'**
  String get epub_error;

  /// epub_pane.dart 章节 XHTML 在包内找不到时正文中央的占位文案，对应顶层 const epubChapterMissingText。英文 'Chapter content is missing'。
  ///
  /// In zh, this message translates to:
  /// **'章节内容缺失'**
  String get epub_chapter_missing;

  /// epub_pane.dart 空章节（解析后无块级内容）正文中央的占位文案，对应顶层 const epubChapterEmptyText。英文 'This chapter has no content'。
  ///
  /// In zh, this message translates to:
  /// **'本章没有内容'**
  String get epub_chapter_empty;

  /// epub_pane.dart 阅读页 AppBar 左侧菜单按钮的 tooltip（打开右侧目录抽屉），以及目录抽屉顶部标题，两处同一文案共用本 key。英文 'Contents'。
  ///
  /// In zh, this message translates to:
  /// **'目录'**
  String get epub_toc;

  /// epub_pane.dart 阅读页 AppBar 右侧左箭头 IconButton 的 tooltip（第一章时禁用）。英文 'Previous chapter'。
  ///
  /// In zh, this message translates to:
  /// **'上一章'**
  String get epub_prev_chapter;

  /// epub_pane.dart 阅读页 AppBar 右侧右箭头 IconButton 的 tooltip（最后一章时禁用）。英文 'Next chapter'。
  ///
  /// In zh, this message translates to:
  /// **'下一章'**
  String get epub_next_chapter;

  /// epub_pane.dart 阅读页 AppBar 底部阅读进度条下方的小字计数；current=当前章序号（从 1 起），total=章总数。英文 'Chapter {current} of {total}'。
  ///
  /// In zh, this message translates to:
  /// **'第 {current} / {total} 章'**
  String epub_chapter_progress(Object current, Object total);

  /// epub_pane.dart 无 nav/ncx 目录时的回退章标题（_toc 回退）与 AppBar 无匹配目录条目时的回退标题（_chapterTitle），number 从 1 起。英文 'Chapter {number}'。
  ///
  /// In zh, this message translates to:
  /// **'第 {number} 章'**
  String epub_chapter_fallback_title(Object number);

  /// epub_pane.dart 封面页底部 FilledButton 按钮文字（点按进入正文）。英文 'Start reading'。
  ///
  /// In zh, this message translates to:
  /// **'开始阅读'**
  String get epub_start_reading;

  /// epub_pane.dart 阅读页 AppBar 上减小正文字号的 TextButton 文字（字号已到 12pt 下限时禁用）；中英同为 'A-'，属排版符号。英文 'A-'。
  ///
  /// In zh, this message translates to:
  /// **'A-'**
  String get epub_font_decrease;

  /// epub_pane.dart 阅读页 AppBar 上增大正文字号的 TextButton 文字（字号已到 28pt 上限时禁用）；中英同为 'A+'，属排版符号。英文 'A+'。
  ///
  /// In zh, this message translates to:
  /// **'A+'**
  String get epub_font_increase;

  /// epub_pane.dart 章节内图片资源缺失或解码失败且无 alt 时显示的占位文本（块级图、行内图、errorBuilder 三处）。英文 '[image]'。
  ///
  /// In zh, this message translates to:
  /// **'[图片]'**
  String get epub_image_placeholder;

  /// epub_pane.dart 章节内图片资源缺失或解码失败但带 alt 时显示的占位文本；{alt} 为电子书 XHTML 中的 alt 属性原文（内容，不翻译）。英文 '[image: {alt}]'。
  ///
  /// In zh, this message translates to:
  /// **'[图片: {alt}]'**
  String epub_image_alt(Object alt);

  /// markdown_pane.dart 渲染视图为空（AST 为空或解析失败）时视图中央的空态文案，对应顶层 const markdownEmptyText。英文 'No content'。
  ///
  /// In zh, this message translates to:
  /// **'暂无内容'**
  String get markdown_empty;

  /// markdown_pane.dart 顶部右侧切换按钮在渲染视图下显示的文字（点击切到源码视图）。英文 'Source'。
  ///
  /// In zh, this message translates to:
  /// **'源码'**
  String get markdown_action_source;

  /// markdown_pane.dart 顶部右侧切换按钮在源码视图下显示的文字（点击切回渲染视图）。英文 'Rendered'。
  ///
  /// In zh, this message translates to:
  /// **'渲染'**
  String get markdown_action_render;
}

class _AppLocalizationsDelegate
    extends LocalizationsDelegate<AppLocalizations> {
  const _AppLocalizationsDelegate();

  @override
  Future<AppLocalizations> load(Locale locale) {
    return SynchronousFuture<AppLocalizations>(lookupAppLocalizations(locale));
  }

  @override
  bool isSupported(Locale locale) =>
      <String>['en', 'zh'].contains(locale.languageCode);

  @override
  bool shouldReload(_AppLocalizationsDelegate old) => false;
}

AppLocalizations lookupAppLocalizations(Locale locale) {
  // Lookup logic when only language code is specified.
  switch (locale.languageCode) {
    case 'en':
      return AppLocalizationsEn();
    case 'zh':
      return AppLocalizationsZh();
  }

  throw FlutterError(
    'AppLocalizations.delegate failed to load unsupported locale "$locale". This is likely '
    'an issue with the localizations generation tool. Please file an issue '
    'on GitHub with a reproducible sample app and the gen-l10n configuration '
    'that was used.',
  );
}
