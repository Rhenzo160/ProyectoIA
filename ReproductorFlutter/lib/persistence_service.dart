import 'package:shared_preferences/shared_preferences.dart';


class PersistenceService {
  // Guardar la ruta de la carpeta que elegiste
  Future<void> saveFolder(String path) async {
    final prefs = await SharedPreferences.getInstance();
    final folders = prefs.getStringList('folders') ?? [];
    if (!folders.contains(path)) {
      folders.add(path);
      await prefs.setStringList('folders', folders);
    }
  }

  // Leer las carpetas guardadas
  Future<List<String>> getFolders() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getStringList('folders') ?? [];
  }
}