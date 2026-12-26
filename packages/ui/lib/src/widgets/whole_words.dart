import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// Keeps the words of a short label whole on a narrow screen.
///
/// Text wraps wherever it must, so a word wider than its box is cut in two
/// ("Appointme" / "nt"). Around a [Text], this draws the label smaller
/// instead, just enough for its longest word to fit the width, and lines
/// still break only between words. A label whose words fit is laid out and
/// painted exactly as without it.
///
/// The label is never drawn below [minScale] of its size; a word too long
/// even for that breaks as before. For a label that must stay on one line,
/// use [OneLine].
class WholeWords extends SingleChildRenderObjectWidget {
  /// Creates the wrapper around [child], normally a [Text].
  const WholeWords({
    super.key,
    this.minScale = 0.7,
    required Widget super.child,
  }) : assert(minScale > 0 && minScale <= 1, 'minScale must be in (0, 1]');

  /// Smallest size the label is drawn at, as a fraction of its own.
  final double minScale;

  @override
  RenderWholeWords createRenderObject(BuildContext context) =>
      RenderWholeWords(minScale: minScale);

  @override
  void updateRenderObject(
    BuildContext context,
    RenderWholeWords renderObject,
  ) => renderObject.minScale = minScale;
}

/// Text kept whole on one line: drawn smaller when the line is too short
/// for it, where a [Text] alone would wrap, or end in an ellipsis that hides
/// part of a button's label, an amount or a phone number.
///
/// Text that fits is laid out and painted exactly as a one-line [Text].
class OneLine extends StatelessWidget {
  /// Creates the text.
  const OneLine(this.text, {super.key, this.style, this.textAlign});

  /// The text.
  final String text;

  /// Its style; the ambient text style when null.
  final TextStyle? style;

  /// Where the text sits when its box is wider than it; the start when
  /// null.
  final TextAlign? textAlign;

  @override
  Widget build(BuildContext context) => FittedBox(
    fit: BoxFit.scaleDown,
    alignment: switch (textAlign) {
      TextAlign.center => Alignment.center,
      TextAlign.end => AlignmentDirectional.centerEnd,
      TextAlign.right => Alignment.centerRight,
      TextAlign.left => Alignment.centerLeft,
      _ => AlignmentDirectional.centerStart,
    },
    child: Text(text, style: style, maxLines: 1, softWrap: false),
  );
}

/// Render object of [WholeWords]: lays its child out wide enough for the
/// child's longest word and paints it scaled down to the width it has.
class RenderWholeWords extends RenderProxyBox {
  /// Creates the render object.
  RenderWholeWords({this._minScale = 0.7, RenderBox? child}) : super(child);

  /// Room added to the longest word, so that a rounding error in the
  /// division never leaves the line a hair too short for it.
  static const double _slack = 0.5;

  /// Smallest scale the child is painted at.
  double get minScale => _minScale;
  double _minScale;
  set minScale(double value) {
    if (value == _minScale) return;
    _minScale = value;
    markNeedsLayout();
  }

  /// Scale the child is painted at since the last layout; 1 when its words
  /// fit.
  double get scale => _scale;
  double _scale = 1;

  /// The scale at which the child's longest word fits [maxWidth].
  double _scaleFor(double maxWidth) {
    final box = child;
    if (box == null || !maxWidth.isFinite || maxWidth <= 0) return 1;
    // A paragraph's least width is that of its longest unbreakable run.
    final word = box.getMinIntrinsicWidth(double.infinity);
    if (word <= maxWidth) return 1;
    return math.max(_minScale, maxWidth / (word + _slack));
  }

  /// What the child is laid out with for [constraints] at [scale]: the same
  /// box, measured in the child's own, larger pixels.
  BoxConstraints _childConstraints(BoxConstraints constraints, double scale) =>
      scale == 1 ? constraints : constraints / scale;

  @override
  double computeMinIntrinsicHeight(double width) {
    final scale = _scaleFor(width);
    return (child?.getMinIntrinsicHeight(width / scale) ?? 0) * scale;
  }

  @override
  double computeMaxIntrinsicHeight(double width) {
    final scale = _scaleFor(width);
    return (child?.getMaxIntrinsicHeight(width / scale) ?? 0) * scale;
  }

  @override
  Size computeDryLayout(covariant BoxConstraints constraints) {
    final box = child;
    if (box == null) return constraints.smallest;
    final scale = _scaleFor(constraints.maxWidth);
    final size = box.getDryLayout(_childConstraints(constraints, scale));
    return constraints.constrain(size * scale);
  }

  @override
  double? computeDryBaseline(
    covariant BoxConstraints constraints,
    TextBaseline baseline,
  ) {
    final box = child;
    if (box == null) return null;
    final scale = _scaleFor(constraints.maxWidth);
    final distance = box.getDryBaseline(
      _childConstraints(constraints, scale),
      baseline,
    );
    return distance == null ? null : distance * scale;
  }

  @override
  double? computeDistanceToActualBaseline(TextBaseline baseline) {
    final distance = child?.getDistanceToActualBaseline(baseline);
    return distance == null ? null : distance * _scale;
  }

  @override
  void performLayout() {
    final box = child;
    if (box == null) {
      _scale = 1;
      size = constraints.smallest;
      return;
    }
    _scale = _scaleFor(constraints.maxWidth);
    box.layout(_childConstraints(constraints, _scale), parentUsesSize: true);
    size = constraints.constrain(box.size * _scale);
  }

  Matrix4 get _transform => Matrix4.diagonal3Values(_scale, _scale, 1);

  @override
  void paint(PaintingContext context, Offset offset) {
    if (child == null) return;
    if (_scale == 1) {
      layer = null;
      super.paint(context, offset);
      return;
    }
    layer = context.pushTransform(
      needsCompositing,
      offset,
      _transform,
      super.paint,
      oldLayer: layer is TransformLayer ? layer! as TransformLayer : null,
    );
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      result.addWithPaintTransform(
        transform: _transform,
        position: position,
        hitTest: (result, position) =>
            super.hitTestChildren(result, position: position),
      );

  @override
  void applyPaintTransform(RenderBox child, Matrix4 transform) =>
      transform.multiply(_transform);

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DoubleProperty('minScale', minScale))
      ..add(DoubleProperty('scale', scale));
  }
}
