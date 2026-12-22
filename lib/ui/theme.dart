import 'package:material_ui/material_ui.dart';

/// Couleurs fixes (identiques en thème sombre et clair).
const kRed = Color(0xFFE8252C);

/// Palette complète d'un thème. L'interface lit toujours les couleurs par leurs noms (kBg, kText…),
/// qui renvoient celles du thème actif : changer de thème change toute l'application.
class Pal {
  final bool light;

  /// Interface « Galerie » : police Jost, titres légers, angles nets, aucune couleur vive.
  final bool quiet;
  final Color bg, bar, sideTop, sideBottom, card, card2, border, border2, text, ink, muted, soft;
  final Color panel, surf, hi, focus, sel, ph1, ph2, phText, heroFade, field, accent, blue;
  const Pal({
    required this.light, this.quiet = false, required this.bg, required this.bar, required this.sideTop, required this.sideBottom,
    required this.card, required this.card2, required this.border, required this.border2, required this.text,
    required this.ink, required this.muted, required this.soft, required this.panel, required this.surf,
    required this.hi, required this.focus, required this.sel, required this.ph1, required this.ph2,
    required this.phText, required this.heroFade, required this.field, required this.accent, required this.blue,
  });

  /// Sombre : noir bleuté, texte blanc (le thème d'origine).
  static const dark = Pal(
    light: false, bg: Color(0xFF040506), bar: Color(0xFF0A0C10), sideTop: Color(0xFF2A3440), sideBottom: Color(0xFF10151C),
    card: Color(0xFF1B1F2A), card2: Color(0xFF141821), border: Color(0xFF262B38), border2: Color(0xFF3A4254),
    text: Color(0xFFE6E8EE), ink: Color(0xFFFFFFFF), muted: Color(0xFF9AA0B2), soft: Color(0xFFC9CCD6),
    panel: Color(0xFF161A23), surf: Color(0xFF141821), hi: Color(0xFF22324A), focus: Color(0xFFFFFFFF),
    sel: Color(0xFF2E8BFF), ph1: Color(0xFF262A38), ph2: Color(0xFF1A1D27), phText: Color(0xFF5D6478),
    heroFade: Color(0xFF040506), field: Color(0xFF141821), accent: Color(0xFF2E8BFF), blue: Color(0xFF1A5FD8),
  );

  /// Clair : fond blanc cassé, texte et menu latéral bleu nuit (bleus doux, rien de criard).
  static const lightPal = Pal(
    light: true, bg: Color(0xFFF4F5F8), bar: Color(0xFFFFFFFF), sideTop: Color(0xFF233250), sideBottom: Color(0xFF151E33),
    card: Color(0xFFFFFFFF), card2: Color(0xFFECEFF4), border: Color(0xFFD9DEE7), border2: Color(0xFFB4BDCC),
    text: Color(0xFF1B2436), ink: Color(0xFF121A2B), muted: Color(0xFF5B6476), soft: Color(0xFF414B5E),
    panel: Color(0xFFFFFFFF), surf: Color(0xFFFFFFFF), hi: Color(0xFFE0E5EE), focus: Color(0xFF1C2B4A),
    sel: Color(0xFF2B4168), ph1: Color(0xFFE6E9EF), ph2: Color(0xFFD6DBE4), phText: Color(0xFF8A93A5),
    heroFade: Color(0xFF0E1526), field: Color(0xFFFFFFFF), accent: Color(0xFF3D5A88), blue: Color(0xFF2B4168),
  );

  /// Papier : blanc cassé chaud, encre presque noire, rouge brique (interface « Magazine »).
  static const paper = Pal(
    light: true, bg: Color(0xFFF6F3EE), bar: Color(0xFFF6F3EE), sideTop: Color(0xFF2A2520), sideBottom: Color(0xFF1A1714),
    card: Color(0xFFFFFFFF), card2: Color(0xFFEDE8E0), border: Color(0xFFD6CFC4), border2: Color(0xFFB5AC9E),
    text: Color(0xFF1A1714), ink: Color(0xFF1A1714), muted: Color(0xFF5C564E), soft: Color(0xFF4A443D),
    panel: Color(0xFFFFFFFF), surf: Color(0xFFFFFFFF), hi: Color(0xFFE6DFD4), focus: Color(0xFF1A1714),
    sel: Color(0xFFA3241B), ph1: Color(0xFFE9E3D9), ph2: Color(0xFFDAD2C5), phText: Color(0xFF8C8478),
    heroFade: Color(0xFF1A1714), field: Color(0xFFFFFFFF), accent: Color(0xFFA3241B), blue: Color(0xFF1A1714),
  );

