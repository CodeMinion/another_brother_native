## 0.0.1

* Initial release with support on Android, iOS, macOS, Linux and Windows.

## 0.0.2

* Improves support for printMultiPage.

## 0.0.3

* Improves Wi‑Fi SNMP discovery: longer scan window (2–12s), serial/node/mac OIDs on `/24` unicast sweeps, MAC from `BRW…` node names, ignore UDP no-route noise.
* Adds `WifiDiscoveryHints` so apps can inject known printer IPs into SNMP primary targets.
* Skips cellular / VPN interfaces when building the `/24` sweep; Soft‑AP gateway `192.168.118.1` only when the phone is on that subnet.

## 0.0.4

* Fixes TCP disconnect after print: `Socket.close()` while a `flush()` is in flight throws `Bad state: StreamSink is bound to a stream`. Disconnect now cancels the listen subscription and `Socket.destroy()`s the socket.
* Forwards Wi-Fi TCP socket errors only when a reader is attached, so a post-print `SocketException` is not an uncaught zone error.

### 0.0.5
* Wires up copies parameter.