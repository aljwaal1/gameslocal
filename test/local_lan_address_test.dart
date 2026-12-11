import 'package:flutter_test/flutter_test.dart';
import 'package:gameslocal/core/network/local_lan_address.dart';

void main() {
  const wifi = (interfaceName: 'wlan0', address: '192.168.8.127');
  const hotspot = (interfaceName: 'ap0', address: '192.168.43.1');
  const ethernet = (interfaceName: 'enp1s0', address: '10.16.0.8');
  const tunnel = (interfaceName: 'tun0', address: '192.168.8.88');
  const mobile = (interfaceName: 'rmnet_data0', address: '10.1.0.9');

  test('publishes the Wi-Fi interface even if the tunnel appears first', () {
    expect(LocalLanAddress.select([tunnel, mobile, wifi]), wifi.address);
  });

  test('can use a physical hotspot or Ethernet even while VPN is present', () {
    expect(LocalLanAddress.select([tunnel, mobile, hotspot]), hotspot.address);
    expect(LocalLanAddress.select([tunnel, ethernet]), ethernet.address);
  });

  test(
    'does not generate a browser invite from tunnel or cellular addresses',
    () {
      expect(
        LocalLanAddress.select([
          tunnel,
          mobile,
          (interfaceName: 'tap0', address: '10.0.0.2'),
          (interfaceName: 'wg0', address: '10.0.0.3'),
          (interfaceName: 'wlan0', address: '0.0.0.0'),
          (interfaceName: 'wlan0', address: '127.0.0.1'),
          (interfaceName: 'wlan0', address: '224.0.0.2'),
        ]),
        isNull,
      );
    },
  );

  test('rank and tie order are stable across interface enumeration order', () {
    const secondWifi = (interfaceName: 'wlan1', address: '192.168.2.50');
    const candidates = [secondWifi, mobile, wifi, hotspot, ethernet];
    expect(LocalLanAddress.select(candidates), wifi.address);
    expect(LocalLanAddress.select(candidates.reversed), wifi.address);
  });
}
