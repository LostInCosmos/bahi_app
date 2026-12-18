import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../app/theme/app_theme.dart';
import '../../../core/utils/share_file.dart';
import '../../../core/utils/snack.dart';

/// What the share carries (DAS-230): no link, no reward, only the code.
String referralShareText(String code) =>
    'Join Dastavez, the billing app for medicine shops. Use my code $code when you sign up.';

/// The shop's own referral code on the Account screen (DAS-230): the code,
/// Copy, and Share on WhatsApp. No count, no reward.
class ReferralCard extends StatelessWidget {
  final String code;
  const ReferralCard({super.key, required this.code});

  Future<void> _whatsApp(BuildContext context) async {
    final text = referralShareText(code);
    final origin = shareOrigin(context);
    final opened = await launchUrl(
      Uri.parse('https://wa.me/?text=${Uri.encodeComponent(text)}'),
      mode: LaunchMode.externalApplication,
    );
    // No WhatsApp and no browser: the system share sheet still carries it.
    if (!opened) await SharePlus.instance.share(ShareParams(text: text, sharePositionOrigin: origin));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Your referral code', style: theme.textTheme.titleMedium),
        const SizedBox(height: Spacing.s),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(Spacing.l),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('Share this code with another shop. They enter it when they sign up.',
                    style: theme.textTheme.bodyMedium),
                const SizedBox(height: Spacing.m),
                Center(
                  child: SelectableText(
                    code,
                    key: const ValueKey('referral-own-code'),
                    style: theme.textTheme.headlineMedium?.copyWith(letterSpacing: 2, fontWeight: FontWeight.w700),
                  ),
                ),
                const SizedBox(height: Spacing.m),
                Wrap(
                  spacing: Spacing.m,
                  runSpacing: Spacing.s,
                  alignment: WrapAlignment.center,
                  children: [
                    OutlinedButton.icon(
                      key: const ValueKey('referral-copy'),
                      onPressed: () async {
                        await Clipboard.setData(ClipboardData(text: code));
                        if (context.mounted) context.say('Code copied');
                      },
                      icon: const Icon(Icons.copy_rounded, size: 18),
                      label: const Text('Copy'),
                    ),
                    Builder(
                      builder: (anchor) => FilledButton.icon(
                        key: const ValueKey('referral-share'),
                        onPressed: () => _whatsApp(anchor),
                        icon: const Icon(Icons.share_rounded, size: 18),
                        label: const Text('Share on WhatsApp'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
