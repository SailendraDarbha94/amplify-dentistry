import 'package:ampdent_data/ampdent_data.dart';
import 'package:flutter_test/flutter_test.dart';

import 'sync_helpers.dart';

void main() {
  group('linker', () {
    test('lists the memberships of the signed-in user', () async {
      final s = await SyncTestEnv.open(link: false, withPatient: false);
      addTearDown(s.close);
      s.fake.seed('clinic_members', {
        'id': 'm-1',
        'clinic_id': 'c-1',
        'user_id': 'user-1',
        'role': 'ownerDentist',
        'display_name': 'Dr. A',
        'is_active': true,
      });
      s.fake.seed('clinic_members', {
        'id': 'm-2',
        'clinic_id': 'c-2',
        'user_id': 'user-1',
        'role': 'associateDentist',
        'display_name': 'Dr. A',
        'is_active': false,
      });
      s.fake.seed('clinic_members', {
        'id': 'm-3',
        'clinic_id': 'c-3',
        'user_id': 'user-2',
        'role': 'ownerDentist',
        'display_name': 'Dr. B',
        'is_active': true,
      });
      final linker = RemoteClinicLinker(client: s.client, db: s.db);
      final list = await linker.listMemberships('user-1');
      expect(list, hasLength(1));
      expect(list.single.clinicId, 'c-1');
      expect(list.single.memberId, 'm-1');
      expect(list.single.role, 'ownerDentist');
      final req = s.fake.requestsFor('clinic_members', method: 'GET').single;
      expect(req.query['user_id'], 'eq.user-1');
      expect(req.query['is_active'], 'eq.true');
      expect(await linker.currentLink(), isNull);
    });

    test('first device pushes the local clinic and owner member', () async {
      final s = await SyncTestEnv.open(link: false, withPatient: false);
      addTearDown(s.close);
      final linker = RemoteClinicLinker(client: s.client, db: s.db);
      final link = await linker.pushLocalClinic(
        localClinicId: clinicId,
        ownerMemberId: dentistId,
        userId: 'user-1',
      );
      expect(link.clinicId, clinicId);
      expect(link.memberId, dentistId);
      expect(link.mode, ClinicLinkMode.pushedLocal);
      final posts = s.fake.requests.where((r) => r.method == 'POST').toList();
      expect(posts.map((r) => r.table), ['clinics', 'clinic_members']);
      // Plain inserts: the server refuses an upsert from a non-member.
      for (final post in posts) {
        expect(post.prefer, isNot(contains('resolution')));
        expect(post.query.containsKey('on_conflict'), isFalse);
      }
      final clinicRow = posts.first.rows.single;
      expect(clinicRow['name'], 'Smile Dental');
      expect(clinicRow.containsKey('created_by'), isFalse);
      expect(clinicRow.containsKey('updated_at'), isFalse);
      final member = posts.last.rows.single;
      expect(member['user_id'], 'user-1');
      expect(member['role'], 'ownerDentist');
      expect(member['registration_number'], 'A-12345');
      expect(await s.state.linkedClinicId(), clinicId);
      final stored = (await linker.currentLink())!;
      expect(stored.memberId, dentistId);
      // The engine now runs; the outbox replay of the same rows is harmless.
      final engine = s.engine();
      await engine.pushPending();
      expect(engine.current.status, SyncStatus.idle);
      expect(s.fake.row('clinic_members', dentistId)!['user_id'], 'user-1');
    });

    test('a link that failed after the clinic insert finishes on the next '
        'try', () async {
      final s = await SyncTestEnv.open(link: false, withPatient: false);
      addTearDown(s.close);
      final linker = RemoteClinicLinker(client: s.client, db: s.db);
      Future<ClinicLink> push() => linker.pushLocalClinic(
        localClinicId: clinicId,
        ownerMemberId: dentistId,
        userId: 'user-1',
      );
      s.fake.rejectTables['clinic_members'] = 403;
      await expectLater(
        push(),
        throwsA(
          isA<SyncFailure>()
              .having((f) => f.table, 'table', 'clinic_members')
              .having((f) => f.isAccessRefusal, 'refused', isTrue),
        ),
      );
      expect(s.fake.row('clinics', clinicId), isNotNull);
      expect(s.fake.rows('clinic_members'), isEmpty);
      expect(await s.state.linkedClinicId(), isNull);

      s.fake.rejectTables.clear();
      final link = await push();
      expect(link.memberId, dentistId);
      expect(s.fake.rows('clinics'), hasLength(1));
      expect(s.fake.row('clinic_members', dentistId)!['user_id'], 'user-1');
      expect(await s.state.linkedClinicId(), clinicId);
    });

    test('an owner member already on the server under another account is '
        'not taken over', () async {
      final s = await SyncTestEnv.open(link: false, withPatient: false);
      addTearDown(s.close);
      s.fake.seed('clinic_members', {
        'id': dentistId,
        'clinic_id': clinicId,
        'user_id': 'user-2',
        'role': 'ownerDentist',
        'display_name': 'Dr. A. Rao',
        'is_active': true,
      });
      final linker = RemoteClinicLinker(client: s.client, db: s.db);
      await expectLater(
        linker.pushLocalClinic(
          localClinicId: clinicId,
          ownerMemberId: dentistId,
          userId: 'user-1',
        ),
        throwsA(isA<SyncFailure>().having((f) => f.isPermanent, 'kept', true)),
      );
      expect(s.fake.row('clinic_members', dentistId)!['user_id'], 'user-2');
      expect(await s.state.linkedClinicId(), isNull);
    });

    test('re-linking an existing membership only records the link', () async {
      final s = await SyncTestEnv.open(link: false, withPatient: false);
      addTearDown(s.close);
      s.fake.seed('clinic_members', {
        'id': dentistId,
        'clinic_id': clinicId,
        'user_id': 'user-1',
        'role': 'ownerDentist',
        'display_name': 'Dr. A. Rao',
        'is_active': true,
      });
      final linker = RemoteClinicLinker(client: s.client, db: s.db);
      await linker.pushLocalClinic(
        localClinicId: clinicId,
        ownerMemberId: dentistId,
        userId: 'user-1',
      );
      expect(s.fake.requests.where((r) => r.method == 'POST'), isEmpty);
      expect(await s.state.linkedClinicId(), clinicId);
    });

    test('refuses to push when the user belongs to another clinic', () async {
      final s = await SyncTestEnv.open(link: false, withPatient: false);
      addTearDown(s.close);
      s.fake.seed('clinic_members', {
        'id': 'm-9',
        'clinic_id': 'other',
        'user_id': 'user-1',
        'role': 'ownerDentist',
        'display_name': 'Dr. A',
        'is_active': true,
      });
      final linker = RemoteClinicLinker(client: s.client, db: s.db);
      await expectLater(
        linker.pushLocalClinic(
          localClinicId: clinicId,
          ownerMemberId: dentistId,
          userId: 'user-1',
        ),
        throwsStateError,
      );
      expect(await s.state.linkedClinicId(), isNull);
    });

    test('second device adopts a remote clinic only when empty', () async {
      final withData = await SyncTestEnv.open(link: false, withPatient: false);
      addTearDown(withData.close);
      const membership = RemoteMembership(
        clinicId: 'remote-clinic',
        memberId: 'remote-member',
        role: 'associateDentist',
        displayName: 'Dr. C',
      );
      final linker = RemoteClinicLinker(
        client: withData.client,
        db: withData.db,
      );
      await expectLater(
        linker.adoptRemoteClinic(membership, userId: 'user-3'),
        throwsStateError,
      );
      expect(await withData.state.linkedClinicId(), isNull);

      final empty = AppDatabase.inMemory();
      addTearDown(empty.close);
      final emptyLinker = RemoteClinicLinker(
        client: withData.client,
        db: empty,
      );
      final link = await emptyLinker.adoptRemoteClinic(
        membership,
        userId: 'user-3',
      );
      expect(link.mode, ClinicLinkMode.adoptedRemote);
      expect(link.clinicId, 'remote-clinic');
      final stored = await DriftSyncStateRepository(empty).linkedClinicId();
      expect(stored, 'remote-clinic');
      final current = (await emptyLinker.currentLink())!;
      expect(current.memberId, 'remote-member');
      expect(current.userId, 'user-3');
    });

    test('the link records the account it was made for', () async {
      final s = await SyncTestEnv.open(link: false, withPatient: false);
      addTearDown(s.close);
      final linker = RemoteClinicLinker(client: s.client, db: s.db);
      final pushed = await linker.pushLocalClinic(
        localClinicId: clinicId,
        ownerMemberId: dentistId,
        userId: 'user-1',
      );
      expect(pushed.userId, 'user-1');
      expect(await s.state.read(SyncStateKeys.linkedUserId), 'user-1');
      // Linking again for an existing membership records the user too.
      await s.state.write(SyncStateKeys.linkedUserId, null);
      await linker.pushLocalClinic(
        localClinicId: clinicId,
        ownerMemberId: dentistId,
        userId: 'user-1',
      );
      expect((await linker.currentLink())!.userId, 'user-1');
    });

    test('a link from an older build has no user; recordUser adds only the '
        'user', () async {
      final s = await SyncTestEnv.open(withPatient: false);
      addTearDown(s.close);
      await s.state.write(SyncStateKeys.linkedMemberId, dentistId);
      await s.state.write(SyncStateKeys.linkMode, 'adoptedRemote');
      await s.state.writeInstant(SyncStateKeys.linkedAt, t0);
      final linker = RemoteClinicLinker(client: s.client, db: s.db);
      final legacy = (await linker.currentLink())!;
      expect(legacy.userId, isNull);
      final recorded = await linker.recordUser(legacy, 'user-1');
      expect(recorded.userId, 'user-1');
      final again = (await linker.currentLink())!;
      expect(again.userId, 'user-1');
      expect(again.memberId, dentistId);
      expect(again.mode, ClinicLinkMode.adoptedRemote);
      expect(again.linkedAt, t0);
      expect(s.fake.requests, isEmpty);
    });

    test('relink re-records the same clinic for another account', () async {
      final s = await SyncTestEnv.open(link: false, withPatient: false);
      addTearDown(s.close);
      final linker = RemoteClinicLinker(client: s.client, db: s.db);
      final first = await linker.pushLocalClinic(
        localClinicId: clinicId,
        ownerMemberId: dentistId,
        userId: 'user-1',
      );
      s.fake.requests.clear();
      const priya = RemoteMembership(
        clinicId: clinicId,
        memberId: 'member-priya',
        role: 'receptionist',
        displayName: 'Priya',
      );
      final relinked = await linker.relink(first, priya, 'user-2');
      expect(relinked.clinicId, clinicId);
      expect(relinked.mode, ClinicLinkMode.pushedLocal);
      expect(relinked.memberId, 'member-priya');
      expect(relinked.userId, 'user-2');
      final stored = (await linker.currentLink())!;
      expect(stored.memberId, 'member-priya');
      expect(stored.userId, 'user-2');
      expect(s.fake.requests, isEmpty);
      const elsewhere = RemoteMembership(
        clinicId: 'other',
        memberId: 'm-9',
        role: 'ownerDentist',
        displayName: 'Dr. X',
      );
      expect(
        () => linker.relink(first, elsewhere, 'user-9'),
        throwsArgumentError,
      );
    });
  });
}
