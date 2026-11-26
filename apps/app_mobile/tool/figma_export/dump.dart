/// Walks the render tree of the screen on show and writes it as a tree of
/// frames, rectangles, text, icons and images, which `figma/lib.js` rebuilds
/// as Figma layers.
///
/// A frame is named after the Flutter widget that made it and keeps the
/// widget's `ValueKey`, so a layer in Figma points back at the code.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:ampdent_core/ampdent_core.dart' show Logger;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

part 'dump_paint.dart';
part 'dump_shapes.dart';
part 'dump_text.dart';

const Logger _log = Logger('figma_export');

/// One layer of the export: a JSON object.
typedef Node = Map<String, Object?>;

String _hex(Color c) =>
    '#${c.toARGB32().toRadixString(16).padLeft(8, '0').substring(2)}'
    '${(c.a * 255).round().toRadixString(16).padLeft(2, '0')}';

double _r(double v) => (v * 100).roundToDouble() / 100;

/// Widgets whose box becomes a named frame even with nothing painted.
const Set<String> _materialNames = {
  'AppBar',
  'NavigationBar',
  'NavigationDestination',
  'ListTile',
  'Card',
  'FilledButton',
  'OutlinedButton',
  'TextButton',
  'ElevatedButton',
  'IconButton',
  'FloatingActionButton',
  'Chip',
  'ChoiceChip',
  'FilterChip',
  'ActionChip',
  'InputChip',
  'TextField',
  'TextFormField',
  'DropdownButtonFormField',
  'DropdownButton',
  'SegmentedButton',
  'Checkbox',
  'CheckboxListTile',
  'Switch',
  'SwitchListTile',
  'Radio',
  'RadioListTile',
  'BottomSheet',
  'Dialog',
  'AlertDialog',
  'SimpleDialog',
  'SnackBar',
  'TabBar',
  'Tab',
  'PopupMenuButton',
  'PopupMenuItem',
  'ExpansionTile',
  'Badge',
  'CircleAvatar',
  'Divider',
  'LinearProgressIndicator',
  'CircularProgressIndicator',
  'SearchBar',
  'Drawer',
  'MaterialBanner',
  'DataTable',
  'Stepper',
  'Slider',
  'DatePickerDialog',
  'TimePickerDialog',
  'MenuItemButton',
  'SearchAnchor',
  'Scaffold',
};

class _Pending {
  _Pending(this.node, this.file, {this.picture, this.image, this.w, this.h});
  final Node node;
  final String file;
  final ui.Picture? picture;
  final ui.Image? image;
  final int? w;
  final int? h;
}

class ScreenDumper {
  ScreenDumper(this.id, this.outDir, this.appNames);

  final String id;
  final String outDir;
  final Set<String> appNames;
  final List<_Pending> _pending = [];
  final Set<int> iconCodepoints = {};
  int _images = 0;

  bool _interesting(String t) {
    final base = t.contains('<') ? t.substring(0, t.indexOf('<')) : t;
    return _materialNames.contains(base) || appNames.contains(base);
  }

  /// Dumps what is on show under [root] and writes `<id>.json` plus the
  /// bitmaps of anything custom painted.
  Future<void> dump(WidgetTester tester, RenderObject root, Size screen) async {
    final clip = Offset.zero & screen;
    final kids = _children(root, clip);
    await tester.runAsync(() async {
      for (final p in _pending) {
        try {
          final image = p.image ?? await p.picture!.toImage(p.w!, p.h!);
          final raw = await image.toByteData();
          var blank = true;
          if (raw != null) {
            final bytes = raw.buffer.asUint8List();
            for (var i = 3; i < bytes.length; i += 4) {
              if (bytes[i] != 0) {
                blank = false;
                break;
              }
            }
          }
          if (blank) {
            p.node['drop'] = true;
            continue;
          }
          final png = await image.toByteData(format: ui.ImageByteFormat.png);
          File('$outDir/${p.file}')
            ..createSync(recursive: true)
            ..writeAsBytesSync(Uint8List.view(png!.buffer));
        } catch (e) {
          p.node['drop'] = true;
          _log.warning('image skipped: ${p.file}', error: e);
        }
      }
    });
    List<Node> prune(List<Node> nodes) => [
      for (final n in nodes)
        if (n['drop'] != true)
          {
            ...n,
            if (n['children'] != null)
              'children': prune((n['children']! as List).cast<Node>()),
          },
    ];
    File('$outDir/$id.json')
      ..createSync(recursive: true)
      ..writeAsStringSync(
        jsonEncode({
          'id': id,
          'w': screen.width,
          'h': screen.height,
          'children': prune(kids),
        }),
      );
  }

  List<Node> _children(RenderObject ro, Rect clip) {
    final out = <Node>[];
    void each(RenderObject child) => out.addAll(_visit(child, clip));
    if (ro.runtimeType.toString() == '_RenderTheater') {
      // Only the overlay entries on stage (not the routes underneath).
      ro.visitChildrenForSemantics(each);
    } else if (ro.runtimeType.toString() == '_RenderDecoration') {
      // An input decorator paints its container (fill and border) first,
      // whatever slot order its children come in.
      RenderObject? container;
      try {
        container = (ro as dynamic).container as RenderObject?;
      } catch (_) {}
      if (container != null) each(container);
      ro.visitChildren((c) {
        if (!identical(c, container)) each(c);
      });
    } else if (ro is RenderIndexedStack) {
      var i = 0;
      ro.visitChildren((c) {
        if (i == (ro.index ?? 0)) each(c);
        i++;
      });
    } else {
      ro.visitChildren(each);
    }
    return out;
  }

