import 'dart:typed_data';

import 'package:cipher_shield/ui/widgets/pdf_pane.dart';
import 'package:flutter_test/flutter_test.dart';

/// PDF 识别纯逻辑测试（不触碰 pdfrx 渲染面）。
/// 注意：pdf_pane.dart 顶层 import pdfrx，需主代理 flutter pub get 后方可运行。
void main() {
  test('isPdfFileName: case-insensitive .pdf only', () {
    expect(isPdfFileName('合同.pdf'), isTrue);
    expect(isPdfFileName('Report.PDF'), isTrue);
    expect(isPdfFileName('v2.Pdf'), isTrue);
    expect(isPdfFileName('a.pdf.txt'), isFalse);
    expect(isPdfFileName('pdf'), isFalse);
    expect(isPdfFileName('report.xps'), isFalse);
    expect(isPdfFileName(''), isFalse);
  });

  test('isPdfBytes: %PDF- magic number', () {
    Uint8List withPrefix(String s) =>
        Uint8List.fromList(<int>[...s.codeUnits, 0x00, 0x0A]);
    expect(isPdfBytes(withPrefix('%PDF-1.7')), isTrue);
    expect(isPdfBytes(withPrefix('%PDF-1.4')), isTrue);
    expect(isPdfBytes(Uint8List.fromList('%PDF'.codeUnits)), isFalse); // 缺 '-'
    expect(isPdfBytes(Uint8List(0)), isFalse); // 空
    expect(isPdfBytes(Uint8List.fromList('plain text'.codeUnits)), isFalse);
    expect(
      isPdfBytes(Uint8List.fromList(<int>[0x89, 0x50, 0x4E, 0x47, 0x0D])),
      isFalse,
    ); // PNG
  });
}
