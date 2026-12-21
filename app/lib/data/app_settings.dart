import '../security/fail_policy.dart';
import '../security/unlock_throttle.dart';
import '../ui/theme/app_transition.dart';
import '../ui/widgets/preview_veil.dart';

/// 当前 APK versionCode（pubspec version 的 `+N`），用于 lastSeenVersionCode 降级检测。
const int kAppVersionCode = 15;

/// 50+ 项 AppSettings 全量数据模型（字段名/默认值对齐旧版 AppSettings.kt，见 docs/01 §11）。
/// M1 使用可变模型 + JSON 快照持久化；Riverpod 层通过 `SettingsNotifier.set` 触发整体替换。
class AppSettings {
  AppSettings({
    // ---------- 外观 ----------
    this.themeMode = 'light',
    this.darkScheduleEnabled = false,
    this.darkFromHour = 22,
    this.darkToHour = 7,
    this.lockBgPath,
    this.lockBgScale = 1.0,
    this.lockBgOffsetX = 0.0,
    this.lockBgOffsetY = 0.0,
    this.lockBgDim = 0.45,
    this.appBgPath,
    this.appBgPreset = 'classic',
    this.appBgBlur = 0.0,
    this.appBgDim = 0.0,
    this.appBgOverlay = 0.2,
    this.hapticEnabled = true,
    this.hapticStrength = 'medium',
    this.reduceMotion = false,
    this.appTransition = 'fade',
    this.glassStyle = 'lite',
    this.gridColumns = 3,
    this.gridCorner = 16.0,
    this.gridSpacing = 5.0,
    this.thumbQualityPx = 512,
    this.viewerDimAlpha = 1.0,
    this.timelineGrouped = true,
    this.showGestureHints = true,
    // ---------- 安全 ----------
    this.autoLockSeconds = 30,
    this.instantLockOnBackground = false,
    this.proximityGuardEnabled = true,
    this.screenshotProtection = true,
    this.blurPreviews = false,
    this.previewVeilMode = 'off',
    this.failPolicy = 'lock',
    this.selfDestructEnabled = true,
    this.selfDestructThreshold = 5,
    this.unlockFailDelayMs = 0,
    this.imeAutoSwitch = true,
    this.stripExifOnExport = true,
    this.recycleRetentionDays = 30,
    this.lastBackupAt = 0,
    // ---------- 播放与查看器 ----------
    this.defaultPlaybackSpeed = 1.0,
    this.autoPlayNext = true,
    this.rememberPosition = true,
    this.backgroundPlay = false,
    this.autoPipEnabled = true,
    this.filmStripEnabled = true,
    this.doubleTapZoom = 2.5,
    this.seekStepSeconds = 10,
    this.longPressSpeed = 0.0,
    this.introSkipSeconds = 0,
    this.endSkipSeconds = 0,
    this.rememberBrightness = false,
    this.savedBrightness = 0.5,
    this.videoMuteStart = false,
    this.videoFillScreen = false,
    this.subtitlesEnabled = true,
    this.loudnessBoostDb = 0.0,
    List<String>? loopEntryIds,
    // ---------- 其他 ----------
    this.importMoveEnabled = true,
    this.ruleLargeMb = 10,
    this.sortField = 'date',
    this.sortDir = 'desc',
    this.lastSeenVersionCode = 0,
  }) : loopEntryIds = loopEntryIds ?? <String>[];

  // 外观
  String themeMode;
  bool darkScheduleEnabled;
  int darkFromHour;
  int darkToHour;
  String? lockBgPath;
  double lockBgScale;
  double lockBgOffsetX;
  double lockBgOffsetY;
  double lockBgDim;
  String? appBgPath;
  String appBgPreset;
  double appBgBlur;
  double appBgDim;
  double appBgOverlay;
  bool hapticEnabled;
  String hapticStrength;
  bool reduceMotion;
  String appTransition;
  String glassStyle;
  int gridColumns;
  double gridCorner;
  double gridSpacing;
  int thumbQualityPx;
  double viewerDimAlpha;
  bool timelineGrouped;
  bool showGestureHints;

  // 安全
  int autoLockSeconds;
  bool instantLockOnBackground;
  bool proximityGuardEnabled;
  bool screenshotProtection;

  /// legacy：已被 [previewVeilMode] 取代；读写保留防止旧配置/降级丢字段。
  bool blurPreviews;
  String previewVeilMode;

