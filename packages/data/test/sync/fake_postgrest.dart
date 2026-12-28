/// In-memory PostgREST stand-in for the sync tests: enough of the filter,
/// order, limit and upsert semantics for the queries the engine issues, plus
/// the server behaviours that matter for conflicts (server-assigned
/// `updated_at`, invoice numbers minted when a DRAFT- invoice leaves draft,
/// no UPDATE policy on immutable tables) and the `register_device` RPC the
/// heartbeat calls.
library;

import 'dart:collection';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// One observed request.
class FakeRequest {
  FakeRequest(this.method, this.table, this.query, this.headers, this.body);

  final String method;
  final String table;
  final Map<String, String> query;
  final Map<String, String> headers;
  final Object? body;

  List<Map<String, Object?>> get rows => [
    for (final r in body is List ? body as List : [body])
      (r as Map).cast<String, Object?>(),
  ];

  String get prefer => headers['Prefer'] ?? headers['prefer'] ?? '';

  @override
  String toString() => '$method $table $query';
}

/// Tables without an UPDATE policy on the server (0006).
const Set<String> fakeNoUpdateTables = {
  'payments',
  'ledger_entries',
  'consent_records',
  'prescriptions',
  'medical_histories',
  'tooth_state_records',
};

class FakePostgrest {
  final Map<String, List<Map<String, Object?>>> tables = {};
  final List<FakeRequest> requests = [];

  /// Status codes to answer the next requests with (each consumed once).
  final Queue<int> failNext = Queue<int>();

  /// While set, every request is answered with this status and error code: a
  /// database that is down, restarting, full or overloaded.
  (int, String)? trouble;

  /// Rows (by `id`) every upsert containing them is rejected with, keyed to
  /// the status code to answer: a poison row. The whole batch fails, as
  /// PostgREST's single-statement upsert does.
  final Map<String, int> rejectRows = {};

  /// Tables whose upserts are rejected outright with the given status; an
  /// RPC is named `rpc/<function>`.
  final Map<String, int> rejectTables = {};

  /// Unique indexes to enforce, per table, each a list of columns (for
  /// example `patients`: `[['clinic_id', 'patient_number']]`, as
  /// `patients_clinic_patient_number_uniq`). An upsert that would give two
  /// rows the same values fails whole with 409 / 23505, as Postgres does.
  final Map<String, List<List<String>>> uniqueIndexes = {};

  /// Whether the server's rule for a clinic nobody has joined yet applies:
  /// an upsert into `clinics` or `clinic_members` of such a clinic is
  /// refused (403 / 42501), because Postgres applies the read policy to a
  /// row written with `ON CONFLICT` and only members read a clinic. Plain
  /// inserts pass. On in an env opened unlinked (`SyncTestEnv.open`).
  bool bootstrapRules = false;

  /// Number of upsert requests answered per table (diagnostics).
  final Map<String, int> upserts = {};

  /// Tables whose reads are refused (403).
  final Set<String> refuseReads = {};

  /// Tables whose reads fail with the given status.
  final Map<String, int> refuseReadsWith = {};

  /// Extra latency per request (for concurrency tests).
  Duration latency = Duration.zero;
  int inFlight = 0;
  int maxInFlight = 0;

  /// Whether a read and a write were ever in flight together.
  bool mixedInFlight = false;
  final Map<String, int> _methodsInFlight = {};

  int _micros = DateTime.utc(2026, 10, 20, 8).microsecondsSinceEpoch;
  int invoiceCounter = 0;

  http.Client get client => MockClient(handle);

  /// Server timestamp text for [at] (microsecond precision, +00:00).
  static String ts(DateTime at) {
    final iso = at.toUtc().toIso8601String();
    final noZ = iso.substring(0, iso.length - 1);
    final dot = noZ.indexOf('.');
    final base = dot < 0 ? noZ : noZ.substring(0, dot);
    final frac = (dot < 0 ? '' : noZ.substring(dot + 1)).padRight(6, '0');
    return '$base.$frac+00:00';
  }

  /// The server clock, and a way to let time pass on it.
  DateTime get now => DateTime.fromMicrosecondsSinceEpoch(_micros, isUtc: true);

  void passTime(Duration d) => _micros += d.inMicroseconds;

  /// Next monotonic server timestamp.
  String nextTimestamp() {
    _micros += 1000;
    return ts(DateTime.fromMicrosecondsSinceEpoch(_micros, isUtc: true));
  }