  /// Galerie : mur peint vert anglais, cartels ivoire (interface « Galerie » ; chaque salle a sa teinte, voir kRooms).
  static const gallery = Pal(
    light: false, quiet: true, bg: Color(0xFF1F2B28), bar: Color(0xFF1F2B28), sideTop: Color(0xFF2A3834), sideBottom: Color(0xFF18221F),
    card: Color(0xFF2B3935), card2: Color(0xFF273430), border: Color(0xFF3A4A45), border2: Color(0xFF52655F),
    text: Color(0xFFE4E6E0), ink: Color(0xFFF7F4EA), muted: Color(0xFFA9B4AE), soft: Color(0xFFC9D0C9),
    panel: Color(0xFF26332F), surf: Color(0xFF26332F), hi: Color(0xFF3B4C47), focus: Color(0xFFF7F4EA),
    sel: Color(0xFFAD5B3A), ph1: Color(0x24F7F4EA), ph2: Color(0x12F7F4EA), phText: Color(0xFF8A9891),
    heroFade: Color(0xFF1F2B28), field: Color(0xFF26332F), accent: Color(0xFFD4805C), blue: Color(0xFFAD5B3A),
  );
}

Pal _pal = Pal.dark;

/// Fond d'écran actif : le fond des pages devient un voile translucide de la couleur du thème,
/// posé sur l'image ([veil] = opacité du voile, de 0 à 1).
Pal _veiled(Pal p, double veil) {
  final a = veil.clamp(0.0, 1.0);
  return Pal(
    light: p.light, quiet: p.quiet, bg: p.bg.withValues(alpha: a), bar: p.bar.withValues(alpha: (a + .25).clamp(0.0, 1.0)),
    sideTop: p.sideTop.withValues(alpha: (a + .3).clamp(0.0, 1.0)), sideBottom: p.sideBottom.withValues(alpha: (a + .3).clamp(0.0, 1.0)),
    card: p.card, card2: p.card2, border: p.border, border2: p.border2, text: p.text, ink: p.ink, muted: p.muted, soft: p.soft,
    panel: p.panel, surf: p.surf, hi: p.hi, focus: p.focus, sel: p.sel, ph1: p.ph1, ph2: p.ph2, phText: p.phText,
    heroFade: p.heroFade.withValues(alpha: a), field: p.field, accent: p.accent, blue: p.blue,
  );
}

/// Active la palette sombre, claire, papier ou galerie (appelé avant de reconstruire l'interface).
/// [veil] : opacité du fond des pages quand un fond d'écran est affiché (null = pas de fond d'écran).
void setPalette(bool light, {bool paper = false, bool gallery = false, double? veil}) {
  final p = gallery ? Pal.gallery : paper ? Pal.paper : (light ? Pal.lightPal : Pal.dark);
  _pal = veil == null ? p : _veiled(p, veil);
}

/// Vrai quand un fond d'écran est affiché derrière les pages.
bool get kWallpaperOn => _pal.bg.a < 1;

bool get kLight => _pal.light;

/// Interface « Galerie » : les composants communs prennent une allure plus calme.
bool get kQuiet => _pal.quiet;

/// Police et graisse des grands titres (rangées, pages, fiches).
const kGalleryFont = 'Jost';
FontWeight titleWeight([FontWeight usual = FontWeight.w800]) => kQuiet ? FontWeight.w400 : usual;

/// Arrondi des cases et des affiches : angles nets, comme une œuvre encadrée, dans « Galerie ».
double kRound(double usual) => kQuiet ? 3 : usual;

/// Cadre de la case choisie.
Color get kFrame => kQuiet ? _pal.focus : Colors.white;
Color get kBg => _pal.bg;
Color get kBar => _pal.bar;
Color get kSideTop => _pal.sideTop;
Color get kSideBottom => _pal.sideBottom;
Color get kCard => _pal.card;
Color get kCard2 => _pal.card2;
Color get kBorder => _pal.border;
Color get kBorder2 => _pal.border2;
Color get kText => _pal.text;
Color get kInk => _pal.ink;
Color get kMuted => _pal.muted;
Color get kSoft => _pal.soft;
Color get kPanel => _pal.panel;
Color get kSurf => _pal.surf;
Color get kHi => _pal.hi;
Color get kFocus => _pal.focus;
Color get kSel => _pal.sel;
Color get kPhA => _pal.ph1;
Color get kPhB => _pal.ph2;
Color get kPhText => _pal.phText;
Color get kHeroFade => _pal.heroFade;
Color get kField => _pal.field;
Color get kAccent => _pal.accent; // bleu vif en sombre, bleu nuit doux en clair
Color get kBlue => _pal.blue;

