import 'package:ampdent_data/ampdent_data.dart';
import 'package:ampdent_mobile/core/link_rules.dart';
import 'package:flutter_test/flutter_test.dart';

/// The rules for a clinic link this phone already holds (link_rules.dart).
void main() {
  final at = DateTime.utc(2026, 11, 1);
  ClinicLink link({String? userId = 'user-1'}) => ClinicLink(
    clinicId: 'clinic-1',
    memberId: 'member-1',
    mode: ClinicLinkMode.pushedLocal,
    linkedAt: at,
    userId: userId,
  );
  RemoteMembership membership(String clinicId, String memberId) =>
      RemoteMembership(
        clinicId: clinicId,
        memberId: memberId,
        role: 'receptionist',
        displayName: 'Clinic',
      );

  LinkStep decide({
    ClinicLink? l,
    String userId = 'user-1',
    List<RemoteMembership>? memberships,
    bool appStart = false,
  }) => decideExistingLink(
    link: l ?? link(),
    userId: userId,
    memberships: memberships,
    appStart: appStart,
  );

  test('the link account without a listing keeps the link', () {
    expect(decide(), isA<KeepLink>());
    expect(decide(appStart: true), isA<KeepLink>());
  });

  test('an older link without a listing: kept only at app start', () {
    expect(decide(l: link(userId: null), appStart: true), isA<KeepLink>());
    expect(decide(l: link(userId: null)), isA<CheckFailed>());
  });

  test('an older link an unchecked account signed in on is never kept '
      'without a listing', () {
    final unchecked = link(userId: ClinicLink.unchecked);
    expect(decide(l: unchecked, appStart: true), isA<CheckFailed>());
    expect(decide(l: unchecked), isA<CheckFailed>());
    expect(
      decide(l: unchecked, memberships: [membership('clinic-1', 'member-1')]),
      isA<RecordUser>(),
    );
  });

  test('another account without a listing is never trusted', () {
    expect(decide(userId: 'user-2'), isA<CheckFailed>());
    expect(decide(userId: 'user-2', appStart: true), isA<CheckFailed>());
  });

  test('the same member keeps the link; the account is recorded when new', () {
    final same = [membership('clinic-1', 'member-1')];
    expect(decide(memberships: same), isA<KeepLink>());
    expect(decide(l: link(userId: null), memberships: same), isA<RecordUser>());
    expect(decide(userId: 'user-2', memberships: same), isA<RecordUser>());
  });

  test('another member of the clinic switches', () {
    final step = decide(
      userId: 'user-2',
      memberships: [
        membership('clinic-9', 'member-9'),
        membership('clinic-1', 'member-2'),
      ],
    );
    expect(step, isA<SwitchAccount>());
    expect((step as SwitchAccount).membership.memberId, 'member-2');
  });

  test('no membership of the linked clinic: not a member', () {
    final elsewhere = [membership('clinic-9', 'member-9')];
    final step = decide(userId: 'user-3', memberships: elsewhere);
    expect(step, isA<NotAMember>());
    expect((step as NotAMember).others, elsewhere);
    expect(decide(memberships: const []), isA<NotAMember>());
  });
}
