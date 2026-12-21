import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/utils/snack.dart';
import '../data/service_status.dart';
import '../models/account.dart';

/// The notice a shop sees when its service ends within 7 days or is locked
/// (DAS-236): two lines and an "Email sales" link. On Home (above Verify
/// email) and Capture only. Not dismissible: it goes when the server stops
/// sending it. Amber is "ending soon", slate-blue is "locked", never red.
class ServiceBanner extends StatelessWidget {
  /// Capture says what happens to photos taken while locked.
  final bool captureNote;
  final EdgeInsetsGeometry margin;
  const ServiceBanner({super.key, this.captureNote = false, this.margin = const EdgeInsets.only(bottom: 8)});

  static const _months = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'];

  /// "28 December" in the shop's own time zone, or null with no end date.
  static String? endDay(DateTime? endsAt) {
    if (endsAt == null) return null;
    final d = endsAt.toLocal();
    return '${d.day} ${_months[d.month - 1]}';
  }

  /// The bold lead and the rest of the sentence, as the contract words them.
  static (String, String) words(ServiceInfo info, String kind) {
    if (kind == 'lock') return ('Subscription expired.', ' Please renew by contacting sales at ${info.contact}.');
    final day = endDay(info.endsAt);
    final lead = info.daysLeft == 0 ? 'Your service ends today.' : (day == null ? 'Your service is ending soon.' : 'Your service ends on $day.');
    return (lead, ' Please contact ${info.contact} to renew.');
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: ServiceStatus.instance,
      builder: (context, _) {
        final kind = ServiceStatus.instance.bannerKind;
        if (kind == null) return const SizedBox.shrink();
        final info = ServiceStatus.instance.info;
        final (lead, rest) = words(info, kind);
        final soon = kind == 'soon';
        final dark = Theme.of(context).brightness == Brightness.dark;
        final Color bg = soon ? (dark ? const Color(0xFF4A3A12) : const Color(0xFFFFF1CC)) : (dark ? const Color(0xFF26364D) : const Color(0xFFDDE8F6));
        final Color fg = soon ? (dark ? const Color(0xFFFFE9B0) : const Color(0xFF5C4308)) : (dark ? const Color(0xFFD6E4F7) : const Color(0xFF1F3A5F));
        return Container(
          key: const Key('service-banner'),
          margin: margin,
          padding: const EdgeInsets.fromLTRB(12, 8, 8, 4),
          decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(12)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Padding(padding: const EdgeInsets.only(top: 2, right: 8), child: Icon(soon ? Icons.schedule : Icons.lock_outline, color: fg, size: 18)),
              Expanded(
                child: Text.rich(
                  TextSpan(children: [TextSpan(text: lead, style: const TextStyle(fontWeight: FontWeight.w700)), TextSpan(text: rest)]),
                  style: TextStyle(color: fg, fontSize: 13, height: 1.3),
                ),
              ),
            ]),
            if (captureNote && !soon)
              Padding(
                padding: const EdgeInsets.fromLTRB(26, 4, 4, 0),
                child: Text('You can still take photos. They are kept safely and read after renewal.', key: const Key('service-capture-note'), style: TextStyle(color: fg, fontSize: 13)),
              ),
            Align(
              alignment: Alignment.centerRight,
              child: EmailSalesButton(color: fg, contact: info.contact),
            ),
          ]),
        );
      },
    );
  }
}

/// A text link that opens a mail to sales. No mail app: the address is said, so
/// it can still be written down.
class EmailSalesButton extends StatelessWidget {
  final Color? color;
  final String contact;
  const EmailSalesButton({super.key, this.color, this.contact = kSalesEmailDefault});

  static const kSalesEmailDefault = 'sales@dastavez.co.in';

  Future<void> _open(BuildContext context) async {
    var opened = false;
    try {
      opened = await launchUrl(Uri(scheme: 'mailto', path: contact), mode: LaunchMode.externalApplication);
    } catch (_) {}
    if (!opened && context.mounted) context.say('Write to us at $contact.');
  }

  @override
  Widget build(BuildContext context) {
    return TextButton(
      key: const Key('email-sales'),
      style: TextButton.styleFrom(foregroundColor: color, visualDensity: VisualDensity.compact, padding: const EdgeInsets.symmetric(horizontal: 8)),
      onPressed: () => _open(context),
      child: const Text('Email sales', style: TextStyle(fontWeight: FontWeight.w700, decoration: TextDecoration.underline)),
    );
  }
}

/// A paid call was refused with 402 `service_locked` (DAS-236): a calm sheet
/// with the server's own sentence, Email sales and OK. Never a logout, and
/// never "voice is off". Shown once at a time.
bool _sheetOpen = false;
Future<void> showServiceLockedSheet(BuildContext context, String message) async {
  if (_sheetOpen) return;
  _sheetOpen = true;
  try {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (c) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            const Icon(Icons.lock_outline, size: 20),
            const SizedBox(width: 8),
            Expanded(child: Text('Subscription expired', style: Theme.of(c).textTheme.titleLarge)),
          ]),
          const SizedBox(height: 8),
          Text(message, key: const Key('service-locked-message'), style: TextStyle(color: Theme.of(c).colorScheme.onSurfaceVariant)),
          const SizedBox(height: 16),
          FilledButton.icon(
            key: const Key('service-sheet-email'),
            onPressed: () {
              final m = ScaffoldMessenger.maybeOf(c);
              launchUrl(Uri(scheme: 'mailto', path: EmailSalesButton.kSalesEmailDefault), mode: LaunchMode.externalApplication).then((ok) {
                if (!ok) m?.showSnackBar(const SnackBar(content: Text('Write to us at ${EmailSalesButton.kSalesEmailDefault}.')));
              }).catchError((_) {});
            },
            icon: const Icon(Icons.mail_outline),
            label: const Text('Email sales'),
          ),
          const SizedBox(height: 8),
          OutlinedButton(key: const Key('service-sheet-ok'), onPressed: () => Navigator.of(c).pop(), child: const Text('OK')),
        ]),
      ),
    );
  } finally {
    _sheetOpen = false;
  }
}
