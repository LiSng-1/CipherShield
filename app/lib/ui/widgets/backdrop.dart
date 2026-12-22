import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../data/app_settings.dart';
import '../../l10n/l10n.dart';
import '../theme/ds_tokens.dart';

/// 默认应用背景预设 id（与 [AppSettings.appBgPreset] 的出厂默认值一致）。
const String kDefaultBackdropPresetId = 'classic';

// 背景编辑器滑杆范围；同时作为持久化读数的归一化边界。
const double kAppBgBlurMin = 0.0;
const double kAppBgBlurMax = 20.0;
const double kAppBgDimMin = 0.0;
const double kAppBgDimMax = 0.8;
const double kAppBgOverlayMin = 0.0;
const double kAppBgOverlayMax = 0.8;
const double kLockBgScaleMin = 1.0;
const double kLockBgScaleMax = 2.5;
const double kLockBgOffsetMin = -1.0;
const double kLockBgOffsetMax = 1.0;
const double kLockBgDimMin = 0.0;
const double kLockBgDimMax = 0.9;

/// 内置应用背景预设：id、显示名、原始渐变色与亮度配平。
///
/// [colors] 按左上 → 右下排列；[brightness] 是 0..1 的提亮比例，绘制前把
/// 原始色向白色插值（0 使用原色，1 完全提亮为白色），由 [resolvedPresetColors]
/// 统一处理，使所有预设都停留在浅色主题可读的范围内。
@immutable
class BackdropPreset {
  const BackdropPreset({
    required this.id,
    required this.label,
    required this.colors,
    this.brightness = 0,
  });

  final String id;
  final String label;
  final List<Color> colors;
  final double brightness;

  /// 经亮度配平后可直接用于 [LinearGradient] 的颜色。
  List<Color> get resolvedColors => resolvedPresetColors(this);

  /// 预设渐变（左上 → 右下）。
  LinearGradient get gradient => LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: resolvedColors,
  );
}

/// 6 个内置预设；第一个（classic）是默认值，浅色/深色下随 [DsColors.bg] 动态取色
/// （见 [resolvedPresetColors]），这里保留占位浅色值。
///
/// label 经 [gL10n] 取本地化显示名（key `backdrop_preset_*`），缓存未同步时回退
/// 模板中文原文（与 arb 中文逐字一致）。
List<BackdropPreset> get kBackdropPresets => <BackdropPreset>[
  BackdropPreset(
    id: kDefaultBackdropPresetId,
    label: gL10n?.backdrop_preset_classic ?? '经典浅色',
    colors: <Color>[Color(0xFFFFFFFF), Color(0xFFECEFFA), Color(0xFFFFFFFF)],
  ),
  BackdropPreset(
    id: 'dawn',
    label: gL10n?.backdrop_preset_dawn ?? '晨曦',
    colors: <Color>[Color(0xFFF1C4D4), Color(0xFFF5D6B5), Color(0xFFE7D9F2)],
    brightness: 0.35,
  ),
  BackdropPreset(
    id: 'ocean',
    label: gL10n?.backdrop_preset_ocean ?? '海雾',
    colors: <Color>[Color(0xFF9CC5E4), Color(0xFFB3D9DD), Color(0xFFC0D0EE)],
    brightness: 0.35,
  ),
  BackdropPreset(
    id: 'forest',
    label: gL10n?.backdrop_preset_forest ?? '松林',
    colors: <Color>[Color(0xFFA6CBAD), Color(0xFFC3DBBE), Color(0xFFDDE3B4)],
    brightness: 0.4,
  ),
  BackdropPreset(
    id: 'dusk',
    label: gL10n?.backdrop_preset_dusk ?? '暮色',
    colors: <Color>[Color(0xFFC0AFE2), Color(0xFFB4C1EB), Color(0xFFE5B9C9)],
    brightness: 0.32,
  ),
  BackdropPreset(
    id: 'sand',
    label: gL10n?.backdrop_preset_sand ?? '暖沙',
    colors: <Color>[Color(0xFFE9C797), Color(0xFFEFD9AE), Color(0xFFE6CFB8)],
    brightness: 0.35,
  ),
];

final Map<String, BackdropPreset> _backdropPresetsById =
    <String, BackdropPreset>{
      for (final BackdropPreset preset in kBackdropPresets) preset.id: preset,
    };

/// 按 id 查找预设；null、未知、大小写或首尾空白差异统一回退 classic。
BackdropPreset backdropPresetById(String? id) {
  final String key = (id ?? '').trim().toLowerCase();
  return _backdropPresetsById[key] ?? kBackdropPresets.first;
}

