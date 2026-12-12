import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../../localization/app_strings.dart';
import '../../state/reader_controller.dart';

class LibraryStartupView extends StatefulWidget {
  const LibraryStartupView({super.key, required this.controller});

  final ReaderController controller;

  @override
  State<LibraryStartupView> createState() => _LibraryStartupViewState();
}

class _LibraryStartupViewState extends State<LibraryStartupView> {
  bool _busy = false;
  String? _message;

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      await action();
    } catch (error) {
      if (mounted) setState(() => _message = error.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _export() async {
    final bytes = await widget.controller.exportRawLibrary();
    final saved = await FilePicker.platform.saveFile(
      fileName: 'resonance-library.zip',
      bytes: bytes,
    );
    if (mounted && saved != null) {
      setState(() => _message = AppStrings.of(context).libraryFilesExported);
    }
  }

  Future<void> _restore() async {
    final result = await FilePicker.platform.pickFiles(withData: true);
    if (!mounted || result == null) return;
    final file = result.files.single;
    final strings = AppStrings.of(context);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(strings.restoreLibraryBackup),
        content: Text(strings.confirmLibraryRestore(file.name)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(strings.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(strings.restoreLibraryBackup),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) {
      final bytes = file.bytes ?? await file.xFile.readAsBytes();
      if (mounted) await widget.controller.restoreLibraryBackup(bytes);
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final strings = AppStrings.of(context);
    final recovery =
        controller.startupState == LibraryStartupState.recoveryRequired;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 540),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (recovery) ...[
                    Text(
                      strings.libraryRecovery,
                      style: Theme.of(context).textTheme.headlineSmall,
                    ),
                    const SizedBox(height: 12),
                    SelectableText(controller.startupError ?? ''),
                    const SizedBox(height: 12),
                    Text(strings.libraryRecoveryHint),
                    const SizedBox(height: 20),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        FilledButton(
                          onPressed: _busy
                              ? null
                              : () => _run(controller.initialize),
                          child: Text(strings.retryLibrary),
                        ),
                        OutlinedButton(
                          onPressed: _busy ? null : () => _run(_export),
                          child: Text(strings.exportLibraryFiles),
                        ),
                        OutlinedButton(
                          onPressed: _busy ? null : () => _run(_restore),
                          child: Text(strings.restoreLibraryBackup),
                        ),
                      ],
                    ),
                    if (_message != null) SelectableText(_message!),
                  ] else ...[
                    const CircularProgressIndicator(),
                    const SizedBox(height: 12),
                    Text(
                      controller.startupState == LibraryStartupState.migrating
                          ? strings.preparingLibrary
                          : strings.loadingLibrary,
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
