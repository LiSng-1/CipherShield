import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

/// 安全覆写删除结果。
class SecureEraseResult {
  const SecureEraseResult({
    this.files = 0,
    this.bytes = 0,
    this.passes = 0,
    this.failures = const <String>[],
  });

  final int files;
  final int bytes;
  final int passes;
  final List<String> failures;

  bool get ok => failures.isEmpty;
}

/// 安全覆写删除（best-effort）。
///
/// Android 闪存经过 FTL/磨损均衡，文件系统层覆写**不能保证**物理块原地擦除；
/// 这里做的是应用层能做到的最大努力：
/// 1. 对文件做 `随机 → 零 → 随机` 三遍覆写（可配置），每遍 flush；
/// 2. truncate(0) 并删除；对象/缩略图本身是密文，再叠加"先毁密钥材料"后
///    即使残留少量旧块也无法解密（见 account_deletion.dart）。
///
/// 对超大视频文件进行多遍覆写会明显耗时；回收站手动删除会等待该过程，
/// 自动到期清理在后台/解锁阶段执行。需要快速删除时可调用 [overwriteOnly] 仅覆写。
class SecureErase {
  SecureErase._();

  static const int defaultPasses = 3;
  static const int defaultChunkBytes = 256 * 1024;

  /// 把 [file] 覆写 [passes] 遍后截断并删除；返回实际覆盖字节数/失败列表。
  static Future<SecureEraseResult> eraseFile(
    File file, {
    int passes = defaultPasses,
    int chunkBytes = defaultChunkBytes,
    Random? random,
    void Function(int pass, int passCount)? onPass,
  }) async {
    if (passes < 1) passes = 1;
    if (chunkBytes < 4096) chunkBytes = 4096;
    if (!await file.exists()) {
      return SecureEraseResult(passes: passes);
    }
    final int length;
    try {
      length = await file.length();
    } catch (e) {
      return SecureEraseResult(passes: passes, failures: <String>['$file: $e']);
    }
    final List<String> failures = <String>[];
    final Random rng = random ?? Random.secure();
    RandomAccessFile? raf;
    try {
      raf = await file.open(mode: FileMode.append);
      for (int p = 0; p < passes; p++) {
        final bool isZero = p == 1 && passes >= 2;
        final Uint8List block = isZero
            ? Uint8List(chunkBytes)
            : _randomBlock(chunkBytes, rng);
        await raf.setPosition(0);
        int remaining = length;
        while (remaining > 0) {
          final int n = remaining < chunkBytes ? remaining : chunkBytes;
          await raf.writeFrom(block, 0, n);
          remaining -= n;
        }
        await raf.flush();
        onPass?.call(p + 1, passes);
      }
      await raf.truncate(0);
      await raf.flush();
      await raf.close();
      raf = null;
      await file.delete();
      return SecureEraseResult(
        files: 1,
        bytes: length * passes,
        passes: passes,
      );
    } catch (e) {
      failures.add('$file: $e');
      try {
        await raf?.close();
      } catch (_) {}
      try {
        // 覆写失败也尽量删除，避免完整旧文件继续留在原位。
        if (await file.exists()) await file.delete();
      } catch (_) {}
      return SecureEraseResult(passes: passes, failures: failures);
    }
  }

  /// 只覆写指定区域（不删除文件）：用于先毁掉备份 CBBX 内嵌的 vault.meta/index 等
  /// 密钥材料区域，保证即使后续全量覆写被中断，备份也无法再解出 VMK。
  static Future<bool> overwriteRange(
    File file,
    int offset,
    int length, {
    Random? random,
  }) async {
    if (length <= 0) return true;
    final Random rng = random ?? Random.secure();
    RandomAccessFile? raf;
    try {
      raf = await file.open(mode: FileMode.append);
      await raf.setPosition(offset);
      int remaining = length;
      const int chunk = 64 * 1024;
      while (remaining > 0) {
        final int n = remaining < chunk ? remaining : chunk;
        await raf.writeFrom(_randomBlock(n, rng));
        remaining -= n;
      }
      await raf.flush();
      await raf.close();
      return true;
    } catch (_) {
      try {
        await raf?.close();
      } catch (_) {}
      return false;
    }
  }

  /// 覆写整文件但不删除（供仅需破坏内容的场景/测试）。
  static Future<SecureEraseResult> overwriteOnly(
    File file, {
    int passes = defaultPasses,
    int chunkBytes = defaultChunkBytes,
    Random? random,
    void Function(int pass, int passCount)? onPass,
  }) async {
    if (passes < 1) passes = 1;
    if (chunkBytes < 4096) chunkBytes = 4096;
    if (!await file.exists()) return SecureEraseResult(passes: passes);
    final int length = await file.length();
    final Random rng = random ?? Random.secure();
    RandomAccessFile? raf;
    try {
      raf = await file.open(mode: FileMode.append);
      for (int p = 0; p < passes; p++) {
        final bool isZero = p == 1 && passes >= 2;
        final Uint8List block = isZero
            ? Uint8List(chunkBytes)
            : _randomBlock(chunkBytes, rng);
        await raf.setPosition(0);
        int remaining = length;
        while (remaining > 0) {
          final int n = remaining < chunkBytes ? remaining : chunkBytes;
          await raf.writeFrom(block, 0, n);
          remaining -= n;
        }
        await raf.flush();
        onPass?.call(p + 1, passes);
      }
      await raf.close();
      return SecureEraseResult(
        files: 1,
        bytes: length * passes,
        passes: passes,
      );
    } catch (e) {
      try {
        await raf?.close();
      } catch (_) {}
      return SecureEraseResult(passes: passes, failures: <String>['$file: $e']);
    }
  }

  static Uint8List _randomBlock(int n, Random rng) {
    final Uint8List out = Uint8List(n);
    // 一次填充 32 位随机数，避免逐字节调用 Random.secure().nextInt(256) 的开销。
    final ByteData view = ByteData.sublistView(out);
    int i = 0;
    for (; i + 4 <= n; i += 4) {
      view.setUint32(i, rng.nextInt(0x100000000), Endian.little);
    }
    for (; i < n; i++) {
      out[i] = rng.nextInt(256);
    }
    return out;
  }
}
