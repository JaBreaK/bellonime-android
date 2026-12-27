import 'dart:io';

/// Penjaga URL publik untuk config domain remote dan URL stream.
///
/// Config domain datang dari jaringan (raw GitHub) dan URL stream datang dari
/// halaman sumber, jadi keduanya tidak boleh dipercaya penuh: hanya HTTPS
/// (config) atau HTTP(S) (stream) ke host publik yang diterima. Host privat,
/// loopback, link-local, `.local`/`.internal`, host satu label, dan URL
/// ber-userinfo ditolak supaya aplikasi tidak bisa diarahkan ke jaringan
/// lokal pengguna (SSRF) atau server penyerang lewat config yang kompromi.
class UrlGuard {
  UrlGuard._();

  /// Host yang jelas bukan publik: kosong, satu label, localhost, akhiran
  /// lokal, atau literal IP di rentang privat/loopback/link-local/reserved.
  static bool isPrivateOrLocalHost(String rawHost) {
    final host = rawHost.trim().toLowerCase().replaceAll(RegExp(r'\.$'), '');
    if (host.isEmpty) return true;
    if (host == 'localhost' ||
        host.endsWith('.localhost') ||
        host.endsWith('.local') ||
        host.endsWith('.internal') ||
        host.endsWith('.lan') ||
        host.endsWith('.home')) {
      return true;
    }

    final ip = InternetAddress.tryParse(host);
    if (ip != null) return _isPrivateAddress(ip);

    // Host publik wajib berbentuk domain bertitik dengan label wajar dan TLD
    // huruf minimal 2 karakter; ini menolak nama intranet satu label dan
    // host hasil encoding aneh.
    if (!host.contains('.')) return true;
    if (!RegExp(r'^[a-z0-9]([a-z0-9-]*[a-z0-9])?(\.[a-z0-9]([a-z0-9-]*[a-z0-9])?)+$')
        .hasMatch(host)) {
      return true;
    }
    final tld = host.split('.').last;
    if (!RegExp(r'^[a-z]{2,}$').hasMatch(tld)) return true;
    return false;
  }

  static bool _isPrivateAddress(InternetAddress ip) {
    final bytes = ip.rawAddress;
    if (ip.type == InternetAddressType.IPv4 && bytes.length == 4) {
      final a = bytes[0];
      final b = bytes[1];
      if (a == 0 || a == 10 || a == 127) return true; // this-host, privat, loopback
      if (a == 172 && b >= 16 && b <= 31) return true; // 172.16.0.0/12
      if (a == 192 && b == 168) return true; // 192.168.0.0/16
      if (a == 169 && b == 254) return true; // link-local
      if (a == 100 && b >= 64 && b <= 127) return true; // CGNAT 100.64.0.0/10
      if (a >= 224) return true; // multicast + reserved
      return false;
    }
    if (ip.type == InternetAddressType.IPv6 && bytes.length == 16) {
      final allZeroExceptLast =
          bytes.take(15).every((byte) => byte == 0);
      if (allZeroExceptLast && (bytes[15] == 0 || bytes[15] == 1)) {
        return true; // :: dan ::1
      }
      if ((bytes[0] & 0xfe) == 0xfc) return true; // fc00::/7 unique-local
      if (bytes[0] == 0xfe && (bytes[1] & 0xc0) == 0x80) {
        return true; // fe80::/10 link-local
      }
      if (bytes[0] == 0xff) return true; // multicast
      // IPv4-mapped ::ffff:a.b.c.d dinilai dari IPv4-nya.
      final mapped = bytes.take(10).every((byte) => byte == 0) &&
          bytes[10] == 0xff &&
          bytes[11] == 0xff;
      if (mapped) {
        return _isPrivateAddress(
          InternetAddress.fromRawAddress(bytes.sublist(12)),
        );
      }
      return false;
    }
    return true;
  }

  /// URL config domain yang aman: HTTPS saja, host publik, tanpa userinfo,
  /// tanpa port nonstandar, tanpa fragment. Path dibolehkan (mis. `/v1`).
  static bool isSafeRemoteConfigUrl(Uri uri) {
    if (uri.scheme != 'https') return false;
    if (uri.userInfo.isNotEmpty) return false;
    if (uri.hasPort && uri.port != 443) return false;
    if (uri.hasFragment) return false;
    return !isPrivateOrLocalHost(uri.host);
  }

  /// URL stream/embed yang aman dimuat player: HTTP(S) ke host publik saja.
  /// HTTPS tidak diwajibkan di sini karena sebagian host stream sah masih
  /// HTTP; cleartext dimatikan di level platform untuk jalur native.
  static bool isSafeStreamUrl(String rawUrl) {
    final uri = Uri.tryParse(rawUrl.trim());
    if (uri == null || !uri.hasScheme) return false;
    if (uri.scheme != 'https' && uri.scheme != 'http') return false;
    if (uri.userInfo.isNotEmpty) return false;
    return !isPrivateOrLocalHost(uri.host);
  }
}
