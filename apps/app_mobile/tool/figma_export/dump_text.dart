part of 'dump.dart';

/// Text and icons.
extension _TextDump on ScreenDumper {
  Node? _text(
    Node node,
    InlineSpan span,
    TextAlign align, {
    required int? maxLines,
    required bool ellipsis,
    required bool softWrap,
  }) {
    final runs = <Map<String, Object?>>[];
    void walk(InlineSpan s, TextStyle parent) {
      if (s is! TextSpan) return;
      final st = parent.merge(s.style);
      final text = s.text;
      if (text != null && text.isNotEmpty) {
        runs.add({
          's': text,
          'ff': st.fontFamily,
          'fs': st.fontSize,
          'fw': st.fontWeight?.value ?? 400,
          if (st.fontStyle == FontStyle.italic) 'it': true,
          'c': _hex(st.color ?? st.foreground?.color ?? Colors.black),
          if (st.height != null) 'lh': st.height,
          if (st.letterSpacing != null && st.letterSpacing != 0)
            'ls': st.letterSpacing,
          if (st.decoration == TextDecoration.lineThrough) 'strike': true,
          if (st.decoration == TextDecoration.underline) 'under': true,
        });
      }
      for (final c in s.children ?? const <InlineSpan>[]) {
        walk(c, st);
      }
    }

    walk(
      span,
      const TextStyle(fontSize: 14, color: Colors.black, fontFamily: 'Roboto'),
    );
    if (runs.isEmpty) return null;
    if (runs.length == 1 &&
        (runs.single['ff'] == 'MaterialIcons' ||
            (runs.single['s']! as String).runes.every(
              (r) => r >= 0xe000 && r <= 0xf8ff || r >= 0xf0000,
            ))) {
      final cp = (runs.single['s']! as String).runes.first;
      iconCodepoints.add(cp);
      return {
        ...node,
        't': 'icon',
        'cp': cp,
        'c': runs.single['c'],
        'fs': runs.single['fs'],
      };
    }
    final first = runs.first;
    final size = (first['fs'] as double?) ?? 14;
    final lineHeight = size * ((first['lh'] as double?) ?? 1.172);
    final lines = math.max(1, ((node['h']! as double) / lineHeight).round());
    return {
      ...node,
      'runs': runs,
      'align': align.name,
      'lines': lines,
      'max': ?maxLines,
      if (ellipsis) 'ell': true,
      if (!softWrap) 'nowrap': true,
    };
  }
}
