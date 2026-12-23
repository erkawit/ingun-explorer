import 'lan_scan.dart';

/// Names the person gave to devices on the network. They are kept on this
/// device only and are never sent to another.
///
/// A name follows the hardware address where the system tells it, because
/// routers hand out other IPs over time. Without one it is tied to the IP, and
/// is left out when a device with another name of its own turns up there.
class LanNames {
  /// By hardware address, or by IP.
  final _all = <String, ({String name, String own})>{};

  bool get isEmpty => _all.isEmpty;

  /// The person's name for [d], or an empty text.
  String of(LanDevice d) {
    final byMac = d.mac.isEmpty ? null : _all[d.mac];
    if (byMac != null) return byMac.name;
    final byIp = _all[d.ip];
    if (byIp == null || (byIp.own.isNotEmpty && d.name.isNotEmpty && byIp.own != d.name)) return '';
    return byIp.name;
  }

  /// An empty [name] takes the person's name away again.
  void set(LanDevice d, String name) {
    name = clean(name);
    _all
      ..remove(d.mac)
      ..remove(d.ip);
    if (name.isNotEmpty) _all[d.mac.isEmpty ? d.ip : d.mac] = (name: name, own: d.name);
  }

  Map<String, Object?> toJson() => {
        for (final e in _all.entries) e.key: {'name': e.value.name, 'own': e.value.own}
      };

  void read(Object? j) {
    if (j is! Map) return;
    j.forEach((k, v) {
      if (k is String && v is Map && v['name'] is String) _all[k] = (name: v['name'] as String, own: '${v['own'] ?? ''}');
    });
  }
}