ThemeData buildTheme({bool light = false, bool paper = false, bool gallery = false, double? veil}) {
  light = !gallery && (light || paper);
  setPalette(light, paper: paper, gallery: gallery, veil: veil);
  final p = _pal;
  final font = p.quiet ? kGalleryFont : null;
  final OutlinedBorder button = p.quiet ? RoundedRectangleBorder(borderRadius: BorderRadius.circular(3)) : const StadiumBorder();
  final base = ThemeData(
    fontFamily: font,
    brightness: light ? Brightness.light : Brightness.dark,
    useMaterial3: true,
    scaffoldBackgroundColor: p.bg,
    colorScheme: light
        ? ColorScheme.light(primary: p.sel, secondary: p.sel, surface: p.card, onSurface: p.text, onPrimary: Colors.white)
        : ColorScheme.dark(primary: kAccent, secondary: kAccent, surface: p.card2),
    splashFactory: InkRipple.splashFactory,
  );
  return base.copyWith(
    // avec un fond d'écran, les pages sont translucides : un fondu évite de voir deux pages glisser l'une sur l'autre
    pageTransitionsTheme: veil == null
        ? null
        : const PageTransitionsTheme(builders: {
            TargetPlatform.android: FadeForwardsPageTransitionsBuilder(),
            TargetPlatform.iOS: FadeForwardsPageTransitionsBuilder(),
            TargetPlatform.macOS: FadeForwardsPageTransitionsBuilder(),
            TargetPlatform.windows: FadeForwardsPageTransitionsBuilder(),
            TargetPlatform.linux: FadeForwardsPageTransitionsBuilder(),
          }),
    textTheme: base.textTheme.apply(bodyColor: p.text, displayColor: p.ink),
    iconTheme: IconThemeData(color: p.ink),
    dividerColor: p.border,
    appBarTheme: AppBarTheme(
        backgroundColor: p.bar, elevation: 0, surfaceTintColor: Colors.transparent,
        foregroundColor: p.ink, iconTheme: IconThemeData(color: p.ink)),
    dialogTheme: DialogThemeData(backgroundColor: p.panel, surfaceTintColor: Colors.transparent),
    popupMenuTheme: PopupMenuThemeData(color: p.panel, surfaceTintColor: Colors.transparent,
        textStyle: TextStyle(fontFamily: font, color: p.text, fontSize: 14)),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: light ? const Color(0xFF17233F) : const Color(0xFF1C2029),
      contentTextStyle: TextStyle(fontFamily: font, color: Colors.white, fontWeight: FontWeight.w600),
      behavior: SnackBarBehavior.floating,
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: p.field,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      hintStyle: TextStyle(color: p.muted),
      labelStyle: TextStyle(color: p.muted),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: p.border2)),
      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: p.border2)),
      focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: p.sel, width: 2)),
    ),
    // Bouton principal : blanc sur sombre, bleu plein sur clair.
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: light ? p.sel : (p.quiet ? p.ink : Colors.white),
        foregroundColor: light ? Colors.white : Colors.black,
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
        shape: button,
        textStyle: TextStyle(fontFamily: font, fontWeight: p.quiet ? FontWeight.w500 : FontWeight.w800, fontSize: 15),
      ).copyWith(
        side: WidgetStateBorderSide.resolveWith(
            (st) => st.contains(WidgetState.focused) ? BorderSide(color: light ? p.focus : kAccent, width: 4) : BorderSide.none),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: p.ink,
        backgroundColor: p.ink.withValues(alpha: 0.06),
        side: BorderSide(color: p.ink.withValues(alpha: 0.25)),
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
        shape: button,
        textStyle: TextStyle(fontFamily: font, fontWeight: p.quiet ? FontWeight.w400 : FontWeight.w600, fontSize: 15),
      ).copyWith(
        side: WidgetStateBorderSide.resolveWith((st) => st.contains(WidgetState.focused)
            ? BorderSide(color: p.focus, width: 3)
            : BorderSide(color: p.ink.withValues(alpha: 0.25))),
      ),
    ),
    // Options (choix) : forme rectangulaire arrondie, bien distincte des boutons « pilule ».
    //  choisie  = bleu plein + texte blanc gras + coche ✓ ;
    //  non choisie = fond neutre, contour fin, texte normal ;
    //  sous la télécommande = gros contour (blanc sur sombre, bleu foncé sur clair).
    chipTheme: base.chipTheme.copyWith(
      color: WidgetStateProperty.resolveWith((st) {
        if (st.contains(WidgetState.selected)) return p.sel;
        if (st.contains(WidgetState.focused)) return p.hi;
        return light ? p.card2 : p.card2;
      }),
      side: WidgetStateBorderSide.resolveWith((st) {
        if (st.contains(WidgetState.focused)) return BorderSide(color: p.focus, width: 3);
        if (st.contains(WidgetState.selected)) return BorderSide(color: light ? p.sel : Colors.white, width: 2);
        return BorderSide(color: p.border2, width: 1.2);
      }),
      labelStyle: WidgetStateTextStyle.resolveWith((st) => TextStyle(
          fontFamily: font,
          color: st.contains(WidgetState.selected) ? Colors.white : p.text,
          fontWeight: st.contains(WidgetState.selected) ? FontWeight.w800 : FontWeight.w500)),
      checkmarkColor: Colors.white,
      iconTheme: IconThemeData(color: p.ink),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
    ),
    textButtonTheme: TextButtonThemeData(
      style: ButtonStyle(
        foregroundColor: WidgetStatePropertyAll(light ? p.sel : Colors.white),
        side: WidgetStateBorderSide.resolveWith(
            (st) => st.contains(WidgetState.focused) ? BorderSide(color: p.focus, width: 3) : BorderSide.none),
        shape: WidgetStatePropertyAll(button),
        padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 18, vertical: 12)),
      ),
    ),
    // Interrupteur : activé = bleu plein + coche dans le rond ; désactivé = gris avec contour.
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith((st) => st.contains(WidgetState.selected) ? Colors.white : p.muted),
      trackColor: WidgetStateProperty.resolveWith((st) => st.contains(WidgetState.selected) ? p.sel : p.card2),
      trackOutlineColor: WidgetStateProperty.resolveWith(
          (st) => st.contains(WidgetState.selected) ? p.sel : (st.contains(WidgetState.focused) ? p.focus : p.border2)),
      thumbIcon: WidgetStateProperty.resolveWith(
          (st) => st.contains(WidgetState.selected) ? Icon(Icons.check, color: p.sel, size: 16) : null),
    ),
    sliderTheme: SliderThemeData(
      activeTrackColor: p.sel,
      inactiveTrackColor: p.border2,
      thumbColor: p.sel,
      overlayColor: p.sel.withValues(alpha: .2),
      valueIndicatorColor: p.sel,
    ),
    // Boutons-icônes (Modifier, Supprimer…) : bien visibles quand la télécommande est dessus.
    iconButtonTheme: IconButtonThemeData(
      style: ButtonStyle(
        backgroundColor: WidgetStateProperty.resolveWith((st) => st.contains(WidgetState.focused) ? p.sel : null),
        foregroundColor: WidgetStateProperty.resolveWith((st) => st.contains(WidgetState.focused) ? Colors.white : p.ink),
        side: WidgetStateBorderSide.resolveWith(
            (st) => st.contains(WidgetState.focused) ? BorderSide(color: p.focus, width: 3) : BorderSide.none),
      ),
    ),
    listTileTheme: ListTileThemeData(selectedColor: p.sel, iconColor: p.ink, textColor: p.text),
    // menus déroulants et listes : ligne choisie bien visible de loin
    focusColor: p.sel.withValues(alpha: light ? .3 : .65),
    progressIndicatorTheme: ProgressIndicatorThemeData(color: p.sel, linearTrackColor: p.ink.withValues(alpha: .12)),
  );
}

