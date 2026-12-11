import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// Memecah record TLS `ClientHello` pertama (`0x16`) menjadi dua record TLS valid
/// tepat di tengah nama host SNI agar DPI SNI operator ISP tidak memutus koneksi,
/// sementara server edge (Cloudflare/TLS 1.2 & 1.3) tetap merakit ulang sesuai RFC.
List<Uint8List> fragmentTlsClientHello(Uint8List data, String hostname) {
  if (data.length <= 10 || data[0] != 0x16) return [data];

  final verHi = data[1];
  final verLo = data[2];
  final recLen = (data[3] << 8) | data[4];
  if (recLen < 8 || 5 + recLen > data.length) return [data];

  final payload = data.sublist(5, 5 + recLen);
  final tail = data.sublist(5 + recLen);

  var splitAt = payload.length ~/ 2;
  final hostBytes = utf8.encode(hostname.trim().toLowerCase());
  if (hostBytes.length >= 4) {
    final idx = _indexOfBytes(payload, hostBytes);
    if (idx > 0 && idx + (hostBytes.length ~/ 2) < payload.length) {
      splitAt = idx + (hostBytes.length ~/ 2);
    }
  }
  if (splitAt <= 0 || splitAt >= payload.length) return [data];

  final p1 = payload.sublist(0, splitAt);
  final p2 = payload.sublist(splitAt);

  final r1 = Uint8List(5 + p1.length)
    ..[0] = 0x16
    ..[1] = verHi
    ..[2] = verLo
    ..[3] = (p1.length >> 8) & 0xFF
    ..[4] = p1.length & 0xFF
    ..setRange(5, 5 + p1.length, p1);

  final r2 = Uint8List(5 + p2.length)
    ..[0] = 0x16
    ..[1] = verHi
    ..[2] = verLo
    ..[3] = (p2.length >> 8) & 0xFF
    ..[4] = p2.length & 0xFF
    ..setRange(5, 5 + p2.length, p2);

  return [r1, r2, if (tail.isNotEmpty) tail];
}

int _indexOfBytes(Uint8List haystack, List<int> needle) {
  final limit = haystack.length - needle.length;
  for (var i = 0; i <= limit; i++) {
    var matched = true;
    for (var j = 0; j < needle.length; j++) {
      final hb = haystack[i + j];
      final lowerHb = (hb >= 65 && hb <= 90) ? hb + 32 : hb;
      if (lowerHb != needle[j]) {
        matched = false;
        break;
      }
    }
    if (matched) return i;
  }
  return -1;
}

/// Membuka koneksi `SecureSocket` ke [targetIp]:[port] dengan SNI [sniHost]
/// melalui relay loopback lokal yang memfragmentasi TLS `ClientHello` pertama.
Future<SecureSocket> connectWithSniFragmentation({
  required InternetAddress targetIp,
  required int port,
  required String sniHost,
  Duration timeout = const Duration(seconds: 10),
}) async {
  Socket? remote;
  ServerSocket? server;
  Socket? localClient;

  try {
    remote = await Socket.connect(targetIp, port, timeout: timeout);
    try {
      remote.setOption(SocketOption.tcpNoDelay, true);
    } catch (_) {}

    server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final relayRemote = remote;
    final relayServer = server;

    unawaited(
      relayServer.first.then((localPeer) {
        unawaited(relayServer.close());
        try {
          localPeer.setOption(SocketOption.tcpNoDelay, true);
        } catch (_) {}

        final remoteSub = relayRemote.listen(
          localPeer.add,
          onError: (_) => localPeer.destroy(),
          onDone: () {
            try {
              localPeer.destroy();
            } catch (_) {}
          },
          cancelOnError: true,
        );

        unawaited(() async {
          var isFirst = true;
          try {
            await for (final chunk in localPeer) {
              if (isFirst) {
                isFirst = false;
                final pieces = fragmentTlsClientHello(chunk, sniHost);
                if (pieces.length > 1) {
                  for (var idx = 0; idx < pieces.length; idx++) {
                    relayRemote.add(pieces[idx]);
                    await relayRemote.flush();
                    if (idx == 0) {
                      await Future<void>.delayed(
                        const Duration(milliseconds: 8),
                      );
                    }
                  }
                  continue;
                }
              }
              relayRemote.add(chunk);
            }
          } catch (_) {
          } finally {
            await remoteSub.cancel();
            try {
              relayRemote.destroy();
            } catch (_) {}
            try {
              localPeer.destroy();
            } catch (_) {}
          }
        }());
      }).catchError((_) {
        unawaited(relayServer.close());
        try {
          relayRemote.destroy();
        } catch (_) {}
      }),
    );

    localClient = await Socket.connect(
      InternetAddress.loopbackIPv4,
      server.port,
      timeout: timeout,
    );
    try {
      localClient.setOption(SocketOption.tcpNoDelay, true);
    } catch (_) {}

    return await SecureSocket.secure(localClient, host: sniHost);
  } catch (_) {
    try {
      localClient?.destroy();
    } catch (_) {}
    try {
      remote?.destroy();
    } catch (_) {}
    try {
      await server?.close();
    } catch (_) {}
    rethrow;
  }
}
