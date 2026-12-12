import 'dart:async';

import 'package:flutter/material.dart';

import '../../../app/theme/app_theme.dart';
import '../../../core/api/api_client.dart';
import '../../../core/widgets/busy_button.dart';
import '../data/invoice_api.dart';

/// DAS-223 (the web's RenameLineSheet): the sheet a shop uses to correct one
/// medicine's name on a saved bill. Only the name changes. It stays open with
/// the typed name when the server refuses (under review, too long, offline).
/// While our team is checking the bill (409) the only button left is Close.
class RenameLineSheet extends StatefulWidget {
  final String name;

  /// Saves the trimmed name; throws what the server refused with.
  final Future<void> Function(String name) onSave;

  /// Master names for what is typed (DAS-224). Defaults to the server's
  /// GET /catalog/suggest; a test passes its own.
  final Future<List<String>> Function(String q)? suggest;

  const RenameLineSheet({super.key, required this.name, required this.onSave, this.suggest});

  @override
  State<RenameLineSheet> createState() => _RenameLineSheetState();
}

class _RenameLineSheetState extends State<RenameLineSheet> {
  late final _controller = TextEditingController(text: widget.name);
  bool _busy = false;
  bool _refused = false;
  String? _error;

  // The name the line had is shown red until the shop types in the field.
  bool _typed = false;

  // Master names for what is typed: asked 250 ms after the last keystroke, an
  // older answer never replaces a newer one, and a refusal or an error shows
  // nothing (the field is free text either way).
  static const _wait = Duration(milliseconds: 250);
  Timer? _timer;
  var _asked = 0;
  List<String> _suggestions = const [];
  bool _noMatch = false;

  void _typedIn(String text) {
    final q = text.trim();
    _timer?.cancel();
    _asked++;
    if (q.length < 2) {
      _suggestions = const [];
      _noMatch = false;
      return;
    }
    final mine = _asked;
    _timer = Timer(_wait, () async {
      List<String> names;
      try {
        names = await (widget.suggest ?? ApiClient.instance.suggestMedicineNames)(q);
      } catch (_) {
        names = const [];
        if (mounted && mine == _asked) {
          setState(() {
            _suggestions = const [];
            _noMatch = false;
          });
        }
        return;
      }
      if (!mounted || mine != _asked) {
        return;
      }
      setState(() {
        _suggestions = names;
        _noMatch = names.isEmpty;
      });
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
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
              style: _typed ? null : TextStyle(color: Theme.of(context).colorScheme.error),
              onChanged: (text) => setState(() {
                _typed = true;
                _error = _refused ? _error : null;
                _typedIn(text);
              }),
              onSubmitted: (_) => _save(),
              decoration: InputDecoration(
                counterText: '',
                errorText: _error,
                errorMaxLines: 4,
              ),
            ),
            if (!_refused && _suggestions.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: Spacing.xs),
                child: Material(
                key: const ValueKey('rename-suggestions'),
                color: Theme.of(context).colorScheme.surfaceContainerLowest,
                borderRadius: BorderRadius.circular(AppRadius.chip),
                clipBehavior: Clip.antiAlias,
                child: Column(children: [
                  for (var i = 0; i < _suggestions.length; i++)
                    ListTile(
                      key: ValueKey('rename-suggestion-$i'),
                      dense: true,
                      title: Text(_suggestions[i]),
                      onTap: () => setState(() {
                        _controller.value = TextEditingValue(
                            text: _suggestions[i],
                            selection: TextSelection.collapsed(offset: _suggestions[i].length));
                        _typed = true;
                        _suggestions = const [];
                        _noMatch = false;
                        _asked++;
                      }),
                    ),
                ]),
              )),
            if (!_refused && _noMatch && _error == null)
              Padding(
                padding: const EdgeInsets.only(top: Spacing.xs, left: Spacing.s),
                child: Text('No match. You can still save it as typed.',
                    key: const ValueKey('rename-no-match'),
                    style: Theme.of(context).textTheme.bodySmall),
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
