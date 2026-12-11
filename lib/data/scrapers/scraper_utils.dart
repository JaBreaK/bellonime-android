import 'package:html/dom.dart';

final RegExp _trailingSlashesRe = RegExp(r'/+$');
final RegExp _iframeSrcRe = RegExp(
  r'''<iframe[^>]+src=["']([^"']+)["']''',
  caseSensitive: false,
);
final RegExp _camelCleanRe = RegExp(r'[!@#$%^&*:]');
final RegExp _whitespaceRe = RegExp(r'\s+');
final RegExp _firstIntRe = RegExp(r'\d+');

String stripTrailingSlashes(String value) =>
    value.trim().replaceAll(_trailingSlashesRe, '');

/// Mengambil segmen path terakhir sebuah URL sebagai slug (`.../anime/naruto/` -> `naruto`).
String extractSlug(String? rawUrl) {
  if (rawUrl == null || rawUrl.trim().isEmpty) return '';
  final cleaned = rawUrl.trim().split('?').first.split('#').first;
  final noTrail = stripTrailingSlashes(cleaned);
  if (noTrail.isEmpty) return '';
  final lastSlash = noTrail.lastIndexOf('/');
  return (lastSlash == -1 ? noTrail : noTrail.substring(lastSlash + 1)).trim();
}

/// Mengekstrak nilai atribut `src` dari tag `<iframe>` pertama.
String extractIframeSrc(String? html) {
  if (html == null || html.isEmpty) return '';
  final match = _iframeSrcRe.firstMatch(html);
  final raw = match?.group(1)?.trim() ?? '';
  if (raw.isEmpty) return '';
  return normalizeHtmlEntities(raw);
}

String normalizeHtmlEntities(String raw) {
  return raw
      .replaceAll('&#038;', '&')
      .replaceAll('&amp;', '&')
      .replaceAll('&quot;', '"')
      .replaceAll('&#039;', "'")
      .trim();
}

/// Mengubah label metadata (mis. `"Total Episode:"`) menjadi key camelCase (`"totalEpisode"`).
String toCamelCaseKey(String raw) {
  final cleaned = raw.replaceAll(_camelCleanRe, '').trim();
  if (cleaned.isEmpty) return '';
  final words = cleaned.split(_whitespaceRe).where((w) => w.isNotEmpty).toList();
  if (words.isEmpty) return '';
  final buf = StringBuffer(words.first.toLowerCase());
  for (var i = 1; i < words.length; i++) {
    final w = words[i];
    buf.write(w[0].toUpperCase());
    if (w.length > 1) buf.write(w.substring(1));
  }
  return buf.toString();
}

/// Mengambil teks langsung milik [el] (hanya `Text` node langsung, tanpa teks child element).
String directTextOnly(Element el) {
  final buf = StringBuffer();
  for (final node in el.nodes) {
    if (node.nodeType == Node.TEXT_NODE) {
      buf.write(node.text ?? '');
    }
  }
  return buf.toString().trim();
}

int? parseFirstInt(String? raw) {
  if (raw == null || raw.isEmpty) return null;
  final m = _firstIntRe.firstMatch(raw);
  return m != null ? int.tryParse(m.group(0)!) : null;
}

String attrOf(Element? el, String name) => el?.attributes[name]?.trim() ?? '';

String imageSrcOf(Element? img) {
  if (img == null) return '';
  for (final attr in const ['src', 'data-src', 'data-lazy-src', 'data-original']) {
    final val = img.attributes[attr]?.trim() ?? '';
    if (val.isNotEmpty && !val.startsWith('data:')) {
      return normalizeHtmlEntities(val);
    }
  }
  return '';
}

Element? safeQuery(Node root, String selector) {
  try {
    if (root is Document) return root.querySelector(selector);
    if (root is Element) return root.querySelector(selector);
  } catch (_) {}
  return null;
}

List<Element> safeQueryAll(Node root, String selector) {
  try {
    if (root is Document) return root.querySelectorAll(selector);
    if (root is Element) return root.querySelectorAll(selector);
  } catch (_) {}
  return const [];
}
