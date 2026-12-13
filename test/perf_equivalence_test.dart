// Les versions accélérées donnent exactement les mêmes résultats que les versions d'origine
// (recopiées ici comme référence), sur des textes ordinaires et des cas limites.
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:iptv_player/core/channels.dart';
import 'package:iptv_player/core/m3u.dart';
import 'package:iptv_player/core/models.dart';
import 'package:iptv_player/core/store.dart';
import 'package:iptv_player/core/text.dart';

// ---------------------------------------------------------------- références (code d'origine)
String refFnv(String s) {
  var h = BigInt.parse('cbf29ce484222325', radix: 16);
  final prime = BigInt.parse('100000001b3', radix: 16);
  final mask = (BigInt.one << 64) - BigInt.one;
  for (final c in s.codeUnits) {
    h = ((h ^ BigInt.from(c)) * prime) & mask;
  }
  return h.toRadixString(16).padLeft(16, '0');
}

const Map<String, String> _accents = {
  'à': 'a',
  'á': 'a',
  'â': 'a',
  'ã': 'a',
  'ä': 'a',
  'å': 'a',
  'ç': 'c',
  'è': 'e',
  'é': 'e',
  'ê': 'e',
  'ë': 'e',
  'ì': 'i',
  'í': 'i',
  'î': 'i',
  'ï': 'i',
  'ñ': 'n',
  'ò': 'o',
  'ó': 'o',
  'ô': 'o',
  'õ': 'o',
  'ö': 'o',
  'ù': 'u',
  'ú': 'u',
  'û': 'u',
  'ü': 'u',
  'ý': 'y',
  'ÿ': 'y',
  'œ': 'oe',
  'æ': 'ae',
  'ß': 'ss',
};

String refNorm(String? s) {
  final l = (s ?? '').toLowerCase();
  final b = StringBuffer();
  for (final r in l.runes) {
    final c = String.fromCharCode(r);
    b.write(_accents[c] ?? c);
  }
  return b.toString();
}

final RegExp _refAttrRe = RegExp(r'([A-Za-z0-9_\-]+)\s*=\s*"([^"]*)"');
(Map<String, String>, String) refAttrs(String body) {
  final attrs = <String, String>{};
  for (final m in _refAttrRe.allMatches(body)) {
    attrs[m.group(1)!.toLowerCase()] = m.group(2)!;
  }
  return (attrs, body.replaceAll(_refAttrRe, ''));
}

// ---------------------------------------------------------------- corpus
List<String> corpus() {
  final r = Random(7);
  const pieces = [
    'FR',
    'FR:',
    '|FR|',
    '[FR]',
    'UK',
    'AR |',
    'VOD|',
    'TF1',
    'Canal+',
    'BeIN Sports 1',
    'HD',
    'FHD',
    'UHD',
    '4K',
    '8K',
    'ULTRA HD',
    'Ultra  HD',
    'FULL HD',
    'full hd',
    '1080p',
    '1080i',
    '720P',
    'SD',
    'HQ',
    'LQ',
    'LOW',
    'low',
    '576i',
    '360p',
    'HEVC',
    'H.265',
    'x264',
    '50FPS',
    'HDR10+',
    'DV',
    'BACKUP',
    'VIP',
    '(1)',
    '(2)',
    '[]',
    '()',
    '★',
    '◉',
    '▶',
    '«',
    '»',
    '-',
    '–',
    '|',
    ':',
    '.',
    '_',
    '/',
    ' ',
    '  ',
    'Écran',
    'Ça',
    'Ñandú',
    'Straße',
    'œuvre',
    'Ø',
    'ᴴᴰ',
    'ᶠᴴᴰ',
    'ᵁᴴᴰ',
    '⁴ᴷ',
    'HD4K',
    '4KHD',
    'SDHD',
    'HDR',
    'HDTV',
    'SDI',
    'FHDX',
    'X-HD',
    'HD-',
    '-SD-',
    'Low',
    'LOWER',
    '2160',
    '2160P',
    '(2010)',
    'Inception',
    'S01 E02',
    'tvg-id="a.fr"',
    'x = "y"',
    'a="b"c="d"',
    'k=v',
    '="v"',
    'name =  "z z"',
    '"',
    '=',
    'é="1"',
    'key = "nbsp"',
    'k=\t"tab"',
    'open="never closed',
  ];
  final out = <String>[...pieces];
  for (var i = 0; i < 4000; i++) {
    final n = 1 + r.nextInt(6);
    out.add([for (var k = 0; k < n; k++) pieces[r.nextInt(pieces.length)]].join(r.nextBool() ? ' ' : ''));
  }
  return out;
}

void main() {
  final texts = corpus();

  test('fnv : même empreinte que la version BigInt (noms des fichiers de cache inchangés)', () {
    for (final t in [...texts, '', 'http://srv.example:8080/live/u/p/1.ts', '\u{1F600}', 'a' * 5000]) {
      expect(fnv(t), refFnv(t), reason: t);
    }
  });

  test('norm : même texte normalisé', () {
    for (final t in [...texts, 'ÀÉÎÕÜ', 'ABC def', '']) {
      expect(norm(t), refNorm(t), reason: t);
    }
    expect(norm(null), '');
  });

  test('alnumKey / titleKey : même clé que norm + expression régulière', () {
    for (final t in [...texts, 'İstanbul', 'L\'Œuvre — 2024', '']) {
      expect(alnumKey(t), refNorm(t).replaceAll(RegExp(r'[^a-z0-9]+'), ''), reason: t);
      expect(titleKey(t), alnumKey(t));
    }
  });

  test('attributs #EXTINF : même lecture que l’expression régulière', () {
    for (final t in texts) {
      final attrs = <String, String>{};
      final rest = parseExtinfAttrs(t, attrs);
      final (ra, rr) = refAttrs(t);
      expect(attrs, ra, reason: t);
      expect(rest, rr, reason: t);
    }
  });

  test('lettres en exposant (ᴴᴰ, ⁴ᴷ) toujours reconnues', () {
    expect(stripQuality('TF1 ᶠᴴᴰ'), 'TF1');
    expect(qualityOf('Canal ⁴ᴷ'), 4);
    expect(qualityOf('Chaîne é ü'), 0);
  });

  test('regroupement : nom affiché préparé = displayName, catégories lisibles inchangées', () {
    final items = <Item>[
      for (final (i, t) in texts.take(1500).indexed)
        Item.make(t, 'http://x/$i.ts', group: texts[(i * 7) % texts.length], country: i.isEven ? 'FR' : 'GB'),
      for (final (i, t) in texts.take(300).indexed) Item.make(t, 'http://x/movie/$i.mkv', group: 'VOD| ACTION', kind: 'movie'),
    ];
    final prep = prepareLibrary((items, false, <String>{}, true));
    for (final it in prep.items) {
      if (it.kind == 'live') {
        expect(it.title, it.grouped ? displayName(it.name) : stripLeadTags(it.name), reason: it.name);
        expect(it.sub, prettyGroup(it.group));
        expect(it.ckey, channelKey(it.name, it.country) ?? 'u|${it.url}');
      } else {
        expect(it.sub, [it.year, prettyGroup(it.group)].where((e) => e.isNotEmpty).join(' · '));
      }
    }
  });
}
