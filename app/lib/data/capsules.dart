/// 相册顶部分类胶囊自定义框架（设计见 docs/18）。
///
/// - 预设胶囊（[kCapsulePresets]）内置、不可删，但可隐藏、可排序；
/// - 自定义胶囊（[CustomCapsule]）可增删改排序，条件为多个维度的 AND；
/// - 显隐与顺序持久化在 [AppSettings.capsuleHiddenIds] / [AppSettings.capsuleOrder]，
///   自定义项整体存 [AppSettings.customCapsulesJson]（损坏降级，见 decodeCustomCapsules）；
/// - 所有可复用谓词都是产品里已真实生效的筛选逻辑（_apply 既有 switch + 智能相簿匹配），
///   不发明无法落地的筛选。
library;

import 'dart:convert';

import '../l10n/l10n.dart';
import 'app_settings.dart';
import 'models.dart';
import 'smart_albums.dart';

// ---------------------------------------------------------------------------
// 筛选条件（可复用谓词）
// ---------------------------------------------------------------------------

/// 自定义胶囊可复用的筛选条件；每一项都对应一个真实作用于列表的谓词。
enum CapsuleCondition {
  favorite, // 收藏
  unfavorite, // 未收藏
  inbox, // 收件箱
  unsorted, // 未整理（不在收件箱且未归入相簿）
  large, // 大文件（≥ 设置里的大文件阈值 ruleLargeMb）
  recentImport, // 最近添加（7 天内导入）
  lastMonth, // 上个月（拍摄于上个自然月）
  screenshots, // 截图（文件名/路径匹配，同智能相簿）
  camera, // 相机（文件名/路径匹配，同智能相簿）
  downloads, // 下载（文件名/路径匹配，同智能相簿）
}

/// 条件展示名（编辑面板表单单选用）。
Map<CapsuleCondition, String> get kCapsuleConditionLabels =>
    <CapsuleCondition, String>{
      CapsuleCondition.favorite: gL10n?.data_capsule_favorite ?? '收藏',
      CapsuleCondition.unfavorite: gL10n?.data_capsule_unfavorite ?? '未收藏',
      CapsuleCondition.inbox: gL10n?.data_capsule_inbox ?? '收件箱',
      CapsuleCondition.unsorted: gL10n?.data_capsule_unsorted ?? '未整理',
      CapsuleCondition.large: gL10n?.data_capsule_large ?? '大文件',
      CapsuleCondition.recentImport:
          gL10n?.data_capsule_recent_import ?? '最近添加',
      CapsuleCondition.lastMonth: gL10n?.data_capsule_last_month ?? '上个月',
      CapsuleCondition.screenshots:
          gL10n?.data_smart_album_screenshots ?? '截图',
      CapsuleCondition.camera: gL10n?.data_smart_album_camera ?? '相机',
      CapsuleCondition.downloads:
          gL10n?.data_smart_album_downloads ?? '下载',
    };

/// 智能相簿类条件（按文件名/路径匹配）与既有 SmartAlbumKind 的对应。
SmartAlbumKind? _smartKindOf(CapsuleCondition c) => switch (c) {
  CapsuleCondition.screenshots => SmartAlbumKind.screenshots,
  CapsuleCondition.camera => SmartAlbumKind.camera,
  CapsuleCondition.downloads => SmartAlbumKind.downloads,
  _ => null,
};

