import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../../../app/theme/app_theme.dart';
import '../../../core/api/api_client.dart';
import '../../../core/utils/format.dart';
import '../../../core/widgets/busy_button.dart';
import '../../../core/widgets/inline_message.dart';
import '../data/customer_api.dart';
import '../models/customer.dart';

/// A new prescription for a customer: up to [kMaxRxPhotos] photos and/or a
/// description, a doctor and a date. Pops the saved [Prescription], or null.
class AddPrescriptionScreen extends StatefulWidget {
  final int customerId;

  /// Test hook: stands in for the gallery and camera.
  final Future<List<Uint8List>> Function(ImageSource source, int room)?
      pickPhotos;

  const AddPrescriptionScreen(
      {super.key, required this.customerId, this.pickPhotos});

  @override
  State<AddPrescriptionScreen> createState() => _AddPrescriptionScreenState();
}

class _AddPrescriptionScreenState extends State<AddPrescriptionScreen> {
  final _photos = <Uint8List>[];
  final _description = TextEditingController();
  final _doctor = TextEditingController();
  DateTime? _rxDate;
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _description.dispose();
    _doctor.dispose();
    super.dispose();
  }

  Future<List<Uint8List>> _pick(ImageSource source, int room) async {
    final custom = widget.pickPhotos;
    if (custom != null) return custom(source, room);
    // Downscaled and re-encoded on the phone: five full-size photos is a
    // slow upload on a shop's 4G.
    final files = source == ImageSource.camera
        ? [
            await ImagePicker()
                .pickImage(source: source, imageQuality: 85, maxWidth: 2000)
          ]
        : await ImagePicker()
            .pickMultiImage(imageQuality: 85, maxWidth: 2000, limit: room);
    return [
      for (final f in files)
        if (f != null) await f.readAsBytes(),
    ];
  }

  Future<void> _add(ImageSource source) async {
    final room = kMaxRxPhotos - _photos.length;
    if (room <= 0) {
      return;
    }
    setState(() => _error = null);
    try {
      final picked = await _pick(source, room);
      if (!mounted) {
        return;
      }
      setState(() {
        _photos.addAll(picked.take(room));
        if (picked.length > room) {
          _error = 'At most $kMaxRxPhotos photos. The first $room were added.';
        }
      });
    } catch (e) {
      if (mounted) {
        setState(() => _error = 'Could not read that photo: $e');
      }
    }
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final d = await showDatePicker(
        context: context,
        initialDate: _rxDate ?? now,
        firstDate: DateTime(now.year - 5),
        lastDate: now);
    if (d != null) {
      setState(() => _rxDate = d);
    }
  }

  Future<void> _save() async {
    if (_busy) {
      return;
    }
    if (_photos.isEmpty && _description.text.trim().isEmpty) {
      setState(() => _error = 'Add a photo or a description.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final rx = await ApiClient.instance.addPrescription(
        widget.customerId,
        photos: _photos,
        description: _description.text,
        doctorName: _doctor.text,
        rxDate: isoDate(_rxDate),
      );
      if (mounted) {
        Navigator.of(context).pop(rx);
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = 'Could not save the prescription: $e';
          _busy = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('New prescription')),
      body: ListView(padding: const EdgeInsets.all(Spacing.l), children: [
        Wrap(spacing: Spacing.s, runSpacing: Spacing.s, children: [
          for (var i = 0; i < _photos.length; i++)
            Stack(children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: Image.memory(_photos[i],
                    width: 88, height: 88, fit: BoxFit.cover, cacheWidth: 176),
              ),
              Positioned(
                right: 0,
                top: 0,
                child: IconButton.filledTonal(
                  key: ValueKey('rx-remove-$i'),
                  visualDensity: VisualDensity.compact,
                  iconSize: 16,
                  tooltip: 'Remove photo ${i + 1}',
                  onPressed:
                      _busy ? null : () => setState(() => _photos.removeAt(i)),
                  icon: const Icon(Icons.close),
                ),
              ),
            ]),
        ]),
        if (_photos.length < kMaxRxPhotos) ...[
          const SizedBox(height: Spacing.s),
          Row(children: [
            Expanded(
              child: OutlinedButton.icon(
                key: const ValueKey('rx-camera'),
                onPressed: _busy ? null : () => _add(ImageSource.camera),
                icon: const Icon(Icons.camera_alt_outlined),
                label: const Text('Camera'),
              ),
            ),
            const SizedBox(width: Spacing.s),
            Expanded(
              child: OutlinedButton.icon(
                key: const ValueKey('rx-gallery'),
                onPressed: _busy ? null : () => _add(ImageSource.gallery),
                icon: const Icon(Icons.photo_library_outlined),
                label: Text(_photos.isEmpty
                    ? 'Gallery'
                    : '${_photos.length}/$kMaxRxPhotos'),
              ),
            ),
          ]),
        ],
        const SizedBox(height: Spacing.m),
        TextField(
          key: const ValueKey('rx-description'),
          controller: _description,
          minLines: 2,
          maxLines: 4,
          maxLength: 2000,
          decoration: const InputDecoration(
              labelText: 'Description (optional if there is a photo)'),
        ),
        const SizedBox(height: Spacing.s),
        TextField(
          key: const ValueKey('rx-doctor'),
          controller: _doctor,
          maxLength: 200,
          textCapitalization: TextCapitalization.words,
          decoration: const InputDecoration(
              labelText: 'Doctor (optional)',
              hintText: "Doctor's name",
              counterText: ''),
        ),
        const SizedBox(height: Spacing.s),
        OutlinedButton.icon(
          key: const ValueKey('rx-date'),
          onPressed: _busy ? null : _pickDate,
          icon: const Icon(Icons.event),
          label: Text(_rxDate == null
              ? 'Date on the prescription (optional)'
              : shortDate(_rxDate!)),
        ),
        ErrorText(_error),
        const SizedBox(height: Spacing.l),
        BusyFilledButton(
            busy: _busy, onPressed: _save, label: 'Save prescription'),
      ]),
    );
  }
}
