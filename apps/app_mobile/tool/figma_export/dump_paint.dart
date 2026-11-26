part of 'dump.dart';

/// Whatever a widget draws in code: an input field's fill and border are
/// read as a shape, anything else is kept as a bitmap of its own.
extension _PaintDump on ScreenDumper {
  List<Node> _custom(CustomPainter? painter, Rect rect, String? name) {
    if (painter == null) return const [];
    final type = painter.runtimeType.toString();
    if (type == '_ShapeBorderPainter') return const [];
    Node box(String n) => {
      'n': n,
      'x': _r(rect.left),
      'y': _r(rect.top),
      'w': _r(rect.width),
      'h': _r(rect.height),
    };
    if (type == '_InputBorderPainter') {
      try {
        final p = painter as dynamic;
        final fill = p.fillColor as Color;
        final border = p.border.evaluate(
          p.borderAnimation as Animation<double>,
        ) as InputBorder?;
        final node = {...box('Input field'), 't': 'rect'};
        if (fill.a > 0) node['fill'] = _hex(fill);
        final side = border?.borderSide;
        final drawn =
            side != null && side.style != BorderStyle.none && side.width > 0;
        if (border is OutlineInputBorder) {
          node['r'] = _radii(border.borderRadius);
          if (drawn) {
            node['stroke'] = {'c': _hex(side.color), 'w': _r(side.width)};
          }
        } else if (border is UnderlineInputBorder) {
          node['r'] = _radii(border.borderRadius);
          if (drawn) {
            node['stroke'] = {
              'c': _hex(side.color),
              'w': _r(side.width),
              'sides': [0, 0, _r(side.width), 0],
            };
          }
        }
        if (node['fill'] == null && node['stroke'] == null) return const [];
        return [node];
      } catch (e) {
        _log.warning('input border kept as a bitmap', error: e);
      }
    }
    // Anything else is drawn by code: keep it as a bitmap of its own.
    final scale = math.min(3.0, 4096 / math.max(rect.width, rect.height));
    final w = (rect.width * scale).ceil();
    final h = (rect.height * scale).ceil();
    if (w < 2 || h < 2) return const [];
    try {
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder)..scale(scale);
      painter.paint(canvas, rect.size);
      final picture = recorder.endRecording();
      final node = {
        ...box('${name ?? 'Drawing'} (${type.replaceAll('_', '')})'),
        't': 'image',
      };
      node['img'] = _queueImage(picture: picture, w: w, h: h, node: node);
      return [node];
    } catch (e) {
      _log.warning('painter skipped: $type', error: e);
      return const [];
    }
  }

  String _queueImage({
    ui.Picture? picture,
    ui.Image? image,
    int? w,
    int? h,
    Node? node,
  }) {
    _images++;
    final file = '${id}_img$_images.png';
    _pending.add(
      _Pending(
        node ?? <String, Object?>{},
        file,
        picture: picture,
        image: image,
        w: w,
        h: h,
      ),
    );
    return file;
  }
}