/// 条件的谓词摘要（编辑面板行副标题）。
String capsuleConditionSummary(CapsuleCondition c) => switch (c) {
  CapsuleCondition.favorite =>
    gL10n?.data_capsule_summary_favorite ?? '仅收藏的条目',
  CapsuleCondition.unfavorite =>
    gL10n?.data_capsule_summary_unfavorite ?? '未收藏的条目',
  CapsuleCondition.inbox =>
    gL10n?.data_capsule_summary_inbox ?? '收件箱中的条目',
  CapsuleCondition.unsorted =>
    gL10n?.data_capsule_summary_unsorted ?? '未进收件箱且未归入相簿',
  CapsuleCondition.large =>
    gL10n?.data_capsule_summary_large ?? '大于等于设置里的大文件阈值',
  CapsuleCondition.recentImport =>
    gL10n?.data_capsule_summary_recent_import ?? '7 天内导入的条目',
  CapsuleCondition.lastMonth =>
    gL10n?.data_capsule_summary_last_month ?? '拍摄于上个自然月',
  CapsuleCondition.screenshots =>
    gL10n?.data_capsule_summary_screenshots ??
    '文件名/路径含截图关键词（同智能相簿）',
  CapsuleCondition.camera =>
    gL10n?.data_capsule_summary_camera ??
    '文件名/路径含相机关键词（同智能相簿）',
  CapsuleCondition.downloads =>
    gL10n?.data_capsule_summary_downloads ??
    '文件名/路径含下载关键词（同智能相簿）',
};

/// 按名取条件；未知 id 返回 null（损坏数据降级）。
CapsuleCondition? capsuleConditionFrom(String? name) {
  if (name == null) return null;
  for (final CapsuleCondition c in CapsuleCondition.values) {
    if (c.name == name) return c;
  }
  return null;
}

/// 条件谓词求值。[nowMs] 供测试注入时间；预设谓词与 home_shell 旧 switch 逐字等价。
bool matchesCapsuleCondition(
  CapsuleCondition c,
  Entry e,
  AppSettings st, {
  int? nowMs,
}) {
  final int now = nowMs ?? DateTime.now().millisecondsSinceEpoch;
  switch (c) {
    case CapsuleCondition.favorite:
      return e.favorite;
    case CapsuleCondition.unfavorite:
      return !e.favorite;
    case CapsuleCondition.inbox:
      return e.inbox;
    case CapsuleCondition.unsorted:
      return !e.inbox && e.albumIds.isEmpty;
    case CapsuleCondition.large:
      return e.plainSize >= st.ruleLargeMb * 1024 * 1024;
    case CapsuleCondition.recentImport:
      // 与旧 switch 一致：只判上界（7 天内导入）。
      return now - e.importedAt <= 7 * 86400000;
    case CapsuleCondition.lastMonth: {
      final DateTime nowDt = DateTime.fromMillisecondsSinceEpoch(now);
      final DateTime prevMonth = DateTime(nowDt.year, nowDt.month - 1);
      final DateTime t = DateTime.fromMillisecondsSinceEpoch(e.takenAt);
      return t.year == prevMonth.year && t.month == prevMonth.month;
    }
    case CapsuleCondition.screenshots:
    case CapsuleCondition.camera:
    case CapsuleCondition.downloads:
      return matchesSmartAlbum(e, _smartKindOf(c)!, nowMs: now);
  }
}

// ---------------------------------------------------------------------------
// 预设胶囊目录
// ---------------------------------------------------------------------------

/// 内置预设胶囊：不可删，可隐藏、可排序。[condition] 为 null 表示无谓词（恒通过）。
class CapsulePreset {
  const CapsulePreset({
    required this.id,
    required this.label,
    required this.image,
    required this.video,
    required this.condition,
  });

  /// 稳定英文 id（序列化与顺序解析用，永不改名）。
  final String id;

  /// 展示名。
  final String label;

  /// 是否出现在图片 Tab。
  final bool image;

  /// 是否出现在视频 Tab。
  final bool video;

  /// 复用的筛选谓词；null = 恒通过（当前仅「全部」）。
  final CapsuleCondition? condition;

  bool appliesTo({required bool image}) => image ? this.image : video;
}

