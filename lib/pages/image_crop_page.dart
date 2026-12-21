import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:image/image.dart' as img;
import 'package:path_provider/path_provider.dart';

import '../config/app_theme.dart';

/// 图片裁剪页。
///
/// 头像传 [circularPreview] = true，裁成正方形并用圆形遮罩预览；
/// 朋友圈传 [ratioOptions]，让用户在 1:1 / 4:3 / 16:9 / 原图之间切。
///
/// 用法：
/// ```dart
/// final path = await ImageCropPage.crop(context, sourcePath: file.path);
/// if (path == null) return; // 用户取消
/// ```
class ImageCropPage extends StatefulWidget {
  const ImageCropPage({
    super.key,
    required this.sourcePath,
    this.aspectRatio = 1.0,
    this.circularPreview = false,
    this.ratioOptions = const <double?>[],
  });

  /// 本机图片路径
  final String sourcePath;

  /// 默认裁剪比例（宽 / 高）
  final double aspectRatio;

  /// 圆形遮罩（头像用）
  final bool circularPreview;

  /// 可选比例，null 表示「原图，不裁剪」
  final List<double?> ratioOptions;

  static Future<String?> crop(
    BuildContext context, {
    required String sourcePath,
    double aspectRatio = 1.0,
    bool circularPreview = false,
    List<double?> ratioOptions = const <double?>[],
  }) {
    return Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) => ImageCropPage(
          sourcePath: sourcePath,
          aspectRatio: aspectRatio,
          circularPreview: circularPreview,
          ratioOptions: ratioOptions,
        ),
      ),
    );
  }

  @override
  State<ImageCropPage> createState() => _ImageCropPageState();
}

class _ImageCropPageState extends State<ImageCropPage> {
  static const Color _bg = Color(0xFF17161A);

  final GlobalKey _boundaryKey = GlobalKey();

  ui.Image? _image;
  String? _error;
  bool _loading = true;
  bool _exporting = false;

  late double _aspect = widget.aspectRatio;

  Size _viewport = Size.zero;
  double _baseScale = 1;
  double _zoom = 1;
  Offset _offset = Offset.zero;

