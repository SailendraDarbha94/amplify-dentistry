import 'package:flutter/material.dart';
import 'package:qr/qr.dart';

/// A QR code of [data] drawn for another phone's camera: always black on
/// white, whatever the theme, with the four-module quiet zone the standard
/// asks for inside its [size], and every module the same whole number of
/// device pixels so the edges stay sharp. Error correction is level M, as
/// on the printed documents.
class QrCodeView extends StatelessWidget {
  /// Creates the view.
  const QrCodeView({
    super.key,
    required this.data,
    this.size = 216,
    this.semanticLabel,
  });

  /// The text the code carries.
  final String data;

  /// Side of the white square, quiet zone included.
  final double size;

  /// Read out in place of the picture.
  final String? semanticLabel;

  /// White modules kept clear on each side of the code.
  static const int quietModules = 4;

  /// The code's modules for [data].
  static QrImage imageFor(String data) => QrImage(
    QrCode.fromData(data: data, errorCorrectLevel: QrErrorCorrectLevel.M),
  );

  @override
  Widget build(BuildContext context) => Semantics(
    image: true,
    label: semanticLabel,
    child: SizedBox.square(
      dimension: size,
      child: CustomPaint(
        painter: _QrPainter(
          data: data,
          image: imageFor(data),
          devicePixelRatio: MediaQuery.devicePixelRatioOf(context),
        ),
      ),
    ),
  );
}

class _QrPainter extends CustomPainter {
  const _QrPainter({
    required this.data,
    required this.image,
    required this.devicePixelRatio,
  });

  final String data;
  final QrImage image;
  final double devicePixelRatio;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = Colors.white);
    final count = image.moduleCount;
    final across = count + 2 * QrCodeView.quietModules;
    // Whole device pixels per module; what is left over widens the margin.
    final pixels = (size.shortestSide * devicePixelRatio / across)
        .floorToDouble();
    final module = pixels < 1
        ? size.shortestSide / across
        : pixels / devicePixelRatio;
    final left = (size.width - count * module) / 2;
    final top = (size.height - count * module) / 2;
    final dark = Paint()
      ..color = Colors.black
      ..isAntiAlias = false;
    for (var row = 0; row < count; row++) {
      var col = 0;
      while (col < count) {
        if (!image.isDark(row, col)) {
          col++;
          continue;
        }
        final start = col;
        while (col < count && image.isDark(row, col)) {
          col++;
        }
        canvas.drawRect(
          Rect.fromLTRB(
            left + start * module,
            top + row * module,
            left + col * module,
            top + (row + 1) * module,
          ),
          dark,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_QrPainter old) =>
      old.data != data || old.devicePixelRatio != devicePixelRatio;
}