  /// Inserts a server row, assigning `updated_at` unless given.
  Map<String, Object?> seed(
    String table,
    Map<String, Object?> row, {
    String? updatedAt,
  }) {
    final stored = {...row};
    stored['updated_at'] = updatedAt ?? stored['updated_at'] ?? nextTimestamp();
    stored['created_at'] ??= stored['updated_at'];
    (tables[table] ??= []).add(stored);
    return stored;
  }

  List<Map<String, Object?>> rows(String table) => tables[table] ?? const [];

  Map<String, Object?>? row(String table, String id) =>
      rows(table)
          .cast<Map<String, Object?>?>()
          .firstWhere((r) => r!['id'] == id, orElse: () => null);

  /// Requests to [table] (or `rpc/<function>`).
  List<FakeRequest> requestsFor(String table, {String? method}) => [
    for (final r in requests)
      if (r.table == table && (method == null || r.method == method)) r,
  ];

  Future<http.Response> handle(http.Request req) async {
    inFlight++;
    if (inFlight > maxInFlight) maxInFlight = inFlight;
    _methodsInFlight.update(req.method, (n) => n + 1, ifAbsent: () => 1);
    if (_methodsInFlight.length > 1) mixedInFlight = true;
    try {
      if (latency > Duration.zero) await Future<void>.delayed(latency);
      final segments = req.url.pathSegments;
      final rpc =
          segments.length >= 2 && segments[segments.length - 2] == 'rpc';
      final table = rpc ? 'rpc/${segments.last}' : segments.last;
      Object? body;
      if (req.body.isNotEmpty) body = jsonDecode(req.body);
      requests.add(
        FakeRequest(
          req.method,
          table,
          req.url.queryParameters,
          req.headers,
          body,
        ),
      );
      final http.Response res;
      if (trouble case (final code, final pgCode)) {
        res = _error(code, 'injected trouble', pgCode: pgCode);
      } else if (failNext.isNotEmpty) {
        final code = failNext.removeFirst();
        res = _error(code, 'injected failure', pgCode: _pgCodeFor(code));
      } else {
        res = switch (req.method) {
          'POST' when rpc => _rpc(segments.last, body),
          'POST' => _upsert(table, req, body is List ? body : [body]),
          'GET' when refuseReadsWith.containsKey(table) => _error(
            refuseReadsWith[table]!,
            'injected failure',
          ),
          'GET' when refuseReads.contains(table) => _error(
            403,
            'injected refusal',
            pgCode: '42501',
          ),
          'GET' => _select(table, req.url.queryParameters),
          _ => _error(405, 'unsupported'),
        };
      }
      // PostgREST's client reads `response.request`; MockClient copies it
      // from the handler's response, so attach it here.
      return http.Response(
        res.body,
        res.statusCode,
        headers: res.headers,
        request: req,
      );
    } finally {
      inFlight--;
      _methodsInFlight.update(req.method, (n) => n - 1);
      _methodsInFlight.removeWhere((_, n) => n == 0);
    }
  }

  /// The Postgres code PostgREST would put in the body for [status].
  static String? _pgCodeFor(int status) => switch (status) {
    409 => '23503',
    403 => '42501',
    401 => 'PGRST301',
    _ => null,
  };

  http.Response _error(int status, String message, {String? pgCode}) =>
      http.Response(
        jsonEncode({
          'message': message,
          'code': ?pgCode,
          'details': null,
          'hint': null,
        }),
        status,
        headers: {'content-type': 'application/json'},
      );

  /// The RPCs the engine calls. `register_device` (migration 0013), for a
  /// caller who is a member of the clinic: creates or refreshes the row
  /// with the server clock; the primary flag changes only when asked for.
  http.Response _rpc(String fn, Object? body) {
    final status = rejectTables['rpc/$fn'];
    if (status != null) {
      return _error(status, 'injected rpc failure', pgCode: _pgCodeFor(status));
    }
    final p = body is Map ? body.cast<String, Object?>() : <String, Object?>{};
    switch (fn) {
      case 'register_device':
        final id = '${p['p_id']}';
        final existing = row('devices', id);
        final now = nextTimestamp();
        final values = <String, Object?>{
          'id': id,
          'clinic_id': p['p_clinic'],
          'platform': p['p_platform'],
          'app_version': p['p_app_version'] ?? '',
          'last_seen_at': now,
          'updated_at': now,
          if (p['p_is_primary'] case final bool primary) 'is_primary': primary,
        };
        if (existing == null) {
          (tables['devices'] ??= []).add({
            'is_primary': false,
            'created_at': now,
            ...values,
          });
        } else {
          existing.addAll(values);
        }
        return http.Response(
          jsonEncode(row('devices', id)),
          200,
          headers: {'content-type': 'application/json'},
        );
      default:
        return _error(404, 'function $fn not found', pgCode: 'PGRST202');
    }
  }

