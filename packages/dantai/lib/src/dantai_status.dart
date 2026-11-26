import 'package:meta/meta.dart';

int _int(Object? value) => value is num ? value.toInt() : 0;

/// What one member used in a month. dantAI is an add-on charged by use, so
/// these are the figures a bill is worked out from: dictations, speech sent
/// for recognition and drafts written.
@immutable
class MemberUsage {
  /// Creates a usage row.
  const MemberUsage({
    required this.memberId,
    required this.name,
    this.sessions = 0,
    this.speechSeconds = 0,
    this.drafts = 0,
    this.inputTokens = 0,
    this.outputTokens = 0,
  });

  /// Parses one row of `get_dantai_status`.
  factory MemberUsage.fromJson(Map<String, Object?> json) => MemberUsage(
    memberId: '${json['memberId'] ?? ''}',
    name: '${json['name'] ?? ''}',
    sessions: _int(json['sessions']),
    speechSeconds: _int(json['speechSeconds']),
    drafts: _int(json['drafts']),
    inputTokens: _int(json['inputTokens']),
    outputTokens: _int(json['outputTokens']),
  );

  /// Clinic member.
  final String memberId;

  /// Display name.
  final String name;

  /// Dictations started.
  final int sessions;

  /// Seconds of speech sent for recognition.
  final int speechSeconds;

  /// Drafts written.
  final int drafts;

  /// Language-model input tokens.
  final int inputTokens;

  /// Language-model output tokens.
  final int outputTokens;
}

/// The clinic's dantAI add-on: whether it is switched on, and this month's
/// use. Read from the server (`get_dantai_status`); the phone keeps no
/// meter of its own.
@immutable
class DantaiStatus {
  /// Creates a status.
  const DantaiStatus({
    required this.enabled,
    this.month = '',
    this.members = const [],
  });

  /// The add-on is off and nothing was used.
  static const DantaiStatus off = DantaiStatus(enabled: false);

  /// Parses the RPC's jsonb.
  factory DantaiStatus.fromJson(Map<String, Object?> json) {
    final members = json['members'];
    return DantaiStatus(
      enabled: json['enabled'] == true,
      month: '${json['month'] ?? ''}',
      members: [
        if (members is List)
          for (final m in members)
            if (m is Map) MemberUsage.fromJson(m.cast<String, Object?>()),
      ],
    );
  }

  /// Whether the add-on is switched on for the clinic.
  final bool enabled;

  /// The month the usage covers, `YYYY-MM` in Indian time.
  final String month;

  /// Usage by member: every member's for the owner, the caller's own
  /// otherwise.
  final List<MemberUsage> members;

  /// Dictations this month.
  int get sessions => members.fold(0, (sum, m) => sum + m.sessions);

  /// Seconds of speech this month.
  int get speechSeconds => members.fold(0, (sum, m) => sum + m.speechSeconds);

  /// Drafts this month.
  int get drafts => members.fold(0, (sum, m) => sum + m.drafts);
}
