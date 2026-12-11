import 'dart:io';

/// Chooses a physical local interface, without changing the VPN or routing.
class LocalLanAddress {
  static Future<InternetAddress?> lookup() async {
    final interfaces = await NetworkInterface.list(
      includeLoopback: false,
      type: InternetAddressType.IPv4,
    );
    final selected = select([
      for (final interface in interfaces)
        for (final ip in interface.addresses)
          (interfaceName: interface.name, address: ip.address),
    ]);
    return selected == null ? null : InternetAddress.tryParse(selected);
  }

  /// Returns no address when a suitable LAN interface cannot be identified.
  static Future<InternetAddress> require() async =>
      await lookup() ?? (throw StateError('No reachable LAN IPv4 address.'));

  static String? select(
    Iterable<({String interfaceName, String address})> candidates,
  ) {
    final ranked = <({String name, String address, int rank})>[];
    for (final candidate in candidates) {
      final name = candidate.interfaceName.trim().toLowerCase();
      final rank = _interfaceRank(name);
      if (rank == 0) continue;
      final ip = InternetAddress.tryParse(candidate.address);
      if (ip == null || ip.type != InternetAddressType.IPv4) continue;
      final bytes = ip.rawAddress;
      if (bytes[0] == 0 ||
          bytes[0] == 127 ||
          bytes[0] >= 224 ||
          (bytes[0] == 169 && bytes[1] == 254)) continue;
      ranked.add((name: name, address: ip.address, rank: rank));
    }

    ranked.sort((a, b) {
      final rank = b.rank.compareTo(a.rank);
      if (rank != 0) return rank;
      final name = a.name.compareTo(b.name);
      return name == 0 ? a.address.compareTo(b.address) : name;
    });
    return ranked.isEmpty ? null : ranked.first.address;
  }

  static int _interfaceRank(String name) {
    if (_wifi.hasMatch(name)) return 3;
    if (_hotspot.hasMatch(name)) return 2;
    if (_wired.hasMatch(name)) return 1;
    return 0;
  }

  static final _wifi = RegExp(r'^(?:s?wlan\d+|wifi\d*|wl[opsx][a-z0-9]+)$');
  static final _hotspot = RegExp(
    r'^(?:ap\d+|softap\d*|hotspot\d*|br-?lan\d*)$',
  );
  static final _wired = RegExp(r'^(?:eth\d+|en(?:\d+|[opsx][a-z0-9]+))$');
}