/// Facteur d'échelle selon la taille d'écran (téléphone / tablette / TV).
double uiScale(BuildContext context) {
  final w = MediaQuery.sizeOf(context).shortestSide;
  if (w < 500) return 0.82;
  if (w < 800) return 1.0;
  return 1.1;
}

bool isWide(BuildContext context) => MediaQuery.sizeOf(context).width >= 760;

/// Échelle des cases (même logique que la version Windows) : 1 pour une zone de contenu
/// d'environ 1100 × 760 ; plus petit sur téléphone, plus grand sur grand écran / TV.
double scaleFor(double w, double h, bool phone) {
  if (phone) return clampK(w / 700, .5, .9);
  final k = w / 1100 < h / 760 ? w / 1100 : h / 760;
  return clampK(k, .55, 1.6);
}

double clampK(double v, double lo, double hi) => v < lo ? lo : (v > hi ? hi : v);

/// Téléphone (en portrait ou en paysage) — une TV Android fait souvent 960 × 540 : ce n'est pas un téléphone.
/// Les téléphones allongés (412 × 915…) restent des téléphones.
bool isPhone(BuildContext context) {
  final s = MediaQuery.sizeOf(context);
  return s.shortestSide < 480 || (s.shortestSide < 600 && s.longestSide < 900);
}

/// Mise à l'échelle transmise aux pages (calculée d'après la zone de contenu réelle).
class UiK extends InheritedWidget {
  final double k;
  final bool phone;

  /// Marge gauche / droite des rangées ; null = celle par défaut. Une page qui a sa propre marge la donne
  /// ici : toutes ses rangées commencent alors au même endroit.
  final double? inset;
  const UiK({super.key, required this.k, required this.phone, this.inset, required super.child});
  static UiK of(BuildContext c) => c.dependOnInheritedWidgetOfExactType<UiK>() ?? const UiK(k: 1, phone: false, child: SizedBox());
  @override
  bool updateShouldNotify(UiK old) => old.k != k || old.phone != phone || old.inset != inset;
}
