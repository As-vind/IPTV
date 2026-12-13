// Fonds d'écran : 7 fonds intégrés à l'application, ou une image personnelle (glissée sur la fenêtre ou choisie).
const kWallpapers = <(String, String)>[
  ('argent', 'Argent'),
  ('or', 'Or'),
  ('sauge', 'Sauge'),
  ('rubis', 'Rubis'),
  ('nuit', 'Nuit bleue'),
  ('ivoire', 'Ivoire'),
  ('emeraude', 'Émeraude'),
];

/// Image d'un fond intégré (pleine taille, ou miniature pour le sélecteur).
String wallpaperAsset(String code, {bool mini = false}) => 'assets/wallpapers/$code${mini ? '_mini' : ''}.jpg';

bool isBuiltinWallpaper(String code) => kWallpapers.any((w) => w.$1 == code);

/// Extensions d'image acceptées comme fond personnalisé.
final wallpaperFileRe = RegExp(r'\.(jpe?g|png|webp|bmp|gif)$', caseSensitive: false);