/// 把预设原始色按 brightness 向白色提亮；超出 0..1 的亮度先归一化。
/// 默认经典预设跟随当前主题：浅色白底、深色黑底，保证全局背景与主题一致。
List<Color> resolvedPresetColors(BackdropPreset preset) {
  if (preset.id == kDefaultBackdropPresetId) {
    return DsColors.isDark
        ? const <Color>[Color(0xFF000000), Color(0xFF0E141F), Color(0xFF000000)]
        : const <Color>[
            Color(0xFFFFFFFF),
            Color(0xFFECEFFA),
            Color(0xFFFFFFFF),
          ];
  }
  final double lift = clampBackdropValue(preset.brightness, 0, 1, fallback: 0);
  return <Color>[
    for (final Color color in preset.colors)
      if (lift <= 0) color else Color.lerp(color, Colors.white, lift)!,
  ];
}

/// 主题色叠加层：左上角最浓、向右下渐隐，避免默认 20% 叠加把整屏压成蓝色。
LinearGradient appBackdropOverlayGradient(double alpha) {
  final double a = clampBackdropValue(alpha, 0, 1, fallback: 0);
  return LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: <Color>[
      DsColors.primary.withValues(alpha: a),
      DsColors.primary.withValues(alpha: a * 0.45),
      DsColors.primary.withValues(alpha: a * 0.12),
    ],
    stops: const <double>[0, 0.5, 1],
  );
}

/// 把 [value] 归一化到 [min, max]；NaN 回退到 [fallback]（同样会被限制在范围内）。
double clampBackdropValue(
  double value,
  double min,
  double max, {
  double fallback = 0,
}) {
  assert(min <= max);
  double bound(double v) => v < min ? min : (v > max ? max : v);
  if (value.isNaN) {
    return fallback.isNaN ? min : bound(fallback);
  }
  return bound(value);
}

double normalizeAppBgBlur(double value) =>
    clampBackdropValue(value, kAppBgBlurMin, kAppBgBlurMax);

double normalizeAppBgDim(double value) =>
    clampBackdropValue(value, kAppBgDimMin, kAppBgDimMax);

double normalizeAppBgOverlay(double value) => clampBackdropValue(
  value,
  kAppBgOverlayMin,
  kAppBgOverlayMax,
  fallback: 0.2,
);

double normalizeLockBgScale(double value) =>
    clampBackdropValue(value, kLockBgScaleMin, kLockBgScaleMax, fallback: 1);

double normalizeLockBgOffset(double value) =>
    clampBackdropValue(value, kLockBgOffsetMin, kLockBgOffsetMax);

double normalizeLockBgDim(double value) =>
    clampBackdropValue(value, kLockBgDimMin, kLockBgDimMax, fallback: 0.45);

/// 滑杆右侧展示的数值文案。
String backdropBlurLabel(double value) =>
    normalizeAppBgBlur(value).toStringAsFixed(1);

String backdropPercentLabel(double value) =>
    '${(clampBackdropValue(value, 0, 1) * 100).round()}%';

String backdropScaleLabel(double value) =>
    '${normalizeLockBgScale(value).toStringAsFixed(2)}×';

String backdropOffsetLabel(double value) =>
    normalizeLockBgOffset(value).toStringAsFixed(2);

/// 将背景相关字段恢复为 [AppSettings] 出厂默认值；不影响其他设置字段。
void resetBackdropSettings(AppSettings settings) {
  final AppSettings defaults = AppSettings();
  settings.appBgPath = defaults.appBgPath;
  settings.appBgPreset = defaults.appBgPreset;
  settings.appBgBlur = defaults.appBgBlur;
  settings.appBgDim = defaults.appBgDim;
  settings.appBgOverlay = defaults.appBgOverlay;
  settings.lockBgPath = defaults.lockBgPath;
  settings.lockBgScale = defaults.lockBgScale;
  settings.lockBgOffsetX = defaults.lockBgOffsetX;
  settings.lockBgOffsetY = defaults.lockBgOffsetY;
  settings.lockBgDim = defaults.lockBgDim;
}

/// 返回可用的本地图片路径：null / 空白 / 文件不存在 → null。
String? existingBackdropImagePath(String? path) {
  final String? trimmed = path?.trim();
  if (trimmed == null || trimmed.isEmpty) return null;
  try {
    return File(trimmed).existsSync() ? trimmed : null;
  } catch (_) {
    return null;
  }
}

bool hasExistingBackdropImage(String? path) =>
    existingBackdropImagePath(path) != null;

/// 取路径中的文件名（兼容 Windows `\` 与 POSIX `/`）。
String backdropImageFileName(String path) {
  final String normalized = path.replaceAll('\\', '/');
  final int slash = normalized.lastIndexOf('/');
  final String name = slash >= 0 ? normalized.substring(slash + 1) : normalized;
  return name.isEmpty ? normalized : name;
}

