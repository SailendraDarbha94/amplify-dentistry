/// Turns text copied out of a spreadsheet, or a CSV file's text, into rows of
/// cells. Excel and Google Sheets put tabs between cells and quotes around a
/// cell that holds a tab, a quote or a line break.
library;

/// The rows of [text], each padded to the same number of cells. Empty rows
/// stay, so that a row's place is its number in the spreadsheet; only those
/// at the end are left off. Tabs separate the cells when there are any,
/// otherwise the commas or semicolons of a CSV file.
List<List<String>> parseSheet(String text) {
  final source = text.startsWith('\uFEFF') ? text.substring(1) : text;
  final separator = _separatorOf(source);
  final rows = <List<String>>[];
  var row = <String>[];
  final cell = StringBuffer();
  var quoted = false;
  var atStart = true;

  void endCell() {
    row.add(cell.toString().replaceAll(RegExp(r'\s+'), ' ').trim());
    cell.clear();
    atStart = true;
  }

  void endRow() {
    endCell();
    rows.add(row);
    row = [];
  }

  for (var i = 0; i < source.length; i++) {
    final c = source[i];
    if (quoted) {
      if (c != '"') {
        cell.write(c);
      } else if (i + 1 < source.length && source[i + 1] == '"') {
        cell.write(c);
        i++;
      } else {
        quoted = false;
      }
    } else if (c == '"' && atStart && _closes(source, i, separator)) {
      quoted = true;
      atStart = false;
    } else if (c == separator) {
      endCell();
    } else if (c == '\n' || c == '\r') {
      if (c == '\r' && i + 1 < source.length && source[i + 1] == '\n') i++;
      endRow();
    } else {
      cell.write(c);
      atStart = false;
    }
  }
  endRow();
  while (rows.isNotEmpty && rows.last.every((c) => c.isEmpty)) {
    rows.removeLast();
  }
  final width = rows.fold(0, (w, r) => r.length > w ? r.length : w);
  return [
    for (final r in rows) [...r, for (var i = r.length; i < width; i++) ''],
  ];
}

/// Whether the quote at [open] has a partner that ends its cell. One that
/// was only typed (`"Shanti Niwas`) has none, and must not swallow the rows
/// after it.
bool _closes(String text, int open, String separator) {
  for (var i = open + 1; i < text.length; i++) {
    if (text[i] != '"') continue;
    if (i + 1 == text.length) return true;
    final next = text[i + 1];
    if (next == '"') {
      i++;
    } else {
      return next == separator || next == '\n' || next == '\r';
    }
  }
  return false;
}

String _separatorOf(String text) {
  if (text.contains('\t')) return '\t';
  final end = text.indexOf(RegExp(r'[\r\n]'));
  final first = end < 0 ? text : text.substring(0, end);
  int count(String s) => s.allMatches(first).length;
  return count(';') > count(',') ? ';' : ',';
}
