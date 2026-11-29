#!/usr/bin/env bash
# Génère les dossiers Android / iOS puis applique les réglages de l'application.
set -euo pipefail
cd "$(dirname "$0")/.."
# PLATFORMS permet d'ajouter windows ou macos (versions de bureau, même code que l'application mobile)
flutter create --org com.asvind --project-name iptv_player --platforms "${PLATFORMS:-android,ios}" --no-pub .
rm -f test/widget_test.dart
python3 tool/patch_platforms.py
flutter pub get
dart run flutter_launcher_icons
# icônes Windows / Mac seulement quand ces dossiers existent
if [ -d windows/runner ] || [ -d macos/Runner ]; then dart run flutter_launcher_icons -f tool/icons_desktop.yaml; fi
