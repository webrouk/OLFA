import 'package:flutter_test/flutter_test.dart';
import 'package:olfa/core/network/network_guard.dart';

void main() {
  test('a tunnel interface with a routable address is a VPN', () {
    expect(VpnProbe.isTunnel('tun0', ['10.8.0.2']), isTrue); // Android VPN
    expect(VpnProbe.isTunnel('utun4', ['10.2.0.5', 'fe80::1']), isTrue); // iOS VPN
    expect(VpnProbe.isTunnel('ipsec0', ['172.16.4.9']), isTrue);
    expect(VpnProbe.isTunnel('wg0', ['fd00::2']), isTrue);
  });

  test('system tunnels and ordinary interfaces are not', () {
    expect(VpnProbe.isTunnel('utun0', ['fe80::5c1a:1']), isFalse); // iOS keeps these for iCloud / Handoff
    expect(VpnProbe.isTunnel('wlan0', ['192.168.1.20']), isFalse);
    expect(VpnProbe.isTunnel('en0', ['192.168.1.20']), isFalse);
    expect(VpnProbe.isTunnel('rmnet_data0', ['100.80.1.2']), isFalse);
    expect(VpnProbe.isTunnel('tun0', []), isFalse);
  });
}