  /// 连续失败处置三档：'lock'（默认/推荐）/ 'lockAndDestroy' / 'delayOnly'
  /// （见 security/fail_policy.dart）。旧配置缺失该字段时迁移为 'lock'
  /// （含旧自毁用户：防 DoS 优先，统一改为锁定）。
  String failPolicy;

  /// legacy：旧「连续失败自毁」总开关；行为已改由 [failPolicy] 驱动，
  /// 本字段读写保留仅为旧配置/降级兼容，不再参与任何处置决策。
  bool selfDestructEnabled;

  /// 处置阈值（连续失败次数，5/10/20 可选；字段名沿用旧版自毁阈值）。
  int selfDestructThreshold;
  int unlockFailDelayMs;
  bool imeAutoSwitch;
  bool stripExifOnExport;
  int recycleRetentionDays;
  int lastBackupAt;

  // 播放与查看器
  double defaultPlaybackSpeed;
  bool autoPlayNext;
  bool rememberPosition;
  bool backgroundPlay;
  bool autoPipEnabled;
  bool filmStripEnabled;
  double doubleTapZoom;
  int seekStepSeconds;
  double longPressSpeed;
  int introSkipSeconds;
  int endSkipSeconds;
  bool rememberBrightness;
  double savedBrightness;
  bool videoMuteStart;
  bool videoFillScreen;
  bool subtitlesEnabled;
  double loudnessBoostDb;
  List<String> loopEntryIds;

  // 其他
  bool importMoveEnabled;
  int ruleLargeMb;
  String sortField;
  String sortDir;
  int lastSeenVersionCode;