  (String?, String?) _describe(RenderObject ro) {
    final creator = ro.debugCreator;
    if (creator is! DebugCreator) return (null, null);
    String? name;
    String? key;
    void look(Widget w) {
      final k = w.key;
      if (key == null && k is ValueKey<String>) key = k.value;
      final t = w.runtimeType.toString();
      if (!t.startsWith('_') && _interesting(t)) {
        name = t.contains('<') ? t.substring(0, t.indexOf('<')) : t;
      }
    }

    look(creator.element.widget);
    creator.element.visitAncestorElements((a) {
      if (a is RenderObjectElement) return false;
      look(a.widget);
      return true;
    });
    return (name, key);
  }

  List<Node> _visit(RenderObject ro, Rect clip) {
    if (ro is RenderOffstage && ro.offstage) return const [];
    var opacity = 1.0;
    if (ro is RenderOpacity) opacity = ro.opacity;
    if (ro is RenderAnimatedOpacity) opacity = ro.opacity.value;
    if (opacity <= 0.01) return const [];
    if (ro is! RenderBox) return _children(ro, clip);
    if (!ro.hasSize) return const [];
    if (ro.size.isEmpty) return _children(ro, clip);
    final Rect rect;
    try {
      rect = MatrixUtils.transformRect(
        ro.getTransformTo(null),
        Offset.zero & ro.size,
      );
    } catch (_) {
      return const [];
    }
    if (rect.width < 0.5 || rect.height < 0.5) return const [];
    if (!rect.overlaps(clip)) return const [];

    var (name, key) = _describe(ro);
    if (name == null && ro is RenderViewportBase) name = 'Scroll view';
    Node base(String t, [Rect? r]) {
      final b = r ?? rect;
      return {
        't': t,
        'n': ?name,
        'k': ?key,
        'x': _r(b.left),
        'y': _r(b.top),
        'w': _r(b.width),
        'h': _r(b.height),
      };
    }

    if (ro is RenderParagraph) {
      final n = _text(
        base('text'),
        ro.text,
        ro.textAlign,
        maxLines: ro.maxLines,
        ellipsis: ro.overflow == TextOverflow.ellipsis,
        softWrap: ro.softWrap,
      );
      // Widgets set inline in the text are render children of the paragraph.
      return [?n, ..._children(ro, clip)];
    }
    if (ro is RenderEditable) {
      if (ro.plainText.isEmpty || ro.obscureText) return const [];
      final n = _text(
        base('text'),
        ro.text ?? const TextSpan(),
        ro.textAlign,
        maxLines: ro.maxLines,
        ellipsis: false,
        softWrap: ro.maxLines != 1,
      );
      return n == null ? const [] : [n];
    }
    if (ro is RenderImage) {
      final image = ro.image;
      if (image == null) return const [];
      final node = base('image');
      node['img'] = _queueImage(image: image, node: node);
      return [node];
    }

    final visual = _visual(ro, rect);
    var clips = false;
    var inner = clip;
    if (ro is RenderClipRect ||
        ro is RenderClipRRect ||
        ro is RenderClipOval ||
        ro is RenderClipPath ||
        ro is RenderViewportBase ||
        (ro is RenderPhysicalModel && ro.clipBehavior != Clip.none) ||
        (ro is RenderPhysicalShape && ro.clipBehavior != Clip.none)) {
      clips = true;
      inner = clip.intersect(rect);
    }
    final before = <Node>[];
    final after = <Node>[];
    if (ro is RenderCustomPaint) {
      before.addAll(_custom(ro.painter, rect, name));
      after.addAll(_custom(ro.foregroundPainter, rect, name));
    }
    if (ro.runtimeType.toString() == '_RenderInkFeatures') {
      before.addAll(_ink(ro));
    }

    final kids = [...before, ..._children(ro, inner), ...after];
    final radius = ro is RenderClipRRect
        ? _radii(ro.borderRadius.resolve(TextDirection.ltr))
        : null;

    final named = name != null || key != null;
    if (visual == null && !clips && !named && opacity >= 0.99) {
      return kids;
    }
    if (kids.isEmpty) {
      if (visual == null) return const [];
      return [
        {...base(visual['ellipse'] == true ? 'ellipse' : 'rect'), ...visual},
      ];
    }
    if (visual == null && opacity >= 0.99) {
      final within = kids.every(
        (k) =>
            (k['x']! as double) >= rect.left - 0.5 &&
            (k['y']! as double) >= rect.top - 0.5 &&
            (k['x']! as double) + (k['w']! as double) <= rect.right + 0.5 &&
            (k['y']! as double) + (k['h']! as double) <= rect.bottom + 0.5,
      );
      if (!named && (within || !clips)) return kids;
      // A named or keyed box around one frame or shape that has neither:
      // give that one the name rather than wrap it.
      if (named && kids.length == 1) {
        final kid = kids.single;
        final shape = kid['t'] == 'rect' || kid['t'] == 'ellipse';
        if (((kid['t'] == 'frame' && !clips) || shape) &&
            (name == null || kid['n'] == null) &&
            (key == null || kid['k'] == null)) {
          return [
            {...kid, 'n': ?name, 'k': ?key},
          ];
        }
      }
    }
    return [
      {
        ...base('frame'),
        ...?visual,
        if (radius != null && visual?['r'] == null) 'r': radius,
        if (clips) 'clip': true,
        if (opacity < 0.99) 'op': _r(opacity),
        'children': kids,
      },
    ];
  }
}