  double _startZoom = 1;
  Offset _startOffset = Offset.zero;
  Offset _startFocal = Offset.zero;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final bytes = await File(widget.sourcePath).readAsBytes();
      final codec = await ui.instantiateImageCodec(bytes);
      final frame = await codec.getNextFrame();
      if (!mounted) return;
      setState(() {
        _image = frame.image;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = '图片读取失败，请重新选择';
        _loading = false;
      });
    }
  }

  /// 视口尺寸变化时重新按「铺满视口」摆放图片
  void _ensureFit(Size viewport) {
    final image = _image;
    if (image == null || viewport == _viewport) return;
    _viewport = viewport;
    final iw = image.width.toDouble();
    final ih = image.height.toDouble();
    _baseScale = math.max(viewport.width / iw, viewport.height / ih);
    _zoom = 1;
    _offset = Offset(
      (viewport.width - iw * _baseScale) / 2,
      (viewport.height - ih * _baseScale) / 2,
    );
  }

  void _onScaleStart(ScaleStartDetails details) {
    _startZoom = _zoom;
    _startOffset = _offset;
    _startFocal = details.localFocalPoint;
  }

  void _onScaleUpdate(ScaleUpdateDetails details) {
    final image = _image;
    if (image == null || _viewport.isEmpty) return;

    final iw = image.width.toDouble();
    final ih = image.height.toDouble();
    final newZoom = (_startZoom * details.scale).clamp(1.0, 6.0);
    final s = _baseScale * newZoom;

    // 让双指中心下的像素点保持不动
    final anchor = (_startFocal - _startOffset) / (_baseScale * _startZoom);
    var next = details.localFocalPoint - anchor * s;

    final w = iw * s;
    final h = ih * s;
    next = Offset(
      w <= _viewport.width
          ? (_viewport.width - w) / 2
          : next.dx.clamp(_viewport.width - w, 0.0).toDouble(),
      h <= _viewport.height
          ? (_viewport.height - h) / 2
          : next.dy.clamp(_viewport.height - h, 0.0).toDouble(),
    );

    setState(() {
      _zoom = newZoom;
      _offset = next;
    });
  }

  Future<void> _confirm() async {
    if (_image == null || _exporting) return;
    setState(() => _exporting = true);

    try {
      final boundary =
          _boundaryKey.currentContext?.findRenderObject()
              as RenderRepaintBoundary?;
      if (boundary == null) {
        if (mounted) Navigator.pop(context);
        return;
      }

      // 输出分辨率：约 1400px，最多 4 倍
      final pixelRatio = (_viewport.width <= 0)
          ? 3.0
          : (1400 / _viewport.width).clamp(1.0, 4.0).toDouble();

      final shot = await boundary.toImage(pixelRatio: pixelRatio);
      final data = await shot.toByteData(format: ui.ImageByteFormat.png);
      shot.dispose();

      if (data == null) {
        if (mounted) Navigator.pop(context);
        return;
      }

      final pngBytes = data.buffer.asUint8List();
      // PNG 照片体积太大，转成 JPEG 再上传
      final jpegBytes = await compute(_pngToJpeg, pngBytes);
      final bytes = jpegBytes ?? pngBytes;
      final isJpeg = bytes.length > 1 && bytes[0] == 0xFF && bytes[1] == 0xD8;
      final ext = isJpeg ? 'jpg' : 'png';

      final dir = await getTemporaryDirectory();
      final file = File(
        '${dir.path}/crop_${DateTime.now().millisecondsSinceEpoch}.$ext',
      );
      await file.writeAsBytes(bytes, flush: true);

      if (!mounted) return;
      Navigator.pop(context, file.path);
    } catch (_) {
      if (!mounted) return;
      setState(() => _exporting = false);
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('裁剪失败，请重试')));
    }
  }

  void _selectRatio(double? value) {
    if (value == null) {
      // 原图：不裁剪，直接把原路径返回
      Navigator.pop(context, widget.sourcePath);
      return;
    }
    setState(() {
      _aspect = value;
      // 让下一帧重新 fit
      _viewport = Size.zero;
    });
  }

  String _ratioLabel(double? ratio) {
    if (ratio == null) return '原图';
    if ((ratio - 1).abs() < 0.01) return '1:1';
    if ((ratio - 4 / 3).abs() < 0.01) return '4:3';
    if ((ratio - 16 / 9).abs() < 0.01) return '16:9';
    return '${ratio.toStringAsFixed(2)}:1';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _bg,
      appBar: AppBar(
        backgroundColor: _bg,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.close, color: Colors.white),
          onPressed: () => Navigator.pop(context),
        ),
        title: Text(
          widget.circularPreview ? '调整头像' : '裁剪图片',
          style: const TextStyle(color: Colors.white, fontSize: 17),
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: TextButton(
              onPressed: _exporting ? null : _confirm,
              style: TextButton.styleFrom(
                backgroundColor: AppColors.pinkDeep,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(AppRadius.pill),
                ),
                padding: const EdgeInsets.symmetric(
                  horizontal: 18,
                  vertical: 8,
                ),
              ),
              child: _exporting
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : const Text('完成', style: TextStyle(fontSize: 14)),
            ),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(child: _buildCropArea()),
            if (widget.ratioOptions.isNotEmpty) _buildRatioBar(),
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 6, 20, 18),
              child: Text(
                '双指缩放 · 拖动调整位置',
                style: TextStyle(color: Colors.white54, fontSize: 12),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCropArea() {
    if (_loading) {
      return const Center(
        child: CircularProgressIndicator(color: AppColors.pinkDeep),
      );
    }
    if (_error != null || _image == null) {
      return Center(
        child: Text(
          _error ?? '图片读取失败',
          style: const TextStyle(color: Colors.white70),
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        const padding = 24.0;
        final maxW = math.max(1.0, constraints.maxWidth - padding * 2);
        final maxH = math.max(1.0, constraints.maxHeight - padding * 2);
        var w = maxW;
        var h = w / _aspect;
        if (h > maxH) {
          h = maxH;
          w = h * _aspect;
        }
        final viewport = Size(w, h);
        _ensureFit(viewport);

        final image = _image!;
        final s = _baseScale * _zoom;
        final drawnW = image.width * s;
        final drawnH = image.height * s;

        return Center(
          child: SizedBox(
            width: viewport.width,
            height: viewport.height,
            child: Stack(
              fit: StackFit.expand,
              children: [
                GestureDetector(
                  onScaleStart: _onScaleStart,
                  onScaleUpdate: _onScaleUpdate,
                  child: RepaintBoundary(
                    key: _boundaryKey,
                    child: ClipRect(
                      child: Stack(
                        children: [
                          Positioned(
                            left: _offset.dx,
                            top: _offset.dy,
                            width: drawnW,
                            height: drawnH,
                            child: RawImage(
                              image: image,
                              fit: BoxFit.fill,
                              filterQuality: FilterQuality.high,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                IgnorePointer(
                  child: CustomPaint(
                    painter: _CropOverlayPainter(
                      circular: widget.circularPreview,
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildRatioBar() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
      child: Wrap(
        alignment: WrapAlignment.center,
        spacing: 10,
        runSpacing: 8,
        children: widget.ratioOptions.map((ratio) {
          final selected = ratio != null && (ratio - _aspect).abs() < 0.01;
          return GestureDetector(
            onTap: () => _selectRatio(ratio),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 7),
              decoration: BoxDecoration(
                color: selected
                    ? AppColors.pinkDeep
                    : Colors.white.withOpacity(0.12),
                borderRadius: BorderRadius.circular(AppRadius.pill),
              ),
              child: Text(
                _ratioLabel(ratio),
                style: TextStyle(
                  color: selected ? Colors.white : Colors.white70,
                  fontSize: 13,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                ),
              ),
            ),
          );
        }).toList(),
      ),
    );
  }
}

/// PNG 截图转 JPEG（在 isolate 里跑，避免卡 UI）
Uint8List? _pngToJpeg(Uint8List pngBytes) {
  try {
    final decoded = img.decodeImage(pngBytes);
    if (decoded == null) return null;
    return Uint8List.fromList(img.encodeJpg(decoded, quality: 88));
  } catch (_) {
    return null;
  }
}

/// 裁剪框装饰（网格 / 圆形遮罩），故意画在 RepaintBoundary 外面，不会被导出
class _CropOverlayPainter extends CustomPainter {
  const _CropOverlayPainter({required this.circular});

  final bool circular;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2
      ..color = Colors.white.withOpacity(0.85);

    if (circular) {
      final radius = math.min(size.width, size.height) / 2;
      final center = rect.center;
      final dim = Paint()..color = Colors.black.withOpacity(0.45);
      final cutout = Path()
        ..addRect(rect)
        ..addOval(Rect.fromCircle(center: center, radius: radius))
        ..fillType = PathFillType.evenOdd;
      canvas.drawPath(cutout, dim);
      canvas.drawCircle(
        center,
        radius,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..color = Colors.white,
      );
      return;
    }

    // 三分构图线
    final grid = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.8
      ..color = Colors.white.withOpacity(0.28);
    for (var i = 1; i <= 2; i++) {
      final dx = size.width * i / 3;
      final dy = size.height * i / 3;
      canvas.drawLine(Offset(dx, 0), Offset(dx, size.height), grid);
      canvas.drawLine(Offset(0, dy), Offset(size.width, dy), grid);
    }
    canvas.drawRect(rect.deflate(0.6), stroke);
  }

  @override
  bool shouldRepaint(covariant _CropOverlayPainter oldDelegate) =>
      oldDelegate.circular != circular;
}