  static const int schemaVersion = 1;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'schema': schemaVersion,
    // 外观（25）
    'themeMode': themeMode,
    'darkScheduleEnabled': darkScheduleEnabled,
    'darkFromHour': darkFromHour,
    'darkToHour': darkToHour,
    'lockBgPath': lockBgPath,
    'lockBgScale': lockBgScale,
    'lockBgOffsetX': lockBgOffsetX,
    'lockBgOffsetY': lockBgOffsetY,
    'lockBgDim': lockBgDim,
    'appBgPath': appBgPath,
    'appBgPreset': appBgPreset,
    'appBgBlur': appBgBlur,
    'appBgDim': appBgDim,
    'appBgOverlay': appBgOverlay,
    'hapticEnabled': hapticEnabled,
    'hapticStrength': hapticStrength,
    'reduceMotion': reduceMotion,
    'appTransition': appTransition,
    'glassStyle': glassStyle,
    'gridColumns': gridColumns,
    'gridCorner': gridCorner,
    'gridSpacing': gridSpacing,
    'thumbQualityPx': thumbQualityPx,
    'viewerDimAlpha': viewerDimAlpha,
    'timelineGrouped': timelineGrouped,
    'showGestureHints': showGestureHints,
    // 安全（13）
    'autoLockSeconds': autoLockSeconds,
    'instantLockOnBackground': instantLockOnBackground,
    'proximityGuardEnabled': proximityGuardEnabled,
    'screenshotProtection': screenshotProtection,
    'blurPreviews': blurPreviews,
    'previewVeilMode': previewVeilMode,
    'failPolicy': failPolicy,
    'selfDestructEnabled': selfDestructEnabled,
    'selfDestructThreshold': selfDestructThreshold,
    'unlockFailDelayMs': unlockFailDelayMs,
    'imeAutoSwitch': imeAutoSwitch,
    'stripExifOnExport': stripExifOnExport,
    'recycleRetentionDays': recycleRetentionDays,
    'lastBackupAt': lastBackupAt,
    // 播放与查看器（18）
    'defaultPlaybackSpeed': defaultPlaybackSpeed,
    'autoPlayNext': autoPlayNext,
    'rememberPosition': rememberPosition,
    'backgroundPlay': backgroundPlay,
    'autoPipEnabled': autoPipEnabled,
    'filmStripEnabled': filmStripEnabled,
    'doubleTapZoom': doubleTapZoom,
    'seekStepSeconds': seekStepSeconds,
    'longPressSpeed': longPressSpeed,
    'introSkipSeconds': introSkipSeconds,
    'endSkipSeconds': endSkipSeconds,
    'rememberBrightness': rememberBrightness,
    'savedBrightness': savedBrightness,
    'videoMuteStart': videoMuteStart,
    'videoFillScreen': videoFillScreen,
    'subtitlesEnabled': subtitlesEnabled,
    'loudnessBoostDb': loudnessBoostDb,
    'loopEntryIds': loopEntryIds,
    // 其他（5）
    'importMoveEnabled': importMoveEnabled,
    'ruleLargeMb': ruleLargeMb,
    'sortField': sortField,
    'sortDir': sortDir,
    'lastSeenVersionCode': lastSeenVersionCode,
  };

  /// 主题模式仅接受 light / dark / system，其余值回退 light。
  static String normalizeThemeMode(String? value) {
    final String v = (value ?? '').trim().toLowerCase();
    return (v == 'dark' || v == 'system') ? v : 'light';
  }

  /// 液态玻璃档位仅接受 lite / full，其余值回退 lite（当前真机性能默认）。
  static String normalizeGlassStyle(String? value) {
    final String v = (value ?? '').trim().toLowerCase();
    return v == 'full' ? 'full' : 'lite';
  }

  /// 连续失败处置三档规范化：非法值/缺失一律回退 'lock'（安全默认）。
  static String normalizeFailPolicy(String? value) =>
      failPolicyToJson(failPolicyFrom(value));

  factory AppSettings.fromJson(Map<String, dynamic> json) {
    final AppSettings d = AppSettings();
    T pick<T>(String key, T fallback) {
      final dynamic v = json[key];
      if (v == null) return fallback;
      if (v is T) return v;
      if (T == double && v is num) return v.toDouble() as T;
      if (T == int && v is num) return v.toInt() as T;
      return fallback;
    }

    return AppSettings(
      themeMode: AppSettings.normalizeThemeMode(pick('themeMode', d.themeMode)),
      darkScheduleEnabled: pick('darkScheduleEnabled', d.darkScheduleEnabled),
      darkFromHour: pick('darkFromHour', d.darkFromHour),
      darkToHour: pick('darkToHour', d.darkToHour),
      lockBgPath: json['lockBgPath'] as String?,
      lockBgScale: pick('lockBgScale', d.lockBgScale),
      lockBgOffsetX: pick('lockBgOffsetX', d.lockBgOffsetX),
      lockBgOffsetY: pick('lockBgOffsetY', d.lockBgOffsetY),
      lockBgDim: pick('lockBgDim', d.lockBgDim),
      appBgPath: json['appBgPath'] as String?,
      appBgPreset: pick('appBgPreset', d.appBgPreset),
      appBgBlur: pick('appBgBlur', d.appBgBlur),
      appBgDim: pick('appBgDim', d.appBgDim),
      appBgOverlay: pick('appBgOverlay', d.appBgOverlay),
      hapticEnabled: pick('hapticEnabled', d.hapticEnabled),
      hapticStrength: pick('hapticStrength', d.hapticStrength),
      reduceMotion: pick('reduceMotion', d.reduceMotion),
      // 缺失/非法 appTransition 的旧配置：归一到 fade（默认）。
      appTransition: appTransitionModeToJson(
        appTransitionModeFrom(json['appTransition'] as String?),
      ),
      glassStyle: AppSettings.normalizeGlassStyle(
        pick('glassStyle', d.glassStyle),
      ),
      gridColumns: pick('gridColumns', d.gridColumns),
      gridCorner: pick('gridCorner', d.gridCorner),
      gridSpacing: pick('gridSpacing', d.gridSpacing),
      thumbQualityPx: pick('thumbQualityPx', d.thumbQualityPx),
      viewerDimAlpha: pick('viewerDimAlpha', d.viewerDimAlpha),
      timelineGrouped: pick('timelineGrouped', d.timelineGrouped),
      showGestureHints: pick('showGestureHints', d.showGestureHints),
      autoLockSeconds: pick('autoLockSeconds', d.autoLockSeconds),
      instantLockOnBackground: pick(
        'instantLockOnBackground',
        d.instantLockOnBackground,
      ),
      proximityGuardEnabled: pick(
        'proximityGuardEnabled',
        d.proximityGuardEnabled,
      ),
      screenshotProtection: pick(
        'screenshotProtection',
        d.screenshotProtection,
      ),
      blurPreviews: pick('blurPreviews', d.blurPreviews),
      // 缺失 previewVeilMode 的旧配置：按 legacy blurPreviews 回退到 blur/off。
      previewVeilMode: previewVeilModeToJson(
        previewVeilModeFrom(
          json['previewVeilMode'] as String?,
          pick('blurPreviews', d.blurPreviews),
        ),
      ),
      selfDestructEnabled: pick('selfDestructEnabled', d.selfDestructEnabled),
      selfDestructThreshold: pick(
        'selfDestructThreshold',
        d.selfDestructThreshold,
      ),
      // 旧配置缺失 failPolicy：迁移为 'lock'（拍板：防 DoS 优先，旧自毁用户
      // 升级后也改为锁定）；非法值同样回退 'lock'。
      failPolicy: AppSettings.normalizeFailPolicy(
        json['failPolicy'] as String?,
      ),
      unlockFailDelayMs: clampUnlockFailDelayMs(
        pick('unlockFailDelayMs', d.unlockFailDelayMs),
      ),
      imeAutoSwitch: pick('imeAutoSwitch', d.imeAutoSwitch),
      stripExifOnExport: pick('stripExifOnExport', d.stripExifOnExport),
      recycleRetentionDays: pick(
        'recycleRetentionDays',
        d.recycleRetentionDays,
      ),
      lastBackupAt: pick('lastBackupAt', d.lastBackupAt),
      defaultPlaybackSpeed: pick(
        'defaultPlaybackSpeed',
        d.defaultPlaybackSpeed,
      ),
      autoPlayNext: pick('autoPlayNext', d.autoPlayNext),
      rememberPosition: pick('rememberPosition', d.rememberPosition),
      backgroundPlay: pick('backgroundPlay', d.backgroundPlay),
      autoPipEnabled: pick('autoPipEnabled', d.autoPipEnabled),
      filmStripEnabled: pick('filmStripEnabled', d.filmStripEnabled),
      doubleTapZoom: pick('doubleTapZoom', d.doubleTapZoom),
      seekStepSeconds: pick('seekStepSeconds', d.seekStepSeconds),
      longPressSpeed: pick('longPressSpeed', d.longPressSpeed),
      introSkipSeconds: pick('introSkipSeconds', d.introSkipSeconds),
      endSkipSeconds: pick('endSkipSeconds', d.endSkipSeconds),
      rememberBrightness: pick('rememberBrightness', d.rememberBrightness),
      savedBrightness: pick('savedBrightness', d.savedBrightness),
      videoMuteStart: pick('videoMuteStart', d.videoMuteStart),
      videoFillScreen: pick('videoFillScreen', d.videoFillScreen),
      subtitlesEnabled: pick('subtitlesEnabled', d.subtitlesEnabled),
      loudnessBoostDb: pick('loudnessBoostDb', d.loudnessBoostDb),
      loopEntryIds: (json['loopEntryIds'] as List<dynamic>?)
          ?.map((e) => e.toString())
          .toList(),
      importMoveEnabled: pick('importMoveEnabled', d.importMoveEnabled),
      ruleLargeMb: pick('ruleLargeMb', d.ruleLargeMb),
      sortField: pick('sortField', d.sortField),
      sortDir: pick('sortDir', d.sortDir),
      lastSeenVersionCode: pick('lastSeenVersionCode', d.lastSeenVersionCode),
    );
  }

  /// Fields count sanity (used by tests to keep parity with docs/01 §11).
  static const List<String> allKeys = <String>[
    'themeMode',
    'darkScheduleEnabled',
    'darkFromHour',
    'darkToHour',
    'lockBgPath',
    'lockBgScale',
    'lockBgOffsetX',
    'lockBgOffsetY',
    'lockBgDim',
    'appBgPath',
    'appBgPreset',
    'appBgBlur',
    'appBgDim',
    'appBgOverlay',
    'hapticEnabled',
    'hapticStrength',
    'reduceMotion',
    'appTransition',
    'glassStyle',
    'gridColumns',
    'gridCorner',
    'gridSpacing',
    'thumbQualityPx',
    'viewerDimAlpha',
    'timelineGrouped',
    'showGestureHints',
    'autoLockSeconds',
    'instantLockOnBackground',
    'proximityGuardEnabled',
    'screenshotProtection',
    'blurPreviews',
    'previewVeilMode',
    'failPolicy',
    'selfDestructEnabled',
    'selfDestructThreshold',
    'unlockFailDelayMs',
    'imeAutoSwitch',
    'stripExifOnExport',
    'recycleRetentionDays',
    'lastBackupAt',
    'defaultPlaybackSpeed',
    'autoPlayNext',
    'rememberPosition',
    'backgroundPlay',
    'autoPipEnabled',
    'filmStripEnabled',
    'doubleTapZoom',
    'seekStepSeconds',
    'longPressSpeed',
    'introSkipSeconds',
    'endSkipSeconds',
    'rememberBrightness',
    'savedBrightness',
    'videoMuteStart',
    'videoFillScreen',
    'subtitlesEnabled',
    'loudnessBoostDb',
    'loopEntryIds',
    'importMoveEnabled',
    'ruleLargeMb',
    'sortField',
    'sortDir',
    'lastSeenVersionCode',
  ];
}