  http.Response _upsert(String table, http.Request req, List body) {
    final keys = (req.url.queryParameters['on_conflict'] ?? 'id').split(',');
    final prefer = req.headers['Prefer'] ?? req.headers['prefer'] ?? '';
    final ignore = prefer.contains('ignore-duplicates');
    upserts[table] = (upserts[table] ?? 0) + 1;
    final tableStatus = rejectTables[table];
    if (tableStatus != null) {
      return _error(
        tableStatus,
        'injected table failure',
        pgCode: _pgCodeFor(tableStatus),
      );
    }
    for (final raw in body) {
      final status = rejectRows[(raw as Map)['id']];
      if (status != null) {
        return _error(
          status,
          status == 409
              ? 'insert or update on table "$table" violates foreign key '
                    'constraint'
              : 'new row violates row-level security policy for table '
                    '"$table"',
          pgCode: _pgCodeFor(status),
        );
      }
    }
    final store = tables[table] ??= [];
    final upsert = prefer.contains('resolution=');
    if (bootstrapRules && upsert && _beforeFirstMember(table, body)) {
      return _error(
        403,
        'new row violates row-level security policy for table "$table"',
        pgCode: '42501',
      );
    }
    // A plain insert of a stored key fails, as it does without ON CONFLICT.
    final duplicate = upsert || !body.any((raw) => _stored(store, keys, raw))
        ? _uniqueViolation(table, keys, store, body)
        : '${table}_pkey';
    if (duplicate != null) {
      return _error(
        409,
        'duplicate key value violates unique constraint "$duplicate"',
        pgCode: '23505',
      );
    }
    for (final raw in body) {
      final row = (raw as Map).cast<String, Object?>();
      final existing = store.cast<Map<String, Object?>?>().firstWhere(
        (r) => keys.every((k) => r![k] == row[k]),
        orElse: () => null,
      );
      if (existing == null) {
        final stored = {...row};
        stored['updated_at'] ??= nextTimestamp();
        stored['created_at'] ??= stored['updated_at'];
        _invoiceHook(table, stored, null);
        store.add(stored);
      } else if (!ignore) {
        if (fakeNoUpdateTables.contains(table)) {
          return _error(
            403,
            'new row violates row-level security policy for table "$table"',
            pgCode: '42501',
          );
        }
        final oldNumber = existing['number'];
        existing.addAll(row);
        existing['updated_at'] = nextTimestamp();
        _invoiceHook(table, existing, oldNumber);
      }
    }
    return http.Response('', 201);
  }

  bool _stored(
    List<Map<String, Object?>> store,
    List<String> keys,
    Object? r,
  ) => store.any((s) => keys.every((k) => s[k] == (r as Map)[k]));

  /// Whether [body] holds a row of `clinics` or `clinic_members` for a
  /// clinic no account is a member of yet.
  bool _beforeFirstMember(String table, List body) {
    if (table != 'clinics' && table != 'clinic_members') return false;
    final column = table == 'clinics' ? 'id' : 'clinic_id';
    return body.any(
      (raw) => !rows('clinic_members').any(
        (m) => m['clinic_id'] == (raw as Map)[column] && m['user_id'] != null,
      ),
    );
  }

  /// Name of the first [uniqueIndexes] entry of [table] that [body] would
  /// violate (against [store] or within the batch), or null.
  String? _uniqueViolation(
    String table,
    List<String> keys,
    List<Map<String, Object?>> store,
    List body,
  ) {
    for (final columns in uniqueIndexes[table] ?? const <List<String>>[]) {
      String identity(Map<String, Object?> r) =>
          [for (final k in keys) '${r[k]}'].join('|');
      String values(Map<String, Object?> r) =>
          [for (final c in columns) '${r[c]}'].join('|');
      final owner = {for (final r in store) values(r): identity(r)};
      for (final raw in body) {
        final row = (raw as Map).cast<String, Object?>();
        final taken = owner[values(row)];
        if (taken != null && taken != identity(row)) {
          return '${table}_${columns.join('_')}_uniq';
        }
        owner[values(row)] = identity(row);
      }
    }
    return null;
  }