/// 内置预设目录；**数组顺序即默认显示顺序**，按 kind 过滤后必须与旧
/// `_imageChips` / `_videoChips` 逐项一致（docs/18 §3.1，升级零变化）。
List<CapsulePreset> get kCapsulePresets => <CapsulePreset>[
  CapsulePreset(
    id: 'all',
    label: gL10n?.data_capsule_all ?? '全部',
    image: true,
    video: true,
    condition: null,
  ),
  CapsulePreset(
    id: 'recent',
    label: gL10n?.data_capsule_recent_import ?? '最近添加',
    image: true,
    video: true,
    condition: CapsuleCondition.recentImport,
  ),
  CapsulePreset(
    id: 'favorite',
    label: gL10n?.data_capsule_favorite ?? '收藏',
    image: true,
    video: true,
    condition: CapsuleCondition.favorite,
  ),
  CapsulePreset(
    id: 'large',
    label: gL10n?.data_capsule_large ?? '大文件',
    image: true,
    video: true,
    condition: CapsuleCondition.large,
  ),
  CapsulePreset(
    id: 'screenshots',
    label: gL10n?.data_smart_album_screenshots ?? '截图',
    image: false,
    video: true,
    condition: CapsuleCondition.screenshots,
  ),
  CapsulePreset(
    id: 'inbox',
    label: gL10n?.data_capsule_inbox ?? '收件箱',
    image: true,
    video: true,
    condition: CapsuleCondition.inbox,
  ),
  CapsulePreset(
    id: 'lastMonth',
    label: gL10n?.data_capsule_last_month ?? '上个月',
    image: true,
    video: true,
    condition: CapsuleCondition.lastMonth,
  ),
  CapsulePreset(
    id: 'unfavorite',
    label: gL10n?.data_capsule_unfavorite ?? '未收藏',
    image: true,
    video: true,
    condition: CapsuleCondition.unfavorite,
  ),
  CapsulePreset(
    id: 'unsorted',
    label: gL10n?.data_capsule_unsorted ?? '未整理',
    image: true,
    video: false,
    condition: CapsuleCondition.unsorted,
  ),
];

/// 按 id 取预设；未知 id 返回 null。
CapsulePreset? presetById(String id) {
  for (final CapsulePreset p in kCapsulePresets) {
    if (p.id == id) return p;
  }
  return null;
}

/// 预设行副标题（条件摘要）。
String presetSummary(CapsulePreset p) {
  if (p.id == 'all') {
    return gL10n?.data_capsule_summary_all ?? '显示全部条目';
  }
  final CapsuleCondition? c = p.condition;
  if (c == null) {
    return gL10n?.data_capsule_summary_no_predicate ?? '等同全部（无谓词）';
  }
  return capsuleConditionSummary(c);
}

// ---------------------------------------------------------------------------
// 自定义胶囊
// ---------------------------------------------------------------------------

/// 自定义胶囊：名称 + 适用 Tab + 多维度 AND 筛选条件。
class CustomCapsule {
  CustomCapsule({
    required this.id,
    required this.label,
    this.image = true,
    this.video = true,
    this.condition,
    this.keyword = '',
    this.days = 0,
    this.minSizeMb = 0,
  });

  /// 生成新胶囊 id（'c' + 微秒时间戳 + 进程内序号，避免同微秒碰撞）。
  static int _seq = 0;
  static String newId() =>
      'c${DateTime.now().microsecondsSinceEpoch}${_seq++}';

  final String id;
  final String label;
  final bool image;
  final bool video;

  /// 预设筛选条件复用（可空）。
  final CapsuleCondition? condition;

  /// 名称匹配关键词：fileName / relPath / note 包含（不区分大小写，可空）。
  final String keyword;

  /// 时间范围：拍摄于最近 N 天（0 = 不启用）。
  final int days;

  /// 大小阈值：≥ N MB（0 = 不启用）。
  final int minSizeMb;

  bool appliesTo({required bool image}) => image ? this.image : video;

  bool get hasCondition =>
      condition != null ||
      keyword.trim().isNotEmpty ||
      days > 0 ||
      minSizeMb > 0;

  /// 条件摘要（编辑面板行副标题）。
  String get summary {
    final List<String> parts = <String>[];
    final CapsuleCondition? c = condition;
    if (c != null) parts.add(kCapsuleConditionLabels[c] ?? c.name);
    final String kw = keyword.trim();
    if (kw.isNotEmpty) {
      parts.add(gL10n?.data_capsule_summary_keyword(kw) ?? '含「$kw」');
    }
    if (days > 0) {
      parts.add(gL10n?.data_capsule_summary_days(days) ?? '近 $days 天拍摄');
    }
    if (minSizeMb > 0) parts.add('≥ $minSizeMb MB');
    if (parts.isEmpty) {
      return gL10n?.data_capsule_summary_empty ?? '无条件（等同全部）';
    }
    return parts.join(' · ');
  }

