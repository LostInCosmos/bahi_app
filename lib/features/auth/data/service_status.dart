import 'package:flutter/foundation.dart';

import '../../../core/api/api_client.dart';
import '../models/account.dart';

/// Where the shop's service stands, as far as this phone has heard it from the
/// server (DAS-236). Like [ContactEmailStatus] it is tied to the token it was
/// read with, so a different shop signing in never sees the last one's answer.
///
/// Read when the app opens, on login and when it comes back to the screen
/// (the account read), never on a timer. A refused paid call (402) also marks
/// it locked, so the banner is right at once.
class ServiceStatus extends ChangeNotifier {
  ServiceStatus._();
  static final ServiceStatus instance = ServiceStatus._();

  String? _token;
  ServiceInfo _info = const ServiceInfo();

  ServiceInfo get info => _token != null && _token == ApiClient.instance.token ? _info : const ServiceInfo();

  /// `lock` while locked, `soon` while ending soon and the server says to show
  /// the banner, else null (no banner).
  String? get bannerKind {
    final i = info;
    if (i.locked) return 'lock';
    if (i.state == 'ending_soon' && i.banner) return 'soon';
    return null;
  }

  void setFrom(AccountInfo account) => _set(account.service ?? const ServiceInfo());

  /// A paid call was refused with 402 `service_locked`: locked, whatever the
  /// last account read said.
  void lockedByRefusal() {
    final i = info;
    if (i.locked) return;
    _set(ServiceInfo(state: 'locked', endsAt: i.endsAt, daysLeft: i.daysLeft, banner: true, contact: i.contact));
  }

  void _set(ServiceInfo info) {
    _info = info;
    _token = ApiClient.instance.token;
    notifyListeners();
  }

  @visibleForTesting
  void reset() {
    _token = null;
    _info = const ServiceInfo();
    notifyListeners();
  }
}
