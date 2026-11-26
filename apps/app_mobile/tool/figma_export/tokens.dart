/// The theme as data: colours, type scale, spacing and radii, which
/// `figma/setup.js` turns into Figma variables and text styles.
library;

import 'dart:convert';
import 'dart:io';

import 'package:ampdent_ui/ampdent_ui.dart';
import 'package:flutter/material.dart';

import 'harness.dart' show outDir;

String _hex(Color c) =>
    '#${c.toARGB32().toRadixString(16).padLeft(8, '0').substring(2).toUpperCase()}';

/// Writes `tokens.json`.
void writeTokens() {
  Map<String, Object?> theme(ThemeData raw) {
    // The sizes come from the script's type geometry, merged in the way
    // Theme.of does.
    final t = ThemeData.localize(
      raw,
      raw.typography.geometryThemeFor(ScriptCategory.englishLike),
    );
    final s = t.colorScheme;
    final a = t.extension<AppColors>()!;
    final tt = t.textTheme;
    Map<String, Object?> style(TextStyle? x) => {
      'size': x?.fontSize,
      'weight': x?.fontWeight?.value,
      'height': x?.height,
      'spacing': x?.letterSpacing,
    };
    return {
      'scheme': {
        'primary': _hex(s.primary),
        'onPrimary': _hex(s.onPrimary),
        'primaryContainer': _hex(s.primaryContainer),
        'onPrimaryContainer': _hex(s.onPrimaryContainer),
        'secondary': _hex(s.secondary),
        'onSecondary': _hex(s.onSecondary),
        'secondaryContainer': _hex(s.secondaryContainer),
        'onSecondaryContainer': _hex(s.onSecondaryContainer),
        'tertiary': _hex(s.tertiary),
        'onTertiary': _hex(s.onTertiary),
        'tertiaryContainer': _hex(s.tertiaryContainer),
        'onTertiaryContainer': _hex(s.onTertiaryContainer),
        'error': _hex(s.error),
        'onError': _hex(s.onError),
        'errorContainer': _hex(s.errorContainer),
        'onErrorContainer': _hex(s.onErrorContainer),
        'surface': _hex(s.surface),
        'onSurface': _hex(s.onSurface),
        'onSurfaceVariant': _hex(s.onSurfaceVariant),
        'surfaceContainerLowest': _hex(s.surfaceContainerLowest),
        'surfaceContainerLow': _hex(s.surfaceContainerLow),
        'surfaceContainer': _hex(s.surfaceContainer),
        'surfaceContainerHigh': _hex(s.surfaceContainerHigh),
        'surfaceContainerHighest': _hex(s.surfaceContainerHighest),
        'outline': _hex(s.outline),
        'outlineVariant': _hex(s.outlineVariant),
        'inverseSurface': _hex(s.inverseSurface),
        'onInverseSurface': _hex(s.onInverseSurface),
        'inversePrimary': _hex(s.inversePrimary),
      },
      'semantic': {
        'success': _hex(a.success),
        'warning': _hex(a.warning),
        'danger': _hex(a.danger),
        'info': _hex(a.info),
        'planned': _hex(a.planned),
        'completed': _hex(a.completed),
        'caries': _hex(a.caries),
        'existing': _hex(a.existing),
      },
      'text': {
        'displaySmall': style(tt.displaySmall),
        'headlineMedium': style(tt.headlineMedium),
        'headlineSmall': style(tt.headlineSmall),
        'titleLarge': style(tt.titleLarge),
        'titleMedium': style(tt.titleMedium),
        'titleSmall': style(tt.titleSmall),
        'bodyLarge': style(tt.bodyLarge),
        'bodyMedium': style(tt.bodyMedium),
        'bodySmall': style(tt.bodySmall),
        'labelLarge': style(tt.labelLarge),
        'labelMedium': style(tt.labelMedium),
        'labelSmall': style(tt.labelSmall),
      },
    };
  }

  File('$outDir/tokens.json')
    ..createSync(recursive: true)
    ..writeAsStringSync(
      const JsonEncoder.withIndent(' ').convert({
        'seed': _hex(AppTheme.seed),
        'light': theme(AppTheme.light()),
        'dark': theme(AppTheme.dark()),
        'spacing': {
          'xs': AppSpacing.xs,
          'sm': AppSpacing.sm,
          'md': AppSpacing.md,
          'lg': AppSpacing.lg,
          'xl': AppSpacing.xl,
          'xxl': AppSpacing.xxl,
          'minTapTarget': AppSpacing.minTapTarget,
          'bigButtonHeight': AppSpacing.bigButtonHeight,
        },
        'radii': {
          'sm': AppRadii.sm,
          'md': AppRadii.md,
          'lg': AppRadii.lg,
          'pill': AppRadii.pill,
        },
      }),
    );
}