  /// 多维度 AND 谓词；[nowMs] 供测试注入时间。
  bool matches(Entry e, AppSettings st, {int? nowMs}) {
    final CapsuleCondition? c = condition;
    if (c != null && !matchesCapsuleCondition(c, e, st, nowMs: nowMs)) {
      return false;
    }
    final String kw = keyword.trim().toLowerCase();
    if (kw.isNotEmpty) {
      final bool hit =
          e.fileName.toLowerCase().contains(kw) ||
          (e.relPath ?? '').toLowerCase().contains(kw) ||
          e.note.toLowerCase().contains(kw);
      if (!hit) return false;
    }
    if (days > 0) {
      final int now = nowMs ?? DateTime.now().millisecondsSinceEpoch;
      if (e.takenAt <= 0) return false;
      final int age = now - e.takenAt;
      // 上界 = N 天内；下界容 1 天时钟偏差（与智能相簿 recent30 同款防御）。
      if (age > days * 86400000 || age < -86400000) return false;
    }
    if (minSizeMb > 0 && e.plainSize < minSizeMb * 1024 * 1024) return false;
    return true;
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'label': label,
    'image': image,
    'video': video,
    'condition': condition?.name,
    'keyword': keyword,
    'days': days,
    'minSizeMb': minSizeMb,
  };

  /// 解析单个自定义胶囊对象；任何损坏（缺 id/label、id 冲突预设、kinds 全 false）
  /// 返回 null 并被上层丢弃，保留同数组中的其余合法条目。
  static CustomCapsule? tryParse(Map<String, dynamic> j) {
    final dynamic id = j['id'];
    final dynamic label = j['label'];
    if (id is! String || id.trim().isEmpty) return null;
    if (label is! String || label.trim().isEmpty) return null;
    final String trimmedId = id.trim();
    if (presetById(trimmedId) != null) return null; // 与预设 id 冲突：丢弃
    final bool image = j['image'] is bool ? j['image'] as bool : true;
    final bool video = j['video'] is bool ? j['video'] as bool : true;
    if (!image && !video) return null; // 适用范围非法：丢弃
    final dynamic rawKeyword = j['keyword'];
    return CustomCapsule(
      id: trimmedId,
      label: label.trim(),
      image: image,
      video: video,
      condition: capsuleConditionFrom(
        j['condition'] is String ? j['condition'] as String : null,
      ),
      keyword: rawKeyword is String ? rawKeyword.trim() : '',
      days: _clampInt(j['days'], 0, 3650),
      minSizeMb: _clampInt(j['minSizeMb'], 0, 1048576),
    );
  }

  static int _clampInt(dynamic v, int min, int max) {
    if (v is! num) return min;
    final int i = v.toInt();
    return i < min ? min : (i > max ? max : i);
  }
}

/// 解码自定义胶囊 JSON：整串损坏/非数组 → 空数组；单条损坏/重复 id → 丢该条。
List<CustomCapsule> decodeCustomCapsules(String raw) {
  dynamic decoded;
  try {
    decoded = jsonDecode(raw);
  } catch (_) {
    return const <CustomCapsule>[];
  }
  if (decoded is! List<dynamic>) return const <CustomCapsule>[];
  final List<CustomCapsule> out = <CustomCapsule>[];
  final Set<String> seen = <String>{};
  for (final dynamic item in decoded) {
    if (item is! Map<String, dynamic>) continue;
    final CustomCapsule? c = CustomCapsule.tryParse(item);
    if (c != null && seen.add(c.id)) out.add(c);
  }
  return out;
}

// ---------------------------------------------------------------------------
// 顺序解析
// ---------------------------------------------------------------------------