/// 锁屏图片平移：offset 归一化到 [-1, 1]，±1 对应平移半个视口宽/高。
Offset lockBackdropTranslation({
  required double offsetX,
  required double offsetY,
  required double width,
  required double height,
}) {
  return Offset(
    normalizeLockBgOffset(offsetX) * width * 0.5,
    normalizeLockBgOffset(offsetY) * height * 0.5,
  );
}

/// 背景解码宽度：按物理像素限制在 320..2048，避免大图按原尺寸解码占用内存。
int backdropDecodeWidth(BuildContext context, {double? maxWidth}) {
  final double? logical = maxWidth ?? MediaQuery.maybeSizeOf(context)?.width;
  final double ratio = MediaQuery.maybeDevicePixelRatioOf(context) ?? 1.0;
  if (logical == null ||
      !logical.isFinite ||
      logical <= 0 ||
      !ratio.isFinite ||
      ratio <= 0) {
    return 1024;
  }
  final int px = (logical * ratio).round();
  return px < 320 ? 320 : (px > 2048 ? 2048 : px);
}

/// 锁屏兜底渐变：跟随主题，浅色白底 / 深色纯黑底。
List<Color> lockBackdropFallbackColors() {
  return DsColors.isDark
      ? const <Color>[Color(0xFF000000), Color(0xFF0A0E15), Color(0xFF000000)]
      : const <Color>[Color(0xFFFFFFFF), Color(0xFFF7F9FE), Color(0xFFEDF2FC)];
}

/// gpsli_flutter 浅色模式业务背景取色（默认 seed #3478F5、soft 风格）：
/// bgSoft → bg 的纵向渐变，右上角 accent 蓝、左上角 info 青两枚柔光斑。
const Color _kGpsliLightBgTop = Color(0xFFFBFBFB);
const Color _kGpsliLightBgBottom = Color(0xFFF3F3F4);
const Color _kGpsliLightAccent = Color(0xFF3478F5);
const Color _kGpsliLightInfo = Color(0xFF1D97AF);

/// 应用背景：浅色模式为 gpsli_flutter 同款渐变（bgSoft→bg + 双柔光斑），
/// 深色模式保持纯黑（DsColors.bg）。
class AppBackdrop extends StatelessWidget {
  const AppBackdrop({
    super.key,
    this.imagePath,
    this.presetId = kDefaultBackdropPresetId,
    this.blur = 0,
    this.dim = 0,
    this.overlay = 0.2,
  });

  final String? imagePath;
  final String presetId;
  final double blur;
  final double dim;
  final double overlay;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: RepaintBoundary(
        // 自身订阅色板 revision：const 构造在主题切换时也能刷新渐变/黑色底。
        child: ValueListenableBuilder<int>(
          valueListenable: DsColors.revision,
          builder: (BuildContext context, int _, Widget? _) {
            if (DsColors.isDark) {
              return ColoredBox(
                key: const ValueKey<String>('backdrop.app.solid'),
                color: DsColors.bg,
                child: const SizedBox.expand(),
              );
            }
            return DecoratedBox(
              key: const ValueKey<String>('backdrop.app.gpsli'),
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: <Color>[_kGpsliLightBgTop, _kGpsliLightBgBottom],
                ),
              ),
              child: Stack(
                fit: StackFit.expand,
                children: const <Widget>[
                  Positioned(
                    top: -90,
                    right: -70,
                    child: _BackdropGlow(
                      color: _kGpsliLightAccent,
                      alpha: 0.14,
                      size: 240,
                    ),
                  ),
                  Positioned(
                    top: 40,
                    left: -100,
                    child: _BackdropGlow(
                      color: _kGpsliLightInfo,
                      alpha: 0.10,
                      size: 220,
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

/// 柔光斑：中心向边缘透明衰减（对应 gpsli_flutter 的 `_glow`）。
class _BackdropGlow extends StatelessWidget {
  const _BackdropGlow({
    required this.color,
    required this.alpha,
    required this.size,
  });

  final Color color;
  final double alpha;
  final double size;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: RadialGradient(
          colors: <Color>[
            color.withValues(alpha: alpha),
            color.withValues(alpha: 0.0),
          ],
        ),
      ),
    );
  }
}

/// 锁屏背景：跟随主题的纯色（浅色纯白 / 深色纯黑），不支持自定义图片。
class LockBackdrop extends StatelessWidget {
  const LockBackdrop({
    super.key,
    this.imagePath,
    this.scale = 1,
    this.offsetX = 0,
    this.offsetY = 0,
    this.dim = 0.45,
  });

  final String? imagePath;
  final double scale;
  final double offsetX;
  final double offsetY;
  final double dim;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: RepaintBoundary(
        child: ColoredBox(
          key: const ValueKey<String>('backdrop.lock.solid'),
          color: DsColors.bg,
          child: const SizedBox.expand(),
        ),
      ),
    );
  }
}
