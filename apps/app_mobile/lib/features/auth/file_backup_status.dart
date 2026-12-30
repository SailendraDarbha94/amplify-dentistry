import 'dart:async';

import 'package:ampdent_mobile/core/clinic_files/clinic_files_providers.dart';
import 'package:ampdent_mobile/core/clinic_files/file_strings.dart';
import 'package:ampdent_ui/ampdent_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Account page: how many photos, signatures and licence scans are still
/// only on this phone. Before a phone is reset or handed on, this must read
/// [FileStrings.allCopied].
class FileBackupStatus extends ConsumerStatefulWidget {
  /// Creates the lines.
  const FileBackupStatus({super.key});

  @override
  ConsumerState<FileBackupStatus> createState() => _FileBackupStatusState();
}

class _FileBackupStatusState extends ConsumerState<FileBackupStatus> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(ref.read(fileBackupProvider.notifier).refresh());
    });
  }

  @override
  Widget build(BuildContext context) {
    // Without storage (not linked yet) the count would never go down; the
    // sync status above says what is missing.
    if (ref.watch(remoteFileStoreProvider) == null) {
      return const SizedBox.shrink();
    }
    final state = ref.watch(fileBackupProvider);
    final last = state.last;
    final stopped = FileStrings.stopped(last?.stoppedBy);
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LabeledValue(
          key: const ValueKey('account-files'),
          label: FileStrings.title,
          value: state.isRunning
              ? FileStrings.copying(state.position, state.total)
              : last == null
              ? FileStrings.checking
              : last.onlyHere > 0
              ? FileStrings.waiting(last.onlyHere)
              : FileStrings.allCopied,
        ),
        if (last != null && last.photosKeptHere > 0)
          Text(
            FileStrings.photosKeptHere(last.photosKeptHere),
            style: theme.textTheme.bodySmall,
          ),
        if (stopped != null)
          Text(
            stopped,
            key: const ValueKey('account-files-stopped'),
            style: TextStyle(color: theme.colorScheme.error),
          ),
        if (last != null && last.refused > 0)
          ListTile(
            key: const ValueKey('account-files-refused'),
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.warning_amber_outlined),
            title: Text(FileStrings.refused(last.refused)),
            subtitle: const Text(FileStrings.refusedHelp),
            onTap: state.isRunning
                ? null
                : () => unawaited(
                    ref.read(fileBackupProvider.notifier).retryRefused(),
                  ),
          ),
      ],
    );
  }
}