/// 顺序列表清洗：只保留非空字符串、去重（损坏数据降级）。
List<String> sanitizeIdList(Iterable<dynamic>? raw) {
  if (raw == null) return <String>[];
  final Set<String> seen = <String>{};
  final List<String> out = <String>[];
  for (final dynamic v in raw) {
    if (v is! String) continue;
    final String t = v.trim();
    if (t.isNotEmpty && seen.add(t)) out.add(t);
  }
  return out;
}

/// 解析全量显示顺序（含隐藏的预设与两个 Tab 的项）：
/// `capsuleOrder` 中合法项在前，缺失项（老数据 / 新增预设 / 新建自定义）按
/// 「目录默认顺序 → 自定义创建顺序」补到末尾；未知 id、重复 id 直接丢弃。
List<String> resolveFullOrder(AppSettings st) {
  final List<CustomCapsule> customs = decodeCustomCapsules(st.customCapsulesJson);
  final List<String> defaults = <String>[
    for (final CapsulePreset p in kCapsulePresets) p.id,
    for (final CustomCapsule c in customs) c.id,
  ];
  final Set<String> known = defaults.toSet();
  final Set<String> seen = <String>{};
  final List<String> ordered = <String>[];
  for (final String id in sanitizeIdList(st.capsuleOrder)) {
    if (!known.contains(id) || !seen.add(id)) continue;
    ordered.add(id);
  }
  for (final String id in defaults) {
    if (seen.add(id)) ordered.add(id);
  }
  return ordered;
}

/// 统一视图：预设或自定义胶囊（编辑面板行 / 点按筛选共用）。
class ResolvedCapsule {
  ResolvedCapsule.preset(CapsulePreset p)
    : preset = p,
      custom = null,
      id = p.id,
      label = p.label;

  ResolvedCapsule.custom(CustomCapsule c)
    : custom = c,
      preset = null,
      id = c.id,
      label = c.label;

  final CapsulePreset? preset;
  final CustomCapsule? custom;
  final String id;
  final String label;

  /// 筛选谓词分发：预设走内置条件，自定义走多维度 AND。
  bool matches(Entry e, AppSettings st, {int? nowMs}) {
    final CapsulePreset? p = preset;
    if (p != null) {
      final CapsuleCondition? c = p.condition;
      return c == null || matchesCapsuleCondition(c, e, st, nowMs: nowMs);
    }
    return custom!.matches(e, st, nowMs: nowMs);
  }

  /// 条件摘要（编辑面板行副标题）。
  String get summary =>
      preset != null ? presetSummary(preset!) : custom!.summary;
}

/// 编辑面板行：按 kind 过滤的**全部**胶囊（含已隐藏的预设，供重新显示）。
/// [image] 为 null 时同时列出图片与视频两类（设置页管理入口）。
List<ResolvedCapsule> resolveCapsuleRows(AppSettings st, {bool? image}) {
  final List<CustomCapsule> customs = decodeCustomCapsules(st.customCapsulesJson);
  final Map<String, CustomCapsule> byId = <String, CustomCapsule>{
    for (final CustomCapsule c in customs) c.id: c,
  };
  final List<ResolvedCapsule> out = <ResolvedCapsule>[];
  for (final String id in resolveFullOrder(st)) {
    final CapsulePreset? p = presetById(id);
    if (p != null) {
      if (image == null || p.appliesTo(image: image)) {
        out.add(ResolvedCapsule.preset(p));
      }
      continue;
    }
    final CustomCapsule? c = byId[id];
    if (c != null && (image == null || c.appliesTo(image: image))) {
      out.add(ResolvedCapsule.custom(c));
    }
  }
  return out;
}

/// 相册顶部实际显示的胶囊（按 kind 过滤 + 去掉隐藏的预设）。
/// 全部被隐藏时回退「全部」预设，保证列表始终有可点的胶囊（docs/18 §7）。
List<ResolvedCapsule> resolveCapsules(AppSettings st, {required bool image}) {
  final Set<String> hidden = sanitizeIdList(st.capsuleHiddenIds).toSet();
  final List<ResolvedCapsule> rows = <ResolvedCapsule>[
    for (final ResolvedCapsule r in resolveCapsuleRows(st, image: image))
      if (!(r.preset != null && hidden.contains(r.id))) r,
  ];
  if (rows.isEmpty) {
    return <ResolvedCapsule>[
      ResolvedCapsule.preset(presetById('all')!),
    ];
  }
  return rows;
}

