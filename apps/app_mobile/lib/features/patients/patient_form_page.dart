import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_mobile/core/app_strings.dart';
import 'package:ampdent_mobile/core/providers.dart';
import 'package:ampdent_ui/ampdent_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'patient_form_model.dart';
import 'patient_form_sections.dart';
import 'patient_providers.dart';
import 'same_phone_sheet.dart';

/// Add or edit a patient. With a [patientId] the existing row and latest
/// consents are loaded first.
class PatientFormPage extends ConsumerWidget {
  /// Creates the page; null [patientId] means a new patient.
  const PatientFormPage({super.key, this.patientId});

  /// Patient to edit, or null.
  final String? patientId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final id = patientId;
    if (id == null) {
      return const PatientForm(initial: PatientFormData());
    }
    final patient = ref.watch(patientProvider(id));
    final consents = ref.watch(latestDataConsentsProvider(id));
    if (patient.isLoading || consents.isLoading) {
      return LoadingScaffold(message: context.strings.loading);
    }
    final existing = patient.value;
    if (existing == null) {
      return Scaffold(
        appBar: AppBar(),
        body: ErrorView(message: 'Patient not found'),
      );
    }
    return PatientForm(
      existing: existing,
      initial: PatientFormData.fromPatient(
        existing,
        consents.value ?? const {},
      ),
    );
  }
}

/// A new patient whose form starts filled in, opened by a caller that waits
/// for the saved patient (`context.push<Patient>('/patients/new', extra:)`).
/// dantAI uses it for a dictation about someone who has no file yet.
@immutable
class NewPatientRequest {
  /// Creates the request.
  const NewPatientRequest({required this.initial});

  /// What the form starts with; the user checks and completes it.
  final PatientFormData initial;
}

/// The form proper, pre-filled from [initial].
class PatientForm extends ConsumerStatefulWidget {
  /// Creates the form.
  const PatientForm({
    super.key,
    required this.initial,
    this.existing,
    this.returnSaved = false,
  });

  /// Starting values.
  final PatientFormData initial;

  /// Existing patient when editing.
  final Patient? existing;

  /// Whether saving a new patient hands them back to whoever opened the
  /// form (the route pops with the [Patient]) instead of opening their
  /// page. The same goes for an existing file picked because its phone
  /// number is the one typed ([askAboutSamePhone]).
  final bool returnSaved;

  @override
  ConsumerState<PatientForm> createState() => _PatientFormState();
}

class _PatientFormState extends ConsumerState<PatientForm> {
  static const Logger _log = Logger('patients.form');

  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();
  late final PatientFormControllers _c;
  late DateTime? _dob;
  late Sex _sex;
  late String _language;
  late String _guardianRelation;
  late Map<DataPurpose, bool> _consents;

  /// Whether the optional fields are on the page. A walk-in needs a name, an
  /// age and a mobile number, so a new form starts with those. Once open the
  /// fields stay open: nothing typed is ever hidden, or saved unseen.
  late bool _details;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    final i = widget.initial;
    _c = PatientFormControllers(i);
    _dob = i.dateOfBirth;
    _sex = i.sex;
    _language = i.preferredLanguage;
    _guardianRelation = i.guardianRelation;
    _consents = {
      for (final p in patientFormConsentPurposes) p: i.consents[p] ?? false,
    };
    _details = widget.existing != null || i.hasOptionalDetails;
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  bool get _isMinor => patientIsMinor(
    dateOfBirth: _dob,
    approxAgeYears: _dob == null ? _c.approxAgeValue : null,
    now: ref.read(clockProvider)(),
  );

  /// The guardian's fields are on the page for a patient under 18, with the
  /// other optional fields, and whenever something is typed in them.
  bool get _showGuardian =>
      _details ||
      _isMinor ||
      _guardianRelation.isNotEmpty ||
      _c.guardianName.text.isNotEmpty ||
      _c.guardianPhone.text.isNotEmpty;

  PatientFormData _collect() => PatientFormData(
    firstName: _c.firstName.text,
    lastName: _c.lastName.text,
    phone: _c.phone.text,
    altPhone: _c.altPhone.text,
    email: _c.email.text,
    dateOfBirth: _dob,
    approxAgeYears: _dob == null ? _c.approxAgeValue : null,
    sex: _sex,
    addressLines: [_c.address1.text, _c.address2.text],
    city: _c.city.text,
    pincode: _c.pincode.text,
    abhaNumber: _c.abha.text,
    preferredLanguage: _language,
    guardianName: _c.guardianName.text,
    guardianRelation: _guardianRelation,
    guardianPhone: _c.guardianPhone.text,
    notes: _c.notes.text,
    consents: _consents,
  );

