library;

import '../../../core/config/business_types.dart';
import '../../../core/config/legal_documents.dart';
import '../../../core/utils/json.dart';

class AccountInfo {
  final String tenantName;
  final String? gstin;
  final String? address;
  final String email;
  final String businessType;

  /// Printed on the shop's bills (DAS-121); null when not set, and from a
  /// server older than the fields. [phone] comes back as its 10 digits.
  final String? dlNo;
  final String? phone;

  /// Whether the admin has voice switched on for this shop (DAS-112); null
  /// from a server older than the switch, which leaves voice as it is.
  final bool? voiceEnabled;

  /// Where the shop stands on the legal documents (DAS-104); null from a
  /// server older than the field, which then never asks for acceptance.
  final LegalStatus? legal;

  /// The shop's public stock page (DAS-80), e.g. `https://dastavez.co.in/<slug>`;
  /// null until our team publishes one, and from a server older than the field.
  final String? publicStockUrl;

  /// The page's printable QR poster, `<stock page>/poster` (DAS-80, DAS-149).
  /// A server older than the field does not send it; then it is derived from
  /// [publicStockUrl], the same shape the admin panel shows.
  final String? publicPosterUrl;

  /// The shop's own referral code, e.g. `K4PD-7M2` (DAS-230); every shop has
  /// one from a server that knows referrals, null from an older server.
  final String? referralCode;

  /// How the code typed at signup went: `applied`, `not_found` or null (none
  /// typed, or an older server). Only a signup answer carries it; signup never
  /// fails over it.
  final String? referral;

  /// The shop's contact email and when it was verified with a code (DAS-233).
  /// Separate from the login [email]. Null from a server older than the
  /// fields, and until the shop verifies one.
  final String? contactEmail;
  final DateTime? contactEmailVerifiedAt;

  /// Whether the shop's service is running, ending soon or locked (DAS-236).
  /// Null from a server older than the field, which is the same as active.
  final ServiceInfo? service;

  /// Whether the shop has a verified contact email.
  bool get contactEmailVerified => contactEmail != null && contactEmailVerifiedAt != null;

  /// This account with the signup answer's `referral` set (DAS-230). It is not an account field, so it is never read from the
  /// account object (the drift test would flag it).
  AccountInfo withReferral(String? referral) => AccountInfo(
        tenantName: tenantName,
        gstin: gstin,
        address: address,
        email: email,
        businessType: businessType,
        dlNo: dlNo,
        phone: phone,
        voiceEnabled: voiceEnabled,
        legal: legal,
        publicStockUrl: publicStockUrl,
        publicPosterUrl: publicPosterUrl,
        referralCode: referralCode,
        referral: referral,
        contactEmail: contactEmail,
        contactEmailVerifiedAt: contactEmailVerifiedAt,
        service: service,
      );

  AccountInfo({
    required this.tenantName,
    this.gstin,
    this.address,
    required this.email,
    required this.businessType,
    this.dlNo,
    this.phone,
    this.voiceEnabled,
    this.legal,
    this.publicStockUrl,
    this.publicPosterUrl,
    this.referralCode,
    this.referral,
    this.contactEmail,
    this.contactEmailVerifiedAt,
    this.service,
  });

  factory AccountInfo.fromJson(Map<String, dynamic> json) => AccountInfo(
        tenantName: json.strReq('tenant_name'),
        gstin: json.str('gstin'),
        address: json.str('address'),
        email: json.strReq('email'),
        businessType: json.strOr('business_type', kDefaultBusinessType),
        dlNo: json.str('dl_no'),
        phone: json.str('phone'),
        voiceEnabled: json.boolean('voice_enabled'),
        legal: json.objOf('legal', LegalStatus.fromJson),
        publicStockUrl: json.str('public_stock_url'),
        publicPosterUrl: json.containsKey('public_poster_url')
            ? json.str('public_poster_url')
            : _posterOf(json.str('public_stock_url')),
        referralCode: json.str('referral_code'),
        contactEmail: json.str('contact_email'),
        contactEmailVerifiedAt: json.utcLenient('contact_email_verified_at'),
        service: json.objOf('service', ServiceInfo.fromJson),
      );

  static String? _posterOf(String? stockUrl) =>
      stockUrl == null ? null : '${stockUrl.endsWith('/') ? stockUrl.substring(0, stockUrl.length - 1) : stockUrl}/poster';

  /// Whether this build must show the acceptance screen before going on:
  /// the server says acceptance is required AND this build carries the
  /// server's current text or newer — a build whose documents are older
  /// could not show what it would be recording, so it asks nothing (the
  /// version gate is the tool for that). Soft on purpose: the server never
  /// refuses a request over it, so old builds keep working.
  bool get needsLegalAcceptance {
    final l = legal;
    return l != null && l.requiresAcceptance && compareLegalVersions(l.currentVersion, kLegalVersion) <= 0;
  }
}

/// The `legal` object on the account (DAS-104): the server's current
/// version, what the shop last accepted, and the server's own verdict.
class LegalStatus {
  final String currentVersion;
  final String? acceptedVersion;
  final DateTime? acceptedAt;
  final bool requiresAcceptance;

  const LegalStatus({
    required this.currentVersion,
    this.acceptedVersion,
    this.acceptedAt,
    required this.requiresAcceptance,
  });

  factory LegalStatus.fromJson(Map<String, dynamic> json) => LegalStatus(
        currentVersion: json.strOr('current_version', kLegalVersion),
        acceptedVersion: json.str('accepted_version'),
        acceptedAt: json.utc('accepted_at'),
        requiresAcceptance: json.boolOr('requires_acceptance'),
      );
}


/// The shop's service state (DAS-236): `active`, `ending_soon` or `locked`,
/// when it ends, and whether to show the banner (from 7 days before the end).
/// The server writes the sentence ([message]); the phone words its own from
/// the date, so it reads like the web and in the shop's own date style.
class ServiceInfo {
  final String state;
  final DateTime? endsAt;
  final int? daysLeft;
  final bool banner;
  final String? message;
  final String contact;

  const ServiceInfo({this.state = 'active', this.endsAt, this.daysLeft, this.banner = false, this.message, this.contact = kSalesEmail});

  bool get locked => state == 'locked';

  factory ServiceInfo.fromJson(Map<String, dynamic> json) => ServiceInfo(
        state: json.strOr('state', 'active'),
        endsAt: json.utcLenient('ends_at'),
        daysLeft: json.integer('days_left'),
        banner: json.boolOr('banner'),
        message: json.str('message'),
        contact: json.strOr('contact', kSalesEmail),
      );
}

/// Where a shop writes to renew (DAS-236); the server sends it too.
const kSalesEmail = 'sales@dastavez.co.in';