// ---------------------------------------------------------------------------
// 变更操作（在 SettingsNotifier.set 的 mutate 回调里调用，直接改克隆对象）
// ---------------------------------------------------------------------------

/// 显示/隐藏预设（只对预设生效；自定义项没有隐藏态，用删除表达）。
void setPresetHidden(AppSettings s, String id, bool hidden) {
  if (presetById(id) == null) return;
  final List<String> ids = sanitizeIdList(s.capsuleHiddenIds);
  if (hidden) {
    if (!ids.contains(id)) ids.add(id);
  } else {
    ids.remove(id);
  }
  s.capsuleHiddenIds = ids;
}

/// 把 [id] 在 [displayed]（当前面板可见行）范围内上移（dir=-1）/下移（dir=1）。
/// 另一 Tab 专属项不在 [displayed] 中：跳过但保持它们在全量顺序里的占位。
/// 写回全量 [AppSettings.capsuleOrder]；无可交换位置时返回 false。
bool moveCapsule(AppSettings s, List<String> displayed, String id, int dir) {
  final List<String> full = resolveFullOrder(s);
  final int from = full.indexOf(id);
  if (from < 0 || !displayed.contains(id)) return false;
  final Set<String> vis = displayed.toSet();
  final int step = dir > 0 ? 1 : -1;
  for (int i = from + step; i >= 0 && i < full.length; i += step) {
    if (!vis.contains(full[i])) continue;
    final String tmp = full[from];
    full[from] = full[i];
    full[i] = tmp;
    s.capsuleOrder = full;
    return true;
  }
  return false;
}

/// 新增自定义胶囊（JSON 数组追加；显示位置由 resolveFullOrder 补到末尾）。
void addCustomCapsule(AppSettings s, CustomCapsule c) {
  final List<CustomCapsule> list = decodeCustomCapsules(s.customCapsulesJson)
    ..removeWhere((CustomCapsule x) => x.id == c.id)
    ..add(c);
  s.customCapsulesJson = _encodeCustomCapsules(list);
}

/// 覆盖更新自定义胶囊（按 id 原位替换，顺序不变）。
void updateCustomCapsule(AppSettings s, CustomCapsule c) {
  final List<CustomCapsule> list = decodeCustomCapsules(s.customCapsulesJson);
  final int i = list.indexWhere((CustomCapsule x) => x.id == c.id);
  if (i < 0) {
    addCustomCapsule(s, c);
    return;
  }
  list[i] = c;
  s.customCapsulesJson = _encodeCustomCapsules(list);
}

/// 删除自定义胶囊：清 JSON，并把它的 id 从全量顺序里出清。
void removeCustomCapsule(AppSettings s, String id) {
  final List<CustomCapsule> list = decodeCustomCapsules(
    s.customCapsulesJson,
  )..removeWhere((CustomCapsule x) => x.id == id);
  s.customCapsulesJson = _encodeCustomCapsules(list);
  s.capsuleOrder = resolveFullOrder(s);
}

/// 恢复预设默认：取消全部隐藏 + 顺序回目录默认（**保留自定义胶囊**）。
void restorePresetCapsuleDefaults(AppSettings s) {
  s.capsuleHiddenIds = <String>[];
  s.capsuleOrder = <String>[];
}

/// 清除全部自定义胶囊（保留预设及其顺序）。
void clearCustomCapsules(AppSettings s) {
  s.customCapsulesJson = '[]';
  s.capsuleOrder = resolveFullOrder(s);
}

String _encodeCustomCapsules(List<CustomCapsule> list) =>
    jsonEncode(<dynamic>[for (final CustomCapsule c in list) c.toJson()]);