  Future<void> _pickDob() async {
    final now = ref.read(clockProvider)();
    final picked = await showDatePicker(
      context: context,
      initialDate: _dob ?? DateTime(now.year - 30, now.month, now.day),
      firstDate: DateTime(now.year - 120),
      lastDate: now,
      helpText: 'Date of birth',
    );
    if (!mounted || picked == null) return;
    setState(() => _dob = picked);
  }

  Future<void> _save() async {
    final form = _formKey.currentState!;
    if (!form.validate()) return;
    setState(() => _busy = true);
    try {
      if (widget.existing == null) {
        final answer = await askAboutSamePhone(
          context,
          ref,
          phone: _c.phone.text,
        );
        if (answer == null || !mounted) return;
        if (answer.existing case final file?) {
          _openInstead(file);
          return;
        }
      }
      final saver = PatientSaver(
        patients: ref.read(patientRepositoryProvider),
        consents: ref.read(consentRepositoryProvider),
        clinics: ref.read(clinicRepositoryProvider),
        ctx: ref.read(actorContextProvider),
      );
      final saved = await saver.save(
        _collect(),
        existing: widget.existing,
        now: ref.read(clockProvider)(),
      );
      if (!mounted) return;
      if (widget.returnSaved) {
        context.pop(saved);
      } else if (widget.existing == null) {
        // Replace the form with the new patient's page in the stack the user
        // came from (Patients list or Today quick action) so neither tab is
        // left with a stale form on top.
        context.pushReplacement('/patients/${saved.id}');
      } else {
        context.pop();
      }
    } on Object catch (error, stackTrace) {
      _log.error('save failed', error: error, stackTrace: stackTrace);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              error is StateError
                  ? error.message
                  : context.strings.somethingWentWrong,
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Leaves the form for the patient's existing [file]; nothing typed here is
  /// saved.
  void _openInstead(Patient file) {
    if (widget.returnSaved) {
      context.pop(file);
    } else {
      context.pushReplacement('/patients/${file.id}');
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = context.strings;
    final editing = widget.existing != null;
    return Scaffold(
      appBar: AppBar(title: Text(editing ? s.edit : s.newPatient)),
      body: Form(
        key: _formKey,
        child: ListView(
          padding: AppSpacing.screenPadding,
          children: [
            PatientIdentitySection(
              c: _c,
              dateOfBirth: _dob,
              onPickDateOfBirth: _pickDob,
              onClearDateOfBirth: () => setState(() => _dob = null),
              sex: _sex,
              onSexChanged: (v) => setState(() => _sex = v),
              onAgeChanged: (_) => setState(() {}),
            ),
            const FormGap(height: AppSpacing.xl),
            PatientContactSection(
              c: _c,
              language: _language,
              onLanguageChanged: (v) => setState(() => _language = v),
              onShowDetails: _details
                  ? null
                  : () => setState(() => _details = true),
            ),
            const FormGap(height: AppSpacing.xl),
            if (_showGuardian) ...[
              PatientGuardianSection(
                c: _c,
                required: _isMinor,
                relation: _guardianRelation,
                onRelationChanged: (v) => setState(() => _guardianRelation = v),
              ),
              const FormGap(height: AppSpacing.xl),
            ],
            PatientConsentSection(
              consents: _consents,
              onChanged: (purpose, granted) =>
                  setState(() => _consents = {..._consents, purpose: granted}),
            ),
            if (_details) ...[
              const FormGap(height: AppSpacing.xl),
              FormSection(
                title: s.notes,
                children: [
                  TextFormField(
                    controller: _c.notes,
                    decoration: const InputDecoration(
                      labelText: 'Front-desk notes',
                      helperText: 'Not clinical; use the case sheet for that',
                    ),
                    maxLines: 3,
                  ),
                ],
              ),
            ],
            const SizedBox(height: AppSpacing.xxl),
          ],
        ),
      ),
      bottomNavigationBar: SafeArea(
        minimum: AppSpacing.screenPadding,
        child: BigActionButton(
          key: const ValueKey('patient-save'),
          label: s.save,
          icon: Icons.check,
          loading: _busy,
          onPressed: _busy ? null : _save,
        ),
      ),
    );
  }
}
