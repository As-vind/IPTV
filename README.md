# IPTV Player — Android, Android TV, iPad, Windows, Mac

Application IPTV conçue par **Asvind** : listes **M3U** et comptes **Xtream Codes**,
chaînes classées par pays, fiches films / séries / acteurs, profils, reprise de lecture.
Une seule application (Flutter) pour tous les appareils : même design et mêmes fonctions partout.

## Télécharger
Chaque modification publiée sur `main` est compilée automatiquement (onglet **Actions**)
et publiée dans **Releases** :

- `IPTV-Player-x.y.apk` → téléphone, tablette et box **Android TV**
- `IPTV-Player-x.y.ipa` → **iPad / iPhone**, à installer avec *Sideloadly* ou *AltStore*
- `IPTV-Player-x.y-Windows-Setup.exe` → **Windows** (sans droits administrateur). Il remplace l'ancienne version
  Python et reprend ses sources, profils et favoris au premier lancement. Version sans installation : `…-Windows-Portable.zip`
- `IPTV-Player-x.y-Mac.zip` → **Mac** (la première fois : clic droit → Ouvrir)

## Fonctions
- Accueil : bannière, *Reprendre la lecture*, *Les chaînes du moment* (LIVE + programme en cours),
  films / séries en ce moment, catégories, nouveautés
- Chaînes TV par pays et catégories, zapping (télécommande ↑ ↓), programme en cours (EPG Xtream)
- Fiches films / séries : fond, affiche, synopsis, genres, note, âge, bande-annonce, saisons, épisodes
- Fiches acteurs : photo, biographie, filmographie, titres disponibles dans votre liste (clé TMDB)
- Profils « Qui regarde ? » avec avatar, code PIN et profil enfant
- Lecteur : pistes audio, sous-titres, reprise automatique, épisode suivant
- Navigation à la télécommande (Android TV)
- Ordinateur : plein écran (F11, F ou double-clic dans le lecteur), liste M3U glissée sur la fenêtre ou ouverte
  avec « Ouvrir avec → IPTV Player »

## Publication sur les stores
Voir [`store/STORES.md`](store/STORES.md) (comptes, secrets GitHub, fiches, confidentialité).

## Structure
- `lib/core` : M3U, Xtream, pays, TMDB, état (profils, favoris, reprise)
- `lib/ui` : écrans
- `tool/` : génération des dossiers Android / iOS / Windows / Mac en compilation, installateur Windows (`windows_installer.iss`)
