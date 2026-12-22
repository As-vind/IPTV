import 'dart:io';

/// Efface un dossier de test. L'actualisation en arrière-plan d'une application déjà fermée peut encore y finir
/// l'écriture d'un fichier de cache pendant l'effacement : on recommence alors jusqu'à ce qu'elle ait fini.
Future<void> wipe(Directory dir) async {
  for (var i = 0;; i++) {
    try {
      if (dir.existsSync()) await dir.delete(recursive: true);
      return;
    } on FileSystemException {
      if (i == 50) rethrow;
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
  }
}
