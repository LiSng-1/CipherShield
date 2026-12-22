import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart';

import '../../l10n/l10n.dart';
import '../theme/ds_tokens.dart';

/// PDF 内置渲染适配层：pdfrx 的全部调用面收拢在本文件。
/// 依赖或 API 有出入时只需修正这里，不影响调用方。
///
/// 依赖依据：pdfrx 3.7.0（pub.dev，environment: Dart ^3.14.0 / Flutter >=3.50.0，
/// 与本工程 Dart 3.14.2 / Flutter 3.50.2 对齐）。核实过的 API：
/// - `PdfViewer.data(Uint8List data, {required String sourceName,
///     PdfPasswordProvider? passwordProvider, bool useProgressiveLoading,
///     int? maxSizeToCacheOnMemory, PdfViewerController? controller,
///     PdfViewerParams params, int initialPageNumber})` —— 内存数据源，
///   解密明文不落盘（Q3 决策：内置渲染以保 FLAG_SECURE）；
/// - `PdfViewerController`：`isReady` / `pageNumber` / `pageCount`，
///   实现 `Listenable`，页码角标用 ListenableBuilder 订阅；
/// - 多页连续滚动 + 捏合缩放是 PdfViewer 默认行为（不设 PdfPaging 即连续布局）。
///
/// 来源：https://pub.dev/documentation/pdfrx/latest/pdfrx/PdfViewer-class.html
///      https://pub.dev/documentation/pdfrx/latest/pdfrx/PdfViewerController-class.html
bool isPdfFileName(String name) => name.toLowerCase().endsWith('.pdf');

/// `%PDF-` 魔数识别（防止扩展名缺失/伪装的小体积 PDF 被当作文本预览）。
bool isPdfBytes(Uint8List bytes) {
  if (bytes.length < 5) return false;
  return bytes[0] == 0x25 && // %
      bytes[1] == 0x50 && // P
      bytes[2] == 0x44 && // D
      bytes[3] == 0x46 && // F
      bytes[4] == 0x2D; // -
}

/// PDF 内置渲染面板：多页滚动 + 捏合缩放 + 页码/页数角标（ds 浅色风格）。
class PdfPane extends StatefulWidget {
  const PdfPane({super.key, required this.data, required this.sourceName});

  /// 已解密的 PDF 原文，仅驻内存，不写明文临时文件。
  final Uint8List data;

  /// 供渲染器标识来源（如文件名），仅用于展示/调试。
  final String sourceName;

  @override
  State<PdfPane> createState() => _PdfPaneState();
}

class _PdfPaneState extends State<PdfPane> {
  /// 不确定面收拢点：pdfrx API 变动只改本文件。
  final PdfViewerController _controller = PdfViewerController();

  @override
  Widget build(BuildContext context) {
    if (widget.data.isEmpty) {
      return Center(
        child: Text(
          l10n(context).viewer_pdf_empty,
          style: TextStyle(fontSize: 14, color: DsColors.textSecondary),
        ),
      );
    }
    return ColoredBox(
      color: DsColors.surfaceAlt,
      child: Stack(
        children: [
          Positioned.fill(
            child: PdfViewer.data(
              widget.data,
              sourceName: widget.sourceName,
              controller: _controller,
              // 解密明文只驻内存：显式按当前大小放宽内存缓存上限，
              // 避免渲染器把数据回写磁盘缓存。
              maxSizeToCacheOnMemory: widget.data.length,
            ),
          ),
          Positioned(
            left: 0,
            right: 0,
            bottom: DsSpace.lg,
            child: Center(child: _PageIndicator(controller: _controller)),
          ),
        ],
      ),
    );
  }
}

/// 页码角标：`第 n / N 页`，未就绪时隐藏。
class _PageIndicator extends StatelessWidget {
  const _PageIndicator({required this.controller});

  final PdfViewerController controller;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (BuildContext context, Widget? _) {
        if (!controller.isReady) return const SizedBox.shrink();
        final int total = controller.pageCount;
        final int? page = controller.pageNumber;
        return Container(
          padding: const EdgeInsets.symmetric(
            horizontal: DsSpace.md,
            vertical: DsSpace.xs + 2,
          ),
          decoration: BoxDecoration(
            color: DsColors.surface,
            borderRadius: BorderRadius.circular(DsRadius.pill),
            border: Border.all(color: DsColors.outline),
            boxShadow: const [
              BoxShadow(
                color: Color(0x14000000),
                blurRadius: 12,
                offset: Offset(0, 4),
              ),
            ],
          ),
          child: Text(
            page == null
                ? l10n(context).viewer_pdf_total_pages(total)
                : l10n(context).viewer_pdf_page_indicator(page, total),
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
              color: DsColors.text,
            ),
          ),
        );
      },
    );
  }
}
