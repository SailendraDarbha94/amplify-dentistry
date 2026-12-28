/// What a column of an old patient list can hold.
enum ImportField {
  /// Full name; the first word becomes the first name.
  name('Name', ['name', 'patient name', 'patient', 'full name']),

  /// First name, in a list that keeps the two apart.
  firstName('First name', ['first name', 'fname', 'given name']),

  /// Last name.
  lastName('Last name', ['last name', 'surname', 'lname', 'family name']),

  /// Mobile number; a second one in the cell becomes the other number.
  phone('Mobile number', [
    'phone',
    'phone no',
    'phone number',
    'mobile',
    'mobile no',
    'mobile number',
    'contact',
    'contact no',
    'contact number',
    'cell',
    'whatsapp',
    'whatsapp no',
    'whatsapp number',
    'ph',
    'ph no',
    'mob',
    'mob no',
  ]),

  /// Second number.
  altPhone('Other number', [
    'alternate phone',
    'alternate number',
    'alternate mobile',
    'alt phone',
    'phone 2',
    'mobile 2',
    'secondary phone',
  ]),

  /// Age in years, perhaps with the sex: `35/M`.
  age('Age', ['age', 'age sex', 'age gender', 'age years', 'age yrs']),

  /// Date of birth.
  dateOfBirth('Date of birth', ['date of birth', 'dob', 'birth date', 'd o b']),

  /// Sex.
  sex('Sex', ['sex', 'gender', 'm f']),

  /// Email.
  email('Email', ['email', 'e mail', 'email id', 'email address', 'mail id']),

  /// Street address.
  address('Address', ['address', 'residence', 'area', 'locality']),

  /// City.
  city('City', ['city', 'town', 'place']),

  /// PIN code.
  pincode('PIN code', ['pin', 'pincode', 'pin code', 'postal code', 'zip']),

  /// Guardian of a child.
  guardianName('Guardian', [
    'guardian',
    'guardian name',
    'parent',
    'parent name',
    'father name',
    'fathers name',
    'mother name',
  ]),

  /// Guardian's mobile.
  guardianPhone('Guardian mobile', [
    'guardian phone',
    'guardian mobile',
    'parent phone',
    'parent mobile',
  ]),

  /// Number of the paper file or the old software; kept in the notes.
  oldNumber('Old file number', [
    'file no',
    'file number',
    'patient id',
    'patient no',
    'patient number',
    'reg no',
    'registration no',
    'registration number',
    'opd no',
    'case no',
    'card no',
    'id',
    'uhid',
    'mrn',
  ]),

  /// Day of the first visit; the age counts from it.
  registeredOn('First visit', [
    'first visit',
    'registered on',
    'registration date',
    'reg date',
    'date of registration',
    'date',
    'visit date',
    'created on',
    'created at',
  ]),

  /// What the patient still owes.
  dues('Old dues', [
    'due',
    'dues',
    'balance',
    'balance due',
    'pending',
    'pending amount',
    'outstanding',
    'amount due',
  ]),

  /// Anything else worth keeping.
  notes('Notes', ['notes', 'note', 'remarks', 'remark', 'comments']);

  const ImportField(this.label, this.headings);

  /// Shown when choosing what a column holds.
  final String label;

  /// Headings that mean this field, as [plainHeading] writes them.
  final List<String> headings;
}

/// A heading in lower case with only letters, digits and single spaces.
String plainHeading(String heading) => heading
    .toLowerCase()
    .replaceAll("'", '')
    .replaceAll(RegExp('[^a-z0-9]+'), ' ')
    .trim();

/// What each column of [headings] holds, null where none of the known
/// headings match. No field is given twice: the first column wins.
List<ImportField?> guessFields(List<String> headings) {
  final free = ImportField.values.toSet();
  return [
    for (final heading in headings.map(plainHeading))
      switch (free.where((f) => f.headings.contains(heading)).firstOrNull) {
        final field? when free.remove(field) => field,
        _ => null,
      },
  ];
}
