class AppConstants {
  static const String appName = 'Oarfish';
  static const String appVersion = '1.0.0';

  // Instance slots count (strictly 4)
  static const int maxInstances = 4;

  // Maximum rolling backups retained per instance
  static const int maxBackupsPerInstance = 5;

  // Supported ROM extensions
  static const List<String> gbaExtensions = ['.gba'];
  static const List<String> ndsExtensions = ['.nds'];
  static const List<String> supportedRomExtensions = ['.gba', '.nds'];

  // Supported save extensions
  static const List<String> gbaSaveExtensions = ['.sav'];
  static const List<String> ndsSaveExtensions = ['.sav', '.dsv'];
  static const List<String> supportedSaveExtensions = ['.sav', '.dsv'];

  // DeSmuME DSV Magic Footer string (512 bytes)
  static const String desmumeFooterMagic =
      '|<--Fit concentric circles here to make this headline simpler-->|';
  static const int desmumeFooterSize = 512;

  // Standard Pokemon GBA 128KB Flash size
  static const int gbaPokemonSaveSize = 131072; // 128 KB
  // Standard Pokemon NDS 512KB Flash size
  static const int ndsPokemonSaveSize = 524288; // 512 KB
  // NDS DSV with 512B footer
  static const int ndsPokemonDsvSize = ndsPokemonSaveSize + desmumeFooterSize; // 524800

  // Database
  static const String databaseName = 'pokevault_v1.db';
  static const int databaseVersion = 1;
}