  void _invoiceHook(String table, Map<String, Object?> row, Object? oldNumber) {
    if (table != 'invoices') return;
    if (oldNumber is String && !oldNumber.startsWith('DRAFT-')) {
      row['number'] = oldNumber;
    }
    final number = '${row['number']}';
    if (row['status'] != 'draft' && number.startsWith('DRAFT-')) {
      invoiceCounter++;
      row['number'] =
          'INV/2026-27/${invoiceCounter.toString().padLeft(4, '0')}';
    }
  }

  http.Response _select(String table, Map<String, String> q) {
    var result = List<Map<String, Object?>>.from(rows(table));
    for (final e in q.entries) {
      switch (e.key) {
        case 'select':
        case 'order':
        case 'limit':
        case 'offset':
        case 'on_conflict':
        case 'columns':
          continue;
        case 'or':
          result = result
              .where((r) => _logic(_unwrap(e.value), r, isOr: true))
              .toList();
        case 'and':
          result = result
              .where((r) => _logic(_unwrap(e.value), r, isOr: false))
              .toList();
        default:
          result = result.where((r) => _filter(e.key, e.value, r)).toList();
      }
    }
    final order = q['order'];
    if (order != null) {
      final terms = order.split(',').map((t) => t.split('.')).toList();
      result.sort((a, b) {
        for (final t in terms) {
          final c = '${a[t[0]]}'.compareTo('${b[t[0]]}');
          if (c != 0) return t.length > 1 && t[1] == 'desc' ? -c : c;
        }
        return 0;
      });
    }
    final offset = int.tryParse(q['offset'] ?? '') ?? 0;
    if (offset > 0) result = result.skip(offset).toList();
    final limit = int.tryParse(q['limit'] ?? '');
    if (limit != null) result = result.take(limit).toList();
    final select = q['select'];
    if (select != null && select != '*') {
      final cols = select.split(',');
      result = [
        for (final r in result) {for (final c in cols) c: r[c]},
      ];
    }
    return http.Response(
      jsonEncode(result),
      200,
      headers: {'content-type': 'application/json'},
    );
  }

  static String _unwrap(String s) =>
      s.startsWith('(') && s.endsWith(')') ? s.substring(1, s.length - 1) : s;

  bool _logic(String expr, Map<String, Object?> row, {required bool isOr}) {
    final parts = _splitTopLevel(expr);
    final results = parts.map((p) {
      if (p.startsWith('and(')) {
        return _logic(p.substring(4, p.length - 1), row, isOr: false);
      }
      if (p.startsWith('or(')) {
        return _logic(p.substring(3, p.length - 1), row, isOr: true);
      }
      final dot = p.indexOf('.');
      return _filter(p.substring(0, dot), p.substring(dot + 1), row);
    });
    return isOr ? results.any((b) => b) : results.every((b) => b);
  }

  static List<String> _splitTopLevel(String s) {
    final out = <String>[];
    var depth = 0;
    var start = 0;
    var quoted = false;
    for (var i = 0; i < s.length; i++) {
      final ch = s[i];
      if (ch == '"') quoted = !quoted;
      if (quoted) continue;
      if (ch == '(') depth++;
      if (ch == ')') depth--;
      if (ch == ',' && depth == 0) {
        out.add(s.substring(start, i));
        start = i + 1;
      }
    }
    out.add(s.substring(start));
    return out;
  }

  /// `op.value` against a column.
  bool _filter(String column, String spec, Map<String, Object?> row) {
    final dot = spec.indexOf('.');
    final op = spec.substring(0, dot);
    var value = spec.substring(dot + 1);
    if (value.length >= 2 && value.startsWith('"') && value.endsWith('"')) {
      value = value.substring(1, value.length - 1);
    }
    final actual = row[column];
    switch (op) {
      case 'eq':
        return '$actual' == value;
      case 'neq':
        return '$actual' != value;
      case 'gt':
        return actual != null && '$actual'.compareTo(value) > 0;
      case 'gte':
        return actual != null && '$actual'.compareTo(value) >= 0;
      case 'lt':
        return actual != null && '$actual'.compareTo(value) < 0;
      case 'lte':
        return actual != null && '$actual'.compareTo(value) <= 0;
      case 'is':
        return value == 'null' ? actual == null : '$actual' == value;
      case 'not':
        return !_filter(column, value, row);
      default:
        throw UnsupportedError('operator $op');
    }
  }
}
