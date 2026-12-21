import 'dart:io';
import 'dart:ui' show Color, Offset;

import 'package:cipher_shield/data/app_settings.dart';
import 'package:cipher_shield/ui/widgets/backdrop.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show Alignment;

void main() {
  group('内置背景预设', () {
    test('4–6 个预设，id 与 label 唯一且默认是 classic', () {
      expect(kBackdropPresets.length, inInclusiveRange(4, 6));
      expect(kDefaultBackdropPresetId, 'classic');
      expect(kBackdropPresets.first.id, kDefaultBackdropPresetId);

      final List<String> ids = kBackdropPresets
          .map((BackdropPreset p) => p.id)
          .toList();
      final List<String> labels = kBackdropPresets
          .map((BackdropPreset p) => p.label)
          .toList();
      expect(ids.toSet().length, ids.length);
      expect(labels.toSet().length, labels.length);

      for (final BackdropPreset p in kBackdropPresets) {
        expect(p.id, isNotEmpty);
        expect(p.label, isNotEmpty);
        expect(p.colors.length, inInclusiveRange(2, 3));
        expect(p.brightness, inInclusiveRange(0, 1));
      }
    });

    test('classic 跟随主题纯白/纯黑并使用左上到右下的渐变', () {
      final BackdropPreset classic = backdropPresetById('classic');
      expect(classic.id, 'classic');
      expect(classic.label, '经典浅色');
      expect(classic.brightness, 0);
      expect(classic.resolvedColors.first, const Color(0xFFFFFFFF));
      expect(classic.resolvedColors.last, const Color(0xFFFFFFFF));
      expect(classic.gradient.colors, classic.resolvedColors);
      expect(classic.gradient.begin, Alignment.topLeft);
      expect(classic.gradient.end, Alignment.bottomRight);
    });

    test('未知/空 id 回退 classic，已知 id 忽略大小写与空白命中本身', () {
      expect(backdropPresetById(null).id, 'classic');
      expect(backdropPresetById('').id, 'classic');
      expect(backdropPresetById('   ').id, 'classic');
      expect(backdropPresetById('no-such-preset').id, 'classic');
      expect(backdropPresetById(' CLASSIC ').id, 'classic');
      expect(backdropPresetById('dawn').id, 'dawn');
      expect(backdropPresetById('Dawn').label, '晨曦');
    });

    test('brightness 向白色提亮原始色，并在 0..1 截断', () {
      final BackdropPreset classic = backdropPresetById('classic');
      expect(resolvedPresetColors(classic), classic.colors);

      const BackdropPreset raw = BackdropPreset(
        id: 'unit',
        label: 'unit',
        colors: <Color>[Color(0xFF101010)],
        brightness: 0.5,
      );
      final Color lifted = resolvedPresetColors(raw).single;
      expect(
        lifted.computeLuminance(),
        greaterThan(const Color(0xFF101010).computeLuminance()),
      );
      expect(
        lifted,
        Color.lerp(const Color(0xFF101010), const Color(0xFFFFFFFF), 0.5),
      );
      expect(lifted, isNot(const Color(0xFF101010)));

      const BackdropPreset tooBright = BackdropPreset(
        id: 'unit',
        label: 'unit',
        colors: <Color>[Color(0xFF101010)],
        brightness: 9,
      );
      expect(resolvedPresetColors(tooBright).single, const Color(0xFFFFFFFF));

      const BackdropPreset negative = BackdropPreset(
        id: 'unit',
        label: 'unit',
        colors: <Color>[Color(0xFF101010)],
        brightness: -3,
      );
      expect(resolvedPresetColors(negative).single, const Color(0xFF101010));
    });
  });

  group('clamp / normalize', () {
    test('clampBackdropValue 处理边界、无穷与 NaN', () {
      expect(clampBackdropValue(5, 0, 1), 1);
      expect(clampBackdropValue(-2, 0, 1), 0);
      expect(clampBackdropValue(0.3, 0, 1), 0.3);
      expect(clampBackdropValue(double.infinity, 0, 1), 1);
      expect(clampBackdropValue(double.negativeInfinity, 0, 1), 0);
      expect(clampBackdropValue(double.nan, 0, 1, fallback: 0.25), 0.25);
      expect(clampBackdropValue(double.nan, 2, 4, fallback: 100), 4);
      expect(clampBackdropValue(double.nan, 2, 4, fallback: double.nan), 2);
    });

    test('各滑杆边界与 app_settings 默认值一致', () {
      final AppSettings defaults = AppSettings();
      expect(normalizeAppBgBlur(defaults.appBgBlur), 0);
      expect(normalizeAppBgDim(defaults.appBgDim), 0);
      expect(normalizeAppBgOverlay(defaults.appBgOverlay), closeTo(0.2, 1e-9));
      expect(normalizeLockBgScale(defaults.lockBgScale), 1);
      expect(normalizeLockBgOffset(defaults.lockBgOffsetX), 0);
      expect(normalizeLockBgDim(defaults.lockBgDim), closeTo(0.45, 1e-9));

      expect(normalizeAppBgBlur(-3), kAppBgBlurMin);
      expect(normalizeAppBgBlur(99), kAppBgBlurMax);
      expect(kAppBgBlurMax, 20);
      expect(normalizeAppBgDim(-1), kAppBgDimMin);
      expect(normalizeAppBgDim(99), kAppBgDimMax);
      expect(kAppBgDimMax, 0.8);
      expect(normalizeAppBgOverlay(-1), kAppBgOverlayMin);
      expect(normalizeAppBgOverlay(99), kAppBgOverlayMax);
      expect(kAppBgOverlayMax, 0.8);
      expect(normalizeLockBgScale(0.2), kLockBgScaleMin);
      expect(normalizeLockBgScale(8), kLockBgScaleMax);
      expect(kLockBgScaleMax, 2.5);
      expect(normalizeLockBgOffset(-8), kLockBgOffsetMin);
      expect(normalizeLockBgOffset(8), kLockBgOffsetMax);
      expect(kLockBgOffsetMin, -1);
      expect(kLockBgOffsetMax, 1);
      expect(normalizeLockBgDim(-1), kLockBgDimMin);
      expect(normalizeLockBgDim(8), kLockBgDimMax);
      expect(kLockBgDimMax, 0.9);
    });

    test('NaN 回退到各字段默认值', () {
      expect(normalizeAppBgBlur(double.nan), 0);
      expect(normalizeAppBgDim(double.nan), 0);
      expect(normalizeAppBgOverlay(double.nan), closeTo(0.2, 1e-9));
      expect(normalizeLockBgScale(double.nan), 1);
      expect(normalizeLockBgOffset(double.nan), 0);
      expect(normalizeLockBgDim(double.nan), closeTo(0.45, 1e-9));
    });

    test('滑杆数值文案', () {
      expect(backdropBlurLabel(7.5), '7.5');
      expect(backdropPercentLabel(0.2), '20%');
      expect(backdropPercentLabel(0.45), '45%');
      expect(backdropScaleLabel(1.5), '1.50×');
      expect(backdropOffsetLabel(-0.25), '-0.25');
    });
  });

  test('resetBackdropSettings 只重置背景字段，不影响其他设置', () {
    final AppSettings s = AppSettings()
      ..appBgPath = 'C:/tmp/app.png'
      ..appBgPreset = 'ocean'
      ..appBgBlur = 9
      ..appBgDim = 0.4
      ..appBgOverlay = 0.6
      ..lockBgPath = 'C:/tmp/lock.png'
      ..lockBgScale = 2
      ..lockBgOffsetX = 0.5
      ..lockBgOffsetY = -0.5
      ..lockBgDim = 0.8
      ..themeMode = 'dark'
      ..gridColumns = 4
      ..autoLockSeconds = 120;

    resetBackdropSettings(s);

    final AppSettings d = AppSettings();
    expect(s.appBgPath, isNull);
    expect(s.appBgPreset, 'classic');
    expect(s.appBgBlur, 0);
    expect(s.appBgDim, 0);
    expect(s.appBgOverlay, closeTo(0.2, 1e-9));
    expect(s.lockBgPath, isNull);
    expect(s.lockBgScale, 1);
    expect(s.lockBgOffsetX, 0);
    expect(s.lockBgOffsetY, 0);
    expect(s.lockBgDim, closeTo(d.lockBgDim, 1e-9));
    expect(s.lockBgDim, closeTo(0.45, 1e-9));

    expect(s.themeMode, 'dark');
    expect(s.gridColumns, 4);
    expect(s.autoLockSeconds, 120);
  });

  group('本地背景图片', () {
    test('backdropImageFileName 兼容 Windows 与 POSIX 分隔符', () {
      expect(
        backdropImageFileName(r'C:\Pics\lock screen.jpg'),
        'lock screen.jpg',
      );
      expect(
        backdropImageFileName('/storage/emulated/0/Pictures/app.png'),
        'app.png',
      );
      expect(backdropImageFileName('app.png'), 'app.png');
    });

    test('existingBackdropImagePath 仅返回存在的文件路径', () {
      final Directory dir = Directory.systemTemp.createTempSync(
        'cipher_shield_bg_',
      );
      addTearDown(() {
        if (dir.existsSync()) dir.deleteSync(recursive: true);
      });
      final String sep = Platform.pathSeparator;
      final File file = File('${dir.path}${sep}bg.png')
        ..writeAsBytesSync(<int>[0, 1, 2]);

      expect(existingBackdropImagePath(null), isNull);
      expect(existingBackdropImagePath(''), isNull);
      expect(existingBackdropImagePath('   '), isNull);
      expect(existingBackdropImagePath('${dir.path}${sep}missing.png'), isNull);
      expect(existingBackdropImagePath('  ${file.path}  '), file.path);
      expect(hasExistingBackdropImage(file.path), isTrue);
      expect(hasExistingBackdropImage('${file.path}.missing'), isFalse);
    });
  });

  test('lockBackdropTranslation：±1 对应半个视口，并做边界截断', () {
    expect(
      lockBackdropTranslation(offsetX: 0, offsetY: 0, width: 400, height: 800),
      Offset.zero,
    );
    expect(
      lockBackdropTranslation(
        offsetX: 0.5,
        offsetY: -0.5,
        width: 400,
        height: 800,
      ),
      const Offset(100, -200),
    );
    expect(
      lockBackdropTranslation(offsetX: 9, offsetY: -9, width: 400, height: 800),
      const Offset(200, -400),
    );
    expect(
      lockBackdropTranslation(
        offsetX: double.nan,
        offsetY: double.nan,
        width: 400,
        height: 800,
      ),
      Offset.zero,
    );
  });
}
