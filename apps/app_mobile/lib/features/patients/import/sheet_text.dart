/// Turns text copied out of a spreadsheet, or a CSV file's text, into rows of
/// cells. Excel and Google Sheets put tabs between cells and quotes around a
/// cell that holds a tab, a quote or a line break.
library;

/// The rows of [text], without the empty ones, each padded to the same
/// number of cells. Tabs separate the cells when there are any, otherwise
/// the commas or semicolons of a CSV file.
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
    if (row.any((c) => c.isNotEmpty)) rows.add(row);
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
    } else if (c == '"' && atStart) {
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
  final width = rows.fold(0, (w, r) => r.length > w ? r.length : w);
  return [
    for (final r in rows) [...r, for (var i = r.length; i < width; i++) ''],
  ];
}

String _separatorOf(String text) {
  if (text.contains('\t')) return '\t';
  final end = text.indexOf(RegExp(r'[\r\n]'));
  final first = end < 0 ? text : text.substring(0, end);
  int count(String s) => s.allMatches(first).length;
  return count(';') > count(',') ? ';' : ',';
}
