part of 'dump.dart';

/// Fills, borders, corner radii and shadows of the boxes Flutter paints.
extension _ShapeDump on ScreenDumper {
  List<double> _radii(BorderRadius r) => [
    _r(r.topLeft.x),
    _r(r.topRight.x),
    _r(r.bottomRight.x),
    _r(r.bottomLeft.x),
  ];

  Map<String, Object?> _shape(ShapeBorder shape, Rect rect) {
    final out = <String, Object?>{};
    BorderSide? side;
    if (shape is RoundedRectangleBorder) {
      out['r'] = _radii(shape.borderRadius.resolve(TextDirection.ltr));
      side = shape.side;
    } else if (shape is StadiumBorder) {
      final r = _r(rect.shortestSide / 2);
      out['r'] = [r, r, r, r];
      side = shape.side;
    } else if (shape is CircleBorder) {
      out['ellipse'] = true;
      side = shape.side;
    } else if (shape is ContinuousRectangleBorder) {
      out['r'] = _radii(shape.borderRadius.resolve(TextDirection.ltr) / 2);
      side = shape.side;
    } else if (shape is BeveledRectangleBorder) {
      out['r'] = _radii(shape.borderRadius.resolve(TextDirection.ltr));
      side = shape.side;
    } else if (shape is Border) {
      _border(shape, out);
    } else if (shape is OutlinedBorder) {
      side = shape.side;
      try {
        final br = (shape as dynamic).borderRadius as BorderRadiusGeometry;
        out['r'] = _radii(br.resolve(TextDirection.ltr));
      } catch (_) {}
    }
    if (side != null && side.style != BorderStyle.none && side.width > 0) {
      out['stroke'] = {'c': _hex(side.color), 'w': _r(side.width)};
    }
    return out;
  }

  void _border(BoxBorder border, Map<String, Object?> out) {
    if (border is! Border) return;
    final sides = [border.top, border.right, border.bottom, border.left];
    final drawn = sides.where(
      (s) => s.style != BorderStyle.none && s.width > 0 && s.color.a > 0,
    );
    if (drawn.isEmpty) return;
    out['stroke'] = {
      'c': _hex(drawn.first.color),
      'w': _r(drawn.first.width),
      if (drawn.length < 4 || !border.isUniform)
        'sides': [
          for (final s in sides)
            s.style == BorderStyle.none || s.color.a == 0 ? 0 : _r(s.width),
        ],
    };
  }

  Map<String, Object?>? _decoration(Decoration d, Rect rect) {
    final out = <String, Object?>{};
    if (d is BoxDecoration) {
      final color = d.color ?? d.gradient?.colors.first;
      if (color != null && color.a > 0) out['fill'] = _hex(color);
      if (d.gradient != null && d.gradient!.colors.length > 1) {
        out['grad'] = [for (final c in d.gradient!.colors) _hex(c)];
      }
      if (d.shape == BoxShape.circle) out['ellipse'] = true;
      final br = d.borderRadius?.resolve(TextDirection.ltr);
      if (br != null && br != BorderRadius.zero) out['r'] = _radii(br);
      if (d.border != null) _border(d.border!, out);
      final shadows = d.boxShadow;
      if (shadows != null && shadows.isNotEmpty) {
        final s = shadows.first;
        out['shadow'] = {
          'c': _hex(s.color),
          'x': s.offset.dx,
          'y': s.offset.dy,
          'blur': s.blurRadius,
          'spread': s.spreadRadius,
        };
      }
    } else if (d is ShapeDecoration) {
      final color = d.color ?? d.gradient?.colors.first;
      if (color != null && color.a > 0) out['fill'] = _hex(color);
      out.addAll(_shape(d.shape, rect));
    }
    if (out['fill'] == null && out['stroke'] == null && out['shadow'] == null) {
      return null;
    }
    return out;
  }

  Map<String, Object?>? _visual(RenderObject ro, Rect rect) {
    if (ro is RenderDecoratedBox) return _decoration(ro.decoration, rect);
    if (ro is RenderPhysicalModel) {
      final out = <String, Object?>{};
      if (ro.color.a > 0) out['fill'] = _hex(ro.color);
      if (ro.shape == BoxShape.circle) out['ellipse'] = true;
      final br = ro.borderRadius;
      if (br != null && br != BorderRadius.zero) out['r'] = _radii(br);
      if (ro.elevation > 0) out['elev'] = ro.elevation;
      return out['fill'] == null && out['elev'] == null ? null : out;
    }
    if (ro is RenderPhysicalShape) {
      final out = <String, Object?>{};
      if (ro.color.a > 0) out['fill'] = _hex(ro.color);
      final clipper = ro.clipper;
      if (clipper is ShapeBorderClipper) {
        out.addAll(_shape(clipper.shape, rect));
      }
      if (ro.elevation > 0 && ro.color.a > 0) out['elev'] = ro.elevation;
      return out['fill'] == null && out['stroke'] == null ? null : out;
    }
    if (ro is RenderClipPath) {
      final clipper = ro.clipper;
      if (clipper is ShapeBorderClipper) {
        final out = _shape(clipper.shape, rect);
        return out['stroke'] == null ? null : out;
      }
      return null;
    }
    if (ro.runtimeType.toString() == '_RenderColoredBox') {
      try {
        final color = (ro as dynamic).color as Color;
        if (color.a > 0) return {'fill': _hex(color)};
      } catch (_) {}
    }
    return null;
  }

  List<Node> _ink(RenderObject ro) {
    final out = <Node>[];
    try {
      final features = (ro as dynamic).debugInkFeatures as List<InkFeature>?;
      for (final f in features ?? const <InkFeature>[]) {
        if (f is! InkDecoration || !f.isVisible) continue;
        final d = f.decoration;
        final box = f.referenceBox;
        if (d == null || !box.attached || !box.hasSize) continue;
        final rect = MatrixUtils.transformRect(
          box.getTransformTo(null),
          Offset.zero & box.size,
        );
        if (rect.width < 0.5 || rect.height < 0.5) continue;
        final v = _decoration(d, rect);
        if (v == null) continue;
        out.add({
          't': v['ellipse'] == true ? 'ellipse' : 'rect',
          'n': 'Ink',
          'x': _r(rect.left),
          'y': _r(rect.top),
          'w': _r(rect.width),
          'h': _r(rect.height),
          ...v,
        });
      }
    } catch (_) {}
    return out;
  }
}
