import 'dart:io' show Platform;
import 'package:flutter/foundation.dart' show kIsWeb;

/// Constantes globales de la aplicación Galingo
class AppConstants {
  AppConstants._();

  static const String appName = 'Galingo';
  static const String appTagline = 'Aprende galego, paso a paso';
  static const String appVersion = '1.5.1';

  // ─── Backend (telemetría + voz) ───────────────────────────────────────────
  /// URL base del backend. En la beta se compila con:
  ///   --dart-define=API_BASE_URL=https://<tu-backend>
  /// Sin override cae a localhost / 10.0.2.2 (desarrollo).
  static const String _apiBaseUrlOverride =
      String.fromEnvironment('API_BASE_URL');

  static String get apiBaseUrl {
    if (_apiBaseUrlOverride.isNotEmpty) return _apiBaseUrlOverride;
    if (kIsWeb) return 'http://localhost:8000';
    try {
      if (Platform.isAndroid) return 'http://10.0.2.2:8000';
    } catch (_) {}
    return 'http://localhost:8000';
  }

  // Hive Box Names
  static const String progressBoxName = 'galingo_progress';
  static const String userBoxName = 'galingo_user';
  static const String settingsBoxName = 'galingo_settings';
  static const String telemetryBoxName = 'galingo_telemetry';

  // Asset Paths
  static const String gabiHappyImage = 'assets/images/gabi_happy.png';
  static const String a1CourseJson = 'assets/content/a1_course.json';

  // XP & Gamification
  static const int xpPerLesson = 10;
  static const int xpPerPerfectLesson = 15;
  static const int streakBonusXp = 5;

  // Voz / ASR (sherpa-onnx + Whisper, 100 % no dispositivo)
  /// Similitud mínima (Levenshtein fonético) para aprobar un exercicio de voz.
  /// Axustado ó ASR on-device: ~94 % de acertos en audio correcto e 0 falsos
  /// positivos en frases cruzadas.
  static const double speechPassThreshold = 0.65;

  /// Umbral para el mensaje intermedio ("case").
  static const double speechAlmostThreshold = 0.5;

  // Niveles
  static const String levelA1 = 'A1';
  static const String levelA2 = 'A2';

  /// Niveles habilitados actualmente en el desarrollo.
  /// A2/B1/B2 están desactivados temporalmente (contenido en pausa);
  /// sus JSON se conservan pero no se muestran en la UI.
  static const List<String> enabledLevels = <String>[levelA1];

  /// ¿Hay más de un nivel disponible para cambiar desde la UI?
  static bool get hasMultipleLevels => enabledLevels.length > 1;

  // Timing
  static const Duration exerciseTransitionDuration =
      Duration(milliseconds: 400);
  static const Duration gabiBounceDuration = Duration(milliseconds: 1800);

  // Diseño - breakpoints para macOS desktop
  static const double maxContentWidth = 800.0;
  static const double sidebarWidth = 300.0;
  static const double minWindowWidth = 500.0;
  static const double minWindowHeight = 700.0;
}
