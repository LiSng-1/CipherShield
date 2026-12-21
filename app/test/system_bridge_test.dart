import 'package:cipher_shield/bridge/system_bridge.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('SharedItem.fromMap', () {
    test('完整 Map 保留全部字段', () {
      final SharedItem item = SharedItem.fromMap(<Object?, Object?>{
        'uri': 'content://com.example.provider/docs/42',
        'name': '合同.pdf',
        'mime': 'application/pdf',
        'size': 2048,
      });
      expect(item.uri, 'content://com.example.provider/docs/42');
      expect(item.name, '合同.pdf');
      expect(item.mime, 'application/pdf');
      expect(item.size, 2048);
    });

    test('缺失字段用空串/0 兜底，不抛异常', () {
      final SharedItem item = SharedItem.fromMap(<Object?, Object?>{});
      expect(item.uri, '');
      expect(item.name, '');
      expect(item.mime, '');
      expect(item.size, 0);
    });

    test('类型错误一律兜底：非 String 文本字段变空串、非数字 size 变 0', () {
      final SharedItem item = SharedItem.fromMap(<Object?, Object?>{
        'uri': 42,
        'name': <String>['x'],
        'mime': true,
        'size': '2048',
      });
      expect(item.uri, '');
      expect(item.name, '');
      expect(item.mime, '');
      expect(item.size, 0);
    });

    test('size 接受数字并归零负数/非有限值；小数取整', () {
      expect(
        SharedItem.fromMap(<Object?, Object?>{'uri': 'content://a', 'size': -1})
            .size,
        0,
      );
      expect(
        SharedItem.fromMap(<Object?, Object?>{
          'uri': 'content://a',
          'size': 12.9,
        }).size,
        12,
      );
      expect(
        SharedItem.fromMap(<Object?, Object?>{
          'uri': 'content://a',
          'size': double.nan,
        }).size,
        0,
      );
      expect(
        SharedItem.fromMap(<Object?, Object?>{
          'uri': 'content://a',
          'size': double.infinity,
        }).size,
        0,
      );
      expect(
        SharedItem.fromMap(<Object?, Object?>{
          'uri': 'content://a',
          'size': -0.5,
        }).size,
        0,
      );
    });

    test('非 Map 输入返回空项，不抛异常', () {
      for (final Object? raw in <Object?>[null, 'x', 1, <Object?>[]]) {
        final SharedItem item = SharedItem.fromMap(raw);
        expect(item.uri, isEmpty);
        expect(item.name, isEmpty);
        expect(item.mime, isEmpty);
        expect(item.size, 0);
      }
    });
  });

  group('normalizeSystemPending', () {
    test('非 Map 输入：lockRequested=false、sharedUris 为空且 isEmpty', () {
      for (final Object? raw in <Object?>[null, 'x', 1, <Object?>[]]) {
        final SystemPending pending = normalizeSystemPending(raw);
        expect(pending.lockRequested, isFalse);
        expect(pending.sharedUris, isEmpty);
        expect(pending.isEmpty, isTrue);
      }
    });

    test('保留 lockRequested=true 与合法的 sharedUris（含标准编解码的 Object? 键 Map）', () {
      final SystemPending pending = normalizeSystemPending(<Object?, Object?>{
        'lockRequested': true,
        'sharedUris': <Object?>[
          <Object?, Object?>{
            'uri': 'content://media/1',
            'name': 'a.jpg',
            'mime': 'image/jpeg',
            'size': 100,
          },
          <Object?, Object?>{
            'uri': 'content://media/2',
            'name': 'b.mp4',
            'mime': 'video/mp4',
            'size': 200,
          },
        ],
      });
      expect(pending.lockRequested, isTrue);
      expect(pending.isEmpty, isFalse);
      expect(pending.sharedUris, hasLength(2));
      expect(pending.sharedUris[0].uri, 'content://media/1');
      expect(pending.sharedUris[0].name, 'a.jpg');
      expect(pending.sharedUris[0].mime, 'image/jpeg');
      expect(pending.sharedUris[0].size, 100);
      expect(pending.sharedUris[1].uri, 'content://media/2');
      expect(pending.sharedUris[1].size, 200);
    });

    test('只有严格 true 才算锁屏请求；"true"/1/缺项均为 false', () {
      for (final Object? value in <Object?>['true', 1, false, null]) {
        final SystemPending pending = normalizeSystemPending(<Object?, Object?>{
          'lockRequested': value,
        });
        expect(pending.lockRequested, isFalse);
        expect(pending.isEmpty, isTrue);
      }
      final SystemPending missing = normalizeSystemPending(<Object?, Object?>{
        'sharedUris': <Object?>[],
      });
      expect(missing.lockRequested, isFalse);
    });

    test('sharedUris 非 List 归空；列表里的非 Map / 空 uri 项被跳过', () {
      for (final Object? bad in <Object?>[
        null,
        'x',
        1,
        <String, Object?>{'0': 'x'},
      ]) {
        final SystemPending pending = normalizeSystemPending(<Object?, Object?>{
          'lockRequested': true,
          'sharedUris': bad,
        });
        expect(pending.lockRequested, isTrue);
        expect(pending.sharedUris, isEmpty);
      }
      final SystemPending pending = normalizeSystemPending(<Object?, Object?>{
        'sharedUris': <Object?>[
          null,
          'content://str',
          7,
          <Object?>[],
          <Object?, Object?>{'name': '无 uri'},
          <Object?, Object?>{'uri': 123, 'name': 'uri 类型错'},
          <Object?, Object?>{
            'uri': 'content://ok',
            'name': 99,
            'mime': null,
            'size': 'x',
          },
        ],
      });
      expect(pending.sharedUris, hasLength(1));
      final SharedItem item = pending.sharedUris.single;
      expect(item.uri, 'content://ok');
      expect(item.name, isEmpty);
      expect(item.mime, isEmpty);
      expect(item.size, 0);
    });

    test('字段缺失时共享项仍有兜底值；sharedUris 缺失/类型错时为空列表', () {
      final SystemPending pending = normalizeSystemPending(<Object?, Object?>{
        'lockRequested': true,
        'sharedUris': <Object?>[
          <Object?, Object?>{'uri': 'content://only-uri'},
        ],
      });
      expect(pending.lockRequested, isTrue);
      expect(pending.sharedUris, hasLength(1));
      expect(pending.sharedUris.single.uri, 'content://only-uri');
      expect(pending.sharedUris.single.name, isEmpty);
      expect(pending.sharedUris.single.mime, isEmpty);
      expect(pending.sharedUris.single.size, 0);

      final SystemPending noList = normalizeSystemPending(<Object?, Object?>{
        'lockRequested': false,
      });
      expect(noList.sharedUris, isEmpty);
      expect(noList.isEmpty, isTrue);
    });

    test('结果等价于 SystemPending.fromMap；返回列表不可变', () {
      final Map<Object?, Object?> raw = <Object?, Object?>{
        'lockRequested': true,
        'sharedUris': <Object?>[
          <Object?, Object?>{
            'uri': 'content://a',
            'name': 'a',
            'mime': 'x/y',
            'size': 1,
          },
        ],
      };
      final SystemPending a = normalizeSystemPending(raw);
      final SystemPending b = SystemPending.fromMap(raw);
      expect(a.lockRequested, b.lockRequested);
      expect(a.sharedUris.length, b.sharedUris.length);
      expect(a.sharedUris.single.uri, b.sharedUris.single.uri);
      expect(a.isEmpty, isFalse);
      expect(
        () => a.sharedUris.add(a.sharedUris.single),
        throwsUnsupportedError,
      );
      expect(const SystemPending().isEmpty, isTrue);
      expect(SystemPending.empty.isEmpty, isTrue);
    });
  });

  group('SystemBridge.takePending', () {
    test('空通道（无原生实现）静默返回空事件，不抛异常', () async {
      final SystemPending pending = await SystemBridge.instance.takePending();
      expect(pending.lockRequested, isFalse);
      expect(pending.sharedUris, isEmpty);
      expect(pending.isEmpty, isTrue);
    });
  });
}
