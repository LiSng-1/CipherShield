import 'package:cipher_shield/data/mem_usage.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('MemUsage /proc 解析', () {
    test('smaps_rollup 解析 PSS、私有、共享；status 兜底 VmRSS/VmHWM', () {
      const String smaps = '''
Rss:               200000 kB
Pss:               120000 kB
Shared_Clean:       30000 kB
Shared_Dirty:       20000 kB
Private_Clean:      40000 kB
Private_Dirty:      30000 kB
''';
      const String status = '''
VmRSS:             210000 kB
VmHWM:             250000 kB
''';
      final MemUsage m = MemUsage.parseProc(
        smaps: smaps,
        status: status,
        processRss: 0,
        processMaxRss: 0,
        imageCacheBytes: 1234,
        imageCacheCount: 3,
        thumbCacheBytes: 4321,
      );
      expect(m.rssBytes, 210000 * 1024);
      expect(m.peakBytes, 250000 * 1024);
      expect(m.pssBytes, 120000 * 1024);
      expect(m.privateBytes, (40000 + 30000) * 1024);
      expect(m.sharedBytes, (30000 + 20000) * 1024);
      expect(m.hasBreakdown, isTrue);
      expect(m.imageCacheBytes, 1234);
      expect(m.imageCacheCount, 3);
      expect(m.thumbCacheBytes, 4321);
    });

    test('smaps 不可读时只保留 RSS 总量，不估算拆分', () {
      final MemUsage m = MemUsage.parseProc(
        status: 'VmRSS: 100000 kB\nVmHWM: 80000 kB\n',
        processRss: 50 * 1024 * 1024,
        processMaxRss: 0,
      );
      expect(m.rssBytes, 50 * 1024 * 1024);
      expect(m.peakBytes, 80000 * 1024); // VmHWM（80MB）> 当前 50MB，取更高者
      expect(m.hasBreakdown, isFalse);
      expect(m.privateBytes, isNull);
      expect(m.sharedBytes, isNull);
      expect(m.pssBytes, isNull);
      expect(m.peakHeadroomBytes, m.peakBytes - m.rssBytes);
    });

    test('RSS 为 0 时用 /proc/self/status VmRSS 兜底；峰值不高于当前时归零余量', () {
      final MemUsage m = MemUsage.parseProc(
        status: 'VmRSS: 2048 kB\nVmHWM: 1024 kB\n',
        processRss: 0,
        processMaxRss: 0,
      );
      expect(m.rssBytes, 2048 * 1024);
      expect(m.peakBytes, 2048 * 1024);
      expect(m.peakHeadroomBytes, 0);
    });
  });

  test('字节格式化与拆分单位', () {
    expect(splitMemBytes(0), (value: '0', unit: 'B'));
    expect(splitMemBytes(512), (value: '512', unit: 'B'));
    expect(splitMemBytes(3 * 1024), (value: '3', unit: 'KB'));
    expect(splitMemBytes(50 * 1024 * 1024), (value: '50.0', unit: 'MB'));
    expect(splitMemBytes(412 * 1024 * 1024), (value: '412', unit: 'MB'));
    expect(splitMemBytes(2 * 1024 * 1024 * 1024), (value: '2.00', unit: 'GB'));
    expect(formatMemBytes(412 * 1024 * 1024), '412 MB');
  });
}
