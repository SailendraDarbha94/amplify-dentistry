import 'package:ampdent_mobile/core/app_strings.dart';
import 'package:ampdent_mobile/features/compliance/licence_document_store.dart';
import 'package:ampdent_mobile/features/compliance/licence_form_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';

void main() {
  testWidgets('a scan the store refuses says so and attaches nothing', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LicenceFormSheet(
            clinicId: 'c1',
            documents: _RefusingDocuments(),
          ),
        ),
      ),
    );
    final attach = find.byKey(const ValueKey('licence-attach'));

    await tester.ensureVisible(attach);
    await tester.tap(attach);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Choose from gallery'));
    await tester.pumpAndSettle();

    expect(find.text(MobileStrings.documentNotAttached), findsOneWidget);
    expect(find.text('Attach document photo'), findsOneWidget);
    expect(
      tester.widget<ButtonStyleButton>(attach).onPressed,
      isNotNull,
      reason: 'ready to try again',
    );
  });
}

/// Refuses every image, as the store does anything but a JPEG or PNG.
class _RefusingDocuments extends LicenceDocumentStore {
  @override
  Future<String?> pickAndStore(
    ImageSource source, {
    required String licenceId,
  }) async => throw const FormatException('not a JPEG or PNG');
}
