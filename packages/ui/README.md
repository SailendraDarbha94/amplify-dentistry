# ampdent_ui

Design system for AmpDent: Material 3 theme (teal-blue clinical palette, 48 px
minimum touch targets), semantic `AppColors`, `AppStrings` (English now, Hindi
and Telugu later via `AppStringsScope`) and tap-first shared widgets.

Flutter only; no dependency on other `ampdent_*` packages. `MoneyText` and
`PhoneText` take already-formatted strings so `core` stays out of this package.

```dart
import 'package:ampdent_ui/ampdent_ui.dart';

MaterialApp(theme: AppTheme.light(), darkTheme: AppTheme.dark(), home: ...);
```

## Text on a small phone

Three shortcut tiles or two buttons across a 360 px phone leave a label
little room, and text that does not fit breaks inside a word or ends in an
ellipsis. Two widgets draw it smaller instead:

- `WholeWords(child: Text(...))` for a label that may wrap: lines break only
  between words, and the label shrinks just enough for its longest word.
  `QuickActionTile` uses it.
- `OneLine('...')` for text that must stay whole on one line: a button's
  label, an amount, a phone number. `MoneyText`, `PhoneText` and
  `BigActionButton` use it.

Both leave text that fits exactly as it was. `test/text_fit.dart` finds text
that does not fit (`textFaults`, `smallPhoneFaults`) and loads the phone's
font for a test (`loadRoboto`); the app's `test/small_phone_text_test.dart`
runs it over every screen.

Tests: `cd packages/ui && flutter test`. Regenerate the sample-screen golden
with `flutter test --update-goldens test/golden/`, on macOS: it is compared
only there (`test/flutter_test_config.dart`); CI does so in its macOS job.
