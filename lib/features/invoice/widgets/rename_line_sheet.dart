import 'package:flutter/material.dart';

import '../../../app/theme/app_theme.dart';
import '../../../core/api/api_client.dart';
import '../../../core/widgets/busy_button.dart';

/// DAS-223 (the web's RenameLineSheet): the sheet a shop uses to correct one
/// medicine's name on a saved bill. Only the name changes. It stays open with
/// the typed name when the server refuses (under review, too long, offline).
/// While our team is checking the bill (409) the only button left is Close.
class RenameLineSheet extends StatefulWidget {
  final String name;

  /// Saves the trimmed name; throws what the server refused with.
  final Future<void> Function(String name) onSave;

  const RenameLineSheet({super.key, required this.name, required this.onSave});

  @override
  State<RenameLineSheet> createState() => _RenameLineSheetState();
}

class _RenameLineSheetState extends State<RenameLineSheet> {
  late final _controller = TextEditingController(text: widget.name);
  bool _busy = false;
  bool _refused = false;
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_busy) {
      return;
    }
    final name = _controller.text.trim();
    if (name.isEmpty) {
      setState(() => _error = 'Type a name to save.');
      return;
    }
    // Nothing changed: no request.
    if (name == widget.name) {
      Navigator.of(context).pop();
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.onSave(name);
      if (mounted) {
        Navigator.of(context).pop();
      }
    } on ApiException catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _refused = e.statusCode == 409;
          _error = e.message;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = 'Could not save: $e';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final empty = _controller.text.trim().isEmpty;
    return Padding(
      padding: EdgeInsets.fromLTRB(Spacing.l, Spacing.s, Spacing.l,
          Spacing.l + MediaQuery.of(context).viewInsets.bottom),
      child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Medicine name',
                style: Theme.of(context).textTheme.headlineSmall),
            const SizedBox(height: Spacing.m),
            TextField(
              key: const ValueKey('rename-name'),
              controller: _controller,
              autofocus: true,
              maxLength: 200,
              enabled: !_busy,
              textCapitalization: TextCapitalization.characters,
              onChanged: (_) =>
                  setState(() => _error = _refused ? _error : null),
              onSubmitted: (_) => _save(),
              decoration: InputDecoration(
                counterText: '',
                errorText: _error,
                errorMaxLines: 4,
                helperMaxLines: 4,
                helperText:
                    'Only the name changes. Quantity, rate and stock stay as they are. '
                    'If it matches a medicine in our list, it is joined to it.',
              ),
            ),
            const SizedBox(height: Spacing.m),
            Row(mainAxisAlignment: MainAxisAlignment.end, children: [
              if (!_refused)
                TextButton(
                  key: const ValueKey('rename-cancel'),
                  onPressed: _busy ? null : () => Navigator.of(context).pop(),
                  child: const Text('Cancel'),
                ),
              const SizedBox(width: Spacing.s),
              if (_refused)
                FilledButton(
                  key: const ValueKey('rename-close'),
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('Close'),
                )
              else
                BusyFilledButton(
                  key: const ValueKey('rename-save'),
                  busy: _busy,
                  onPressed: empty ? null : _save,
                  label: 'Save name',
                ),
            ]),
          ]),
    );
  }
}
