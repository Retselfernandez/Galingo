import 'package:flutter/material.dart';
import 'dart:async';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:go_router/go_router.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/theme/galingo_colors.dart';
import '../../../core/router/app_router.dart';
import '../../../core/constants/app_constants.dart';
import '../../../core/ml/hlr_engine.dart';
import '../../../core/services/audio_service.dart';
import '../../../data/datasources/mock/content_service.dart';
import '../../../data/models/exercise_model.dart';
import '../../../data/models/lesson_model.dart';
import 'package:galingo/l10n/app_localizations.dart';
import '../../providers/progress_provider.dart';
import '../../providers/settings_provider.dart';
import '../../../core/services/telemetry_service.dart';
import '../../../core/services/asr_service.dart';
import '../../widgets/speech/speech_exercise.dart';
import '../../../core/utils/answer_validator.dart';
import '../../widgets/gabi/gabi_widget.dart';

/// LessonScreen — pantalla de lección con ejercicios progresivos
class LessonScreen extends ConsumerStatefulWidget {
  final String lessonId;

  /// Si se proporciona, se usa esta lección en lugar de cargarla por id
  /// (modo "repaso": lección generada dinámicamente desde el historial).
  final LessonModel? overrideLesson;

  const LessonScreen({super.key, required this.lessonId, this.overrideLesson});

  @override
  ConsumerState<LessonScreen> createState() => _LessonScreenState();
}

class _LessonScreenState extends ConsumerState<LessonScreen> {
  LessonModel? _lesson;
  String _unitLevel =
      'A1'; // L4: nivel real de la unidad padre (evita startsWith mágico)
  int _currentExerciseIndex = 0;
  String? _selectedAnswer;
  bool _isAnswered = false;
  bool _isCorrect = false;
  int _xpEarned = 0;
  int _lives = 5;
  bool _isLoading = true;
  List<String> _shuffledOptions = [];
  List<String> _orderPool = [];
  List<String> _orderChosen = [];

  final TextEditingController _translationController = TextEditingController();
  // Registra el resultado del primer intento de cada ejercicio: { exerciseId: isCorrect }
  final Map<String, bool> _firstAttemptResults = {};

  @override
  void initState() {
    super.initState();
    _loadLesson();
  }

  @override
  void dispose() {
    _translationController.dispose();
    super.dispose();
  }

  void _prepareCurrentExerciseOptions() {
    if (_lesson == null) return;
    final exercise = _lesson!.exercises[_currentExerciseIndex];
    _shuffledOptions = List<String>.from(exercise.options)..shuffle();
    if (exercise.type == ExerciseType.ordering) {
      _orderPool = List<String>.from(exercise.options)..shuffle();
      _orderChosen = [];
      _translationController.clear();
    }
  }

  /// Ejercicios que se responden escribiendo (caja de texto).
  /// Un `fill_blank` es de escribir si no tiene opciones o si la respuesta no
  /// está entre ellas (en ese caso `options` actúa de pista, p. ej. el infinitivo).
  bool _showsTextInput(dynamic e) =>
      e.type == ExerciseType.translation ||
      e.type == ExerciseType.reading ||
      e.type == ExerciseType.dictation ||
      (e.type == ExerciseType.fillBlank &&
          !(e.options as List).contains(e.correctAnswer));

  /// Reproduce automáticamente el audio del ejercicio actual, si lo tiene.
  void _maybeAutoPlayAudio() {
    final lesson = _lesson;
    if (lesson == null || lesson.exercises.isEmpty) return;
    final asset = lesson.exercises[_currentExerciseIndex].audioAsset;
    if (asset == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      AudioService.instance.playAsset(asset);
    });
  }

  Future<void> _loadLesson() async {
    final dynamic lesson = widget.overrideLesson ??
        await ContentService.instance.findLessonById(widget.lessonId);
    // L4: determinar el nivel real de la unidad que contiene esta lección
    final parentUnit =
        await ContentService.instance.findUnitForLesson(widget.lessonId);
    if (lesson != null) {
      final language = ref.read(settingsProvider).language;
      final localizedExercises = lesson.exercises.map<ExerciseModel>((e) {
        return (e as ExerciseModel).localize(language.name);
      }).toList();

      setState(() {
        _lesson = lesson.copyWith(exercises: localizedExercises);
        _unitLevel = parentUnit?.level ?? 'A1'; // L4: nivel real
        _isLoading = false;
        _prepareCurrentExerciseOptions();
      });
      _maybeAutoPlayAudio();
    } else {
      setState(() {
        _isLoading = false;
      });
    }
  }

  bool get _isLastExercise =>
      _lesson != null && _currentExerciseIndex >= _lesson!.exercises.length - 1;

  bool _isFuzzyEqual(String userText, String targetText) {
    return AnswerValidator.isEquivalent(userText, targetText);
  }

  int _calculateVariableXp(dynamic exercise) {
    double difficulty = 0.2; // Dificultad base A1

    // Aumentar dificultad por tipo de ejercicio
    if (exercise.type == ExerciseType.translation) {
      difficulty += 0.4;
    }
    if (exercise.type == ExerciseType.speech) {
      difficulty += 0.4;
    } else if (exercise.type == ExerciseType.matching) {
      difficulty += 0.2;
    } else if (exercise.type == ExerciseType.fillBlank) {
      difficulty += 0.1;
    }

    // L4: usar _unitLevel en lugar de startsWith('a2') para determinar dificultad
    final isA2orAbove =
        _unitLevel == 'A2' || _unitLevel == 'B1' || _unitLevel == 'B2';
    if (isA2orAbove) {
      difficulty += 0.3;
    }

    final double cleanDifficulty = difficulty.clamp(0.1, 1.0);
    return (exercise.xpReward * (1.0 + cleanDifficulty)).round();
  }

  double _getExerciseDifficulty(dynamic exercise) {
    double d = 0.2;
    if (exercise.type == ExerciseType.translation) d += 0.4;
    if (exercise.type == ExerciseType.speech) d += 0.4;
    if (exercise.type == ExerciseType.matching) d += 0.2;
    if (exercise.type == ExerciseType.fillBlank) d += 0.1;
    // L4: usar _unitLevel en lugar de startsWith('a2')
    if (_unitLevel == 'A2' || _unitLevel == 'B1' || _unitLevel == 'B2') {
      d += 0.3;
    }
    return d.clamp(0.1, 1.0);
  }

  void _checkAnswer(String answer) {
    if (_isAnswered) return;
    final exercise = _lesson!.exercises[_currentExerciseIndex];

    final bool correct = switch (exercise.type) {
      ExerciseType.speech => textSimilarity(answer, exercise.correctAnswer) >=
          AppConstants.speechPassThreshold,
      // El InteractiveMatchingWidget solo llama a onCompleted cuando TODOS los
      // pares son correctos, así que completar el emparejamiento es un acierto.
      ExerciseType.matching => true,
      ExerciseType.translation ||
      ExerciseType.reading ||
      ExerciseType.ordering ||
      ExerciseType.dictation =>
        _isFuzzyEqual(answer, exercise.correctAnswer),
      ExerciseType.fillBlank => exercise.options.isEmpty
          ? _isFuzzyEqual(answer, exercise.correctAnswer)
          : answer == exercise.correctAnswer,
      ExerciseType.multipleChoice ||
      ExerciseType.image ||
      ExerciseType.audio =>
        answer == exercise.correctAnswer,
    };

    // Registrar resultado del primer intento
    if (!_firstAttemptResults.containsKey(exercise.id)) {
      _firstAttemptResults[exercise.id] = correct;
    }

    setState(() {
      _selectedAnswer = answer;
      _isAnswered = true;
      _isCorrect = correct;
      if (correct) {
        _xpEarned += _calculateVariableXp(exercise);
        HapticFeedback.lightImpact();
        AudioService.instance.playSuccess();
      } else {
        _lives--;
        HapticFeedback.vibrate();
        AudioService.instance.playError();
      }
    });
  }

  Future<void> _nextExercise() async {
    // Finalizar SIEMPRE tiene prioridad: terminar la lección nunca debe
    // bloquearse por quedarse sin vidas.
    if (_isLastExercise) {
      await _completeLesson();
      return;
    }
    if (_lives <= 0) {
      _showNoLivesDialog();
      return;
    }
    _translationController.clear();
    setState(() {
      _currentExerciseIndex++;
      _selectedAnswer = null;
      _isAnswered = false;
      _isCorrect = false;
      _prepareCurrentExerciseOptions();
    });
    _maybeAutoPlayAudio();
  }

  /// Reinicia la lección desde el principio (usado desde el diálogo de vidas).
  void _retryLesson() {
    _translationController.clear();
    setState(() {
      _lives = 5;
      _currentExerciseIndex = 0;
      _selectedAnswer = null;
      _isAnswered = false;
      _isCorrect = false;
      _firstAttemptResults.clear();
      _xpEarned = 0;
      _prepareCurrentExerciseOptions();
    });
    _maybeAutoPlayAudio();
  }

  /// Constrúe os eventos HLR da sesión (a proba de erros: nunca debe
  /// impedir que a lección se marque como completada).
  List<HlrEvent> _buildSessionEvents(dynamic lesson, dynamic progress) {
    final events = <HlrEvent>[];
    if (progress == null) return events;
    for (final exercise in lesson.exercises) {
      if (!_firstAttemptResults.containsKey(exercise.id)) continue;
      final wordId = exercise.correctAnswer as String;
      final stats = progress.wordRepetitionHistory[wordId];
      final s = stats != null ? (stats['s'] as int? ?? 0) : 0;
      final f = stats != null ? (stats['f'] as int? ?? 0) : 0;
      double t = 1.0;
      try {
        final lp = stats?['lastPracticed'];
        if (lp is String) {
          final diff = DateTime.now().difference(DateTime.parse(lp)).inMinutes;
          t = (diff / 1440.0).clamp(0.001, 30.0);
        }
      } catch (_) {}
      events.add(HlrEvent(
        wordId: wordId,
        d: _getExerciseDifficulty(exercise),
        s: s,
        f: f,
        t: t,
        p: _firstAttemptResults[exercise.id] == true ? 1.0 : 0.0,
      ));
    }
    return events;
  }

  Future<void> _completeLesson() async {
    final lesson = _lesson!;
    final isReview = widget.overrideLesson != null;
    final progress = ref.read(progressNotifierProvider).valueOrNull;
    final level = progress?.currentLevel ?? 'A1';

    // 1) Eventos da sesión (non crítico; a proba de erros).
    List<HlrEvent> events = const [];
    try {
      events = _buildSessionEvents(lesson, progress);
    } catch (e) {
      debugPrint('Erro construíndo eventos: $e');
    }

    // 2) Marcar a lección / rexistrar o repaso (CRÍTICO: ten que executarse
    //    sempre, para que a lección quede completada e se poida avanzar).
    try {
      if (isReview) {
        await ref
            .read(progressNotifierProvider.notifier)
            .recordReviewSession(sessionEvents: events);
      } else {
        final units = await ContentService.instance.loadUnitsForLevel(level);
        final parentUnit = units.firstWhere(
          (u) => u.lessons.any((l) => l.id == lesson.id),
          orElse: () => units.first,
        );
        await ref.read(progressNotifierProvider.notifier).completeLesson(
              lessonId: lesson.id,
              unitId: parentUnit.id,
              xpEarned: _xpEarned,
              allLessonIdsInUnit: parentUnit.lessons.map((l) => l.id).toList(),
              sessionEvents: events,
            );
      }
    } catch (e, st) {
      debugPrint('Erro completando a lección: $e\n$st');
    }

    // 3) Telemetría (non crítico).
    try {
      TelemetryService.instance.enqueueEvents(
        events
            .map((e) => {
                  'event_id':
                      '${e.wordId}_${DateTime.now().millisecondsSinceEpoch}_${events.indexOf(e)}',
                  'user_id': TelemetryService.instance.userId,
                  'item_id': e.wordId,
                  'resultado': e.p,
                  'intervalo_dias': e.t,
                  'aciertos': e.s,
                  'fallos': e.f,
                  'dificultad': e.d,
                })
            .toList(),
      );
      unawaited(TelemetryService.instance.sync());
    } catch (e) {
      debugPrint('Erro de telemetría: $e');
    }

    if (mounted) {
      _showCompletionDialog();
    }
  }

  void _showNoLivesDialog() {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        backgroundColor: context.cardBg,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        title: Row(
          children: [
            const Text('💔', style: TextStyle(fontSize: 28)),
            const SizedBox(width: 10),
            Flexible(
              child: Text(
                AppLocalizations.of(context)!.noLivesTitle,
                style: const TextStyle(fontWeight: FontWeight.w900),
              ),
            ),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              AppLocalizations.of(context)!.noLivesText,
              style: TextStyle(color: context.textSecondary, height: 1.4),
            ),
            const SizedBox(height: 12),
            Text(
              AppLocalizations.of(context)!.noLivesRetry,
              style: TextStyle(
                color: context.accent,
                fontWeight: FontWeight.bold,
                fontSize: 12,
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.of(context).pop();
              _retryLesson();
            },
            child: Text(AppLocalizations.of(context)!.retryLesson),
          ),
          FilledButton(
            onPressed: () {
              Navigator.of(context).pop();
              context.go(AppRoutes.home);
            },
            child: Text(AppLocalizations.of(context)!.backToPath),
          ),
        ],
      ),
    );
  }

  void _showCompletionDialog() {
    AudioService.instance.playLevelUp();
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) => _LessonCompletedDialog(
        xpEarned: _xpEarned,
        lessonTitle: _lesson?.title ?? '',
        onContinue: () {
          Navigator.of(context).pop();
          context.go(AppRoutes.home);
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    // A cabeceira da lección é do fondo do tema (clara en modo claro), así que
    // as iconas da barra de estado deben ser escuras para verse.
    final base =
        isDark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: base.copyWith(
        statusBarColor: Colors.transparent,
        systemNavigationBarColor:
            isDark ? AppTheme.backgroundDark : Colors.white,
        systemNavigationBarIconBrightness:
            isDark ? Brightness.light : Brightness.dark,
      ),
      child: _buildScaffold(context),
    );
  }

  Widget _buildScaffold(BuildContext context) {
    if (_isLoading) {
      return const Scaffold(
        body: Center(child: CircularProgressIndicator()),
      );
    }

    if (_lesson == null) {
      return Scaffold(
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('❌', style: TextStyle(fontSize: 48)),
              const SizedBox(height: 12),
              Text(AppLocalizations.of(context)!
                  .lessonNotFound(widget.lessonId)),
              const SizedBox(height: 16),
              FilledButton(
                onPressed: () => context.go(AppRoutes.home),
                child: Text(AppLocalizations.of(context)!.backToHome),
              ),
            ],
          ),
        ),
      );
    }

    final lesson = _lesson!;
    final exercise = lesson.exercises[_currentExerciseIndex];
    final totalExercises = lesson.exercises.length;
    final progress = (_currentExerciseIndex + 1) / totalExercises;

    return Scaffold(
      body: Column(
        children: [
          // ── Header con progress bar ──────────────────────────────────
          _buildHeader(context, lesson, progress),

          // ── Contenido del ejercicio ──────────────────────────────────
          Expanded(
            child: Center(
              child: Container(
                constraints: const BoxConstraints(
                    maxWidth: AppConstants.maxContentWidth),
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      // Pregunta + opciones
                      _buildExerciseCard(context, exercise),

                      const SizedBox(height: 10),

                      // Feedback de respuesta correcta/incorrecta
                      if (_isAnswered)
                        _buildAnswerFeedback(context, exercise.explanation),
                    ],
                  ),
                ),
              ),
            ),
          ),

          // ── Barra inferior fija: botón de seguir / confirmar ─────────
          _buildBottomBar(context),
        ],
      ),
    );
  }

  Widget _buildHeader(
      BuildContext context, LessonModel lesson, double progress) {
    // Android 15+/16 (edge-to-edge): engade o alto da barra de estado para que
    // o título e o botón de pechar non queden debaixo dela.
    final topInset = MediaQuery.of(context).padding.top;
    return Container(
      padding: EdgeInsets.fromLTRB(16, 12 + topInset, 16, 12),
      decoration: BoxDecoration(
        color: context.cardBg,
        boxShadow: [
          BoxShadow(
            color: AppTheme.primaryBlue.withValues(alpha: 0.08),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: SafeArea(
        bottom: false,
        child: Row(
          children: [
            IconButton(
              icon: const Icon(Icons.close_rounded),
              color: context.textSecondary,
              onPressed: () => context.go(AppRoutes.home),
              tooltip: AppLocalizations.of(context)!.exitLesson,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    lesson.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                  ),
                  const SizedBox(height: 4),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: LinearProgressIndicator(
                      value: progress,
                      color: context.accent,
                      minHeight: 6,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            // XP actual — Se oculta en pantallas muy estrechas
            if (MediaQuery.of(context).size.width > 480) ...[
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: AppTheme.accentGold.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text('⭐', style: TextStyle(fontSize: 14)),
                    const SizedBox(width: 4),
                    Text(
                      '$_xpEarned XP',
                      style: const TextStyle(
                        color: AppTheme.accentGold,
                        fontWeight: FontWeight.w700,
                        fontSize: 13,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
            ],
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                color: AppTheme.errorRed.withValues(alpha: 0.15),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text('❤️', style: TextStyle(fontSize: 14)),
                  const SizedBox(width: 4),
                  Text(
                    '$_lives',
                    style: const TextStyle(
                      color: AppTheme.errorRed,
                      fontWeight: FontWeight.w700,
                      fontSize: 13,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Text(
              '${_currentExerciseIndex + 1}/${lesson.exercises.length}',
              style: Theme.of(context).textTheme.labelMedium?.copyWith(
                    color: context.textSecondary,
                  ),
            ),
          ],
        ),
      ),
    );
  }

  /// Enunciado mostrado: en ejercicios con audio oculta el guion «…» y el
  /// prefijo "Audio:" para no revelar lo que hay que escuchar.
  String _displayQuestion(dynamic exercise) {
    var q = exercise.question as String;
    if (exercise.audioAsset != null) {
      q = q
          .replaceAll(RegExp(r'«[^»]*»'), '')
          .replaceAll(RegExp(r'^\s*Audio:\s*'), '')
          .replaceAll(RegExp(r'\s{2,}'), ' ')
          .trim();
    }
    if (exercise.type == ExerciseType.image) {
      // Quitar las opciones entre paréntesis: ahora se muestran como imágenes.
      q = q.replaceAll(RegExp(r'\s*\([^)]*\)\s*$'), '').trim();
    }
    return q.isEmpty ? (exercise.question as String) : q;
  }

  Widget _buildQuestionText(BuildContext context, dynamic exercise) {
    final text = _displayQuestion(exercise);
    if (exercise.type == ExerciseType.fillBlank && text.contains('_____')) {
      final answerToShow = _selectedAnswer ?? '_____';
      final parts = text.split('_____');
      return RichText(
        text: TextSpan(
          style: Theme.of(context).textTheme.titleLarge?.copyWith(
                color: Theme.of(context).colorScheme.onSurface,
                fontWeight: FontWeight.w700,
              ),
          children: [
            TextSpan(text: parts[0]),
            TextSpan(
              text: ' $answerToShow ',
              style: TextStyle(
                color: _isAnswered
                    ? (_isCorrect ? AppTheme.successGreen : AppTheme.errorRed)
                    : context.accent,
                decoration: TextDecoration.underline,
                fontWeight: FontWeight.w900,
              ),
            ),
            if (parts.length > 1) TextSpan(text: parts[1]),
          ],
        ),
      );
    }
    return Text(
      text,
      style: Theme.of(context).textTheme.titleLarge?.copyWith(
            fontWeight: FontWeight.w700,
          ),
    );
  }

  Widget _buildExerciseCard(BuildContext context, dynamic exercise) {
    return Card(
      elevation: 0,
      color: Theme.of(context).cardTheme.color,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Tipo de ejercicio
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
              decoration: BoxDecoration(
                color: context.accentSoft,
                borderRadius: BorderRadius.circular(20),
              ),
              child: Text(
                _exerciseLabel(context, exercise),
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: context.accent,
                      fontWeight: FontWeight.w700,
                    ),
              ),
            ),
            const SizedBox(height: 12),

            // Pregunta
            _buildQuestionText(context, exercise),
            // Audio del ejercicio (escucha / dictado)
            if (exercise.audioAsset != null) ...[
              const SizedBox(height: 12),
              _buildListenButton(context, exercise),
            ],
            // Pista (options usadas como axuda en exercicios de escribir)
            if (_showsTextInput(exercise) &&
                (exercise.options as List).isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Text(
                  '💡 ${(exercise.options as List).join(' / ')}',
                  style: TextStyle(
                    color: context.textSecondary,
                    fontStyle: FontStyle.italic,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            const SizedBox(height: 14),

            // Opciones de texto (multiple choice / fill blank)
            if (_shuffledOptions.isNotEmpty &&
                exercise.options.contains(exercise.correctAnswer) &&
                exercise.type != ExerciseType.matching &&
                exercise.type != ExerciseType.speech &&
                exercise.type != ExerciseType.ordering &&
                exercise.type != ExerciseType.image)
              Column(
                children: [
                  for (var i = 0; i < _shuffledOptions.length; i++) ...[
                    _buildOptionButton(
                        context, _shuffledOptions[i], exercise.correctAnswer),
                    if (i < _shuffledOptions.length - 1)
                      const SizedBox(height: 8),
                  ],
                ],
              ),

            // Opciones de imagen (image): tarjetas con ilustración
            if (exercise.type == ExerciseType.image)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (var i = 0; i < _shuffledOptions.length; i++) ...[
                      if (i > 0) const SizedBox(width: 10),
                      Expanded(
                        child: _buildImageOption(context, _shuffledOptions[i],
                            exercise.correctAnswer),
                      ),
                    ],
                  ],
                ),
              ),

            // Ejercicios de texto libre (traducción / lectura / hueco sin opciones)
            if (_showsTextInput(exercise))
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    TextField(
                      controller: _translationController,
                      enabled: !_isAnswered,
                      maxLines: 3,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.onSurface,
                        fontWeight: FontWeight.w600,
                      ),
                      decoration: InputDecoration(
                        hintText: AppLocalizations.of(context)!.typeAnswer,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(16),
                          borderSide: BorderSide(color: Colors.grey.shade300),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(16),
                          borderSide:
                              BorderSide(color: context.accent, width: 2),
                        ),
                        filled: true,
                        fillColor: _isAnswered
                            ? (Theme.of(context).brightness == Brightness.dark
                                ? Colors.grey.shade800
                                : Colors.grey.shade100)
                            : (Theme.of(context).brightness == Brightness.dark
                                ? Colors.grey.shade900
                                : Colors.white),
                      ),
                      onChanged: (text) {
                        // Forzar reconstrucción de botón de validar
                        setState(() {});
                      },
                    ),
                    if (_isAnswered && !_isCorrect) ...[
                      const SizedBox(height: 16),
                      Container(
                        padding: const EdgeInsets.all(12),
                        width: double.infinity,
                        decoration: BoxDecoration(
                          color:
                              AppTheme.successGreenLight.withValues(alpha: 0.3),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                              color:
                                  AppTheme.successGreen.withValues(alpha: 0.3)),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              AppLocalizations.of(context)!.correctAnswerLabel,
                              style: const TextStyle(
                                color: AppTheme.successGreen,
                                fontWeight: FontWeight.bold,
                                fontSize: 12,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              exercise.correctAnswer,
                              style: TextStyle(
                                color: Theme.of(context).colorScheme.onSurface,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),

            // Speech exercise
            if (exercise.type == ExerciseType.speech)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: SpeechExercise(
                  targetText: exercise.correctAnswer,
                  onTranscribed: (text) {
                    _translationController.text = text;
                    setState(() {});
                  },
                ),
              ),

            // Matching exercise
            if (exercise.type == ExerciseType.matching)
              SizedBox(
                height: 280,
                child: _buildMatchingWidget(context, exercise),
              ),

            // Ordering exercise (ordena as palabras)
            if (exercise.type == ExerciseType.ordering)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: _buildOrderingWidget(context, exercise),
              ),
          ],
        ),
      ),
    )
        .animate()
        .fadeIn(duration: 300.ms)
        .slideY(begin: 0.1, end: 0, curve: Curves.easeOut, duration: 300.ms);
  }

  Widget _buildOptionButton(
    BuildContext context,
    String option,
    String correctAnswer,
  ) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    Color borderColor = isDark
        ? Colors.white.withValues(alpha: 0.15)
        : AppTheme.primaryBlue.withValues(alpha: 0.2);
    Color bgColor = isDark ? AppTheme.surfaceDark2 : context.accentSoft;
    Color textColor = isDark ? Colors.white : context.textPrimary;

    if (_isAnswered && _selectedAnswer == option) {
      if (_isCorrect) {
        borderColor = AppTheme.successGreen;
        bgColor = AppTheme.successGreenLight;
        textColor = AppTheme.successGreen;
      } else {
        borderColor = AppTheme.errorRed;
        bgColor = AppTheme.errorRedLight;
        textColor = AppTheme.errorRed;
      }
    } else if (_isAnswered && option == correctAnswer) {
      borderColor = AppTheme.successGreen;
      bgColor = AppTheme.successGreenLight;
      textColor = AppTheme.successGreen;
    }

    return GestureDetector(
      onTap: () => _checkAnswer(option),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 250),
        width: double.infinity,
        constraints: const BoxConstraints(minHeight: 46),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        decoration: BoxDecoration(
          color: bgColor,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: borderColor, width: 2),
        ),
        child: Center(
          child: Text(
            option,
            style: Theme.of(context).textTheme.labelLarge?.copyWith(
                  color: textColor,
                  fontWeight: FontWeight.w700,
                ),
            textAlign: TextAlign.center,
          ),
        ),
      ),
    );
  }

  Widget _buildImageOption(
      BuildContext context, String option, String correctAnswer) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    Color borderColor =
        isDark ? Colors.white24 : AppTheme.primaryBlue.withValues(alpha: 0.2);
    Color bgColor = isDark ? AppTheme.surfaceDark2 : context.accentSoft;

    if (_isAnswered && _selectedAnswer == option) {
      if (_isCorrect) {
        borderColor = AppTheme.successGreen;
        bgColor = AppTheme.successGreenLight;
      } else {
        borderColor = AppTheme.errorRed;
        bgColor = AppTheme.errorRedLight;
      }
    } else if (_isAnswered && option == correctAnswer) {
      borderColor = AppTheme.successGreen;
      bgColor = AppTheme.successGreenLight;
    }

    return GestureDetector(
      onTap: () => _checkAnswer(option),
      child: AspectRatio(
        aspectRatio: 1,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 250),
          decoration: BoxDecoration(
            color: bgColor,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: borderColor, width: 2.5),
          ),
          child: Padding(
            padding: const EdgeInsets.all(3),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(15),
              child: Column(
                children: [
                  Expanded(child: _imageWidget(option)),
                  Container(
                    width: double.infinity,
                    color: Colors.white.withValues(alpha: 0.88),
                    padding: const EdgeInsets.symmetric(vertical: 3),
                    child: Text(
                      option,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                            color: context.textPrimary,
                            fontWeight: FontWeight.w800,
                          ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// Ilustración del ítem: imagen real si existe, si no un emoji de reserva.
  Widget _imageWidget(String word) {
    final name = _imageAssetName(word);
    if (name != null) {
      return Image.asset(
        'assets/images/exercises/$name.jpg',
        fit: BoxFit.cover,
        width: double.infinity,
        height: double.infinity,
        errorBuilder: (_, __, ___) => _emojiWidget(word),
      );
    }
    return _emojiWidget(word);
  }

  String? _imageAssetName(String word) {
    const map = {
      'plátano': 'platano',
      'platano': 'platano',
      'tomate': 'tomate',
      'herba': 'herba',
      'silla': 'silla',
      'mesa': 'mesa',
      'cama': 'cama',
      'puerta': 'puerta',
      'ventana': 'ventana',
      'armario': 'armario',
      'sofá': 'sofa',
      'sofa': 'sofa',
    };
    return map[word.toLowerCase()];
  }

  Widget _emojiWidget(String word) {
    const emoji = {
      'plátano': '🍌',
      'platano': '🍌',
      'tomate': '🍅',
      'herba': '🌿',
      'silla': '🪑',
      'mesa': '🍽️',
      'cama': '🛏️',
      'sofá': '🛋️',
      'sofa': '🛋️',
      'puerta': '🚪',
      'ventana': '🪟',
      'armario': '🧥',
    };
    final e = emoji[word.toLowerCase()];
    return Center(
        child: Text(e ?? '🖼️', style: const TextStyle(fontSize: 40)));
  }

  Widget _buildMatchingWidget(BuildContext context, dynamic exercise) {
    // Convertir a lista tipada
    final rawPairs = exercise.matchingPairs as List;
    final List<Map<String, String>> pairs = rawPairs.map((e) {
      final m = e as Map;
      return {
        'left': m['left']?.toString() ?? '',
        'right': m['right']?.toString() ?? '',
      };
    }).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: InteractiveMatchingWidget(
            matchingPairs: pairs,
            onCompleted: () => _checkAnswer('matched'),
            isAnswered: _isAnswered,
          ),
        ),
      ],
    );
  }

  // ─── Ejercicio de ordenar palabras ─────────────────────────────────────────
  Widget _buildOrderingWidget(BuildContext context, dynamic exercise) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Zona de resposta (palabras elixidas)
        Container(
          constraints: const BoxConstraints(minHeight: 60),
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: isDark ? AppTheme.surfaceDark2 : context.accentSoft,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: _isAnswered
                  ? (_isCorrect ? AppTheme.successGreen : AppTheme.errorRed)
                  : AppTheme.primaryBlue.withValues(alpha: 0.3),
              width: 2,
            ),
          ),
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (_orderChosen.isEmpty)
                Padding(
                  padding: const EdgeInsets.all(6),
                  child: Text(
                    AppLocalizations.of(context)!.typeAnswer,
                    style:
                        TextStyle(color: context.textSecondary, fontSize: 13),
                  ),
                ),
              for (final w in _orderChosen) _orderChip(w, chosen: true),
            ],
          ),
        ),
        if (_isAnswered && !_isCorrect) ...[
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: AppTheme.successGreenLight.withValues(alpha: 0.3),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                  color: AppTheme.successGreen.withValues(alpha: 0.3)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  AppLocalizations.of(context)!.correctAnswerLabel,
                  style: const TextStyle(
                    color: AppTheme.successGreen,
                    fontWeight: FontWeight.bold,
                    fontSize: 12,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  exercise.correctAnswer,
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.onSurface,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 16),
        // Palabras dispoñibles
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [for (final w in _orderPool) _orderChip(w, chosen: false)],
        ),
      ],
    );
  }

  Widget _orderChip(String word, {required bool chosen}) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return GestureDetector(
      onTap: _isAnswered
          ? null
          : () => setState(() {
                if (chosen) {
                  _orderChosen.remove(word);
                  _orderPool.add(word);
                } else {
                  _orderPool.remove(word);
                  _orderChosen.add(word);
                }
                _translationController.text = _orderChosen.join(' ');
              }),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: chosen
              ? AppTheme.primaryBlue.withValues(alpha: 0.12)
              : (isDark ? AppTheme.surfaceDark2 : Colors.white),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: chosen
                ? context.accent
                : (isDark ? Colors.white24 : Colors.grey.shade300),
            width: 1.5,
          ),
        ),
        child: Text(
          word,
          style: TextStyle(
            fontWeight: FontWeight.w700,
            color: chosen
                ? context.accent
                : (isDark ? Colors.white : context.textPrimary),
          ),
        ),
      ),
    );
  }

  Widget _buildAnswerFeedback(BuildContext context, String? explanation) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 300),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: _isCorrect ? AppTheme.successGreenLight : AppTheme.errorRedLight,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: _isCorrect
              ? AppTheme.successGreen.withValues(alpha: 0.3)
              : AppTheme.errorRed.withValues(alpha: 0.3),
        ),
      ),
      child: Row(
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: _isCorrect
                  ? AppTheme.successGreen.withValues(alpha: 0.2)
                  : AppTheme.errorRed.withValues(alpha: 0.2),
              shape: BoxShape.circle,
            ),
            child: Icon(
              _isCorrect ? Icons.check_circle_rounded : Icons.cancel_rounded,
              color: _isCorrect ? AppTheme.successGreen : AppTheme.errorRed,
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  _isCorrect
                      ? AppLocalizations.of(context)!.veryGood
                      : AppLocalizations.of(context)!.incorrect,
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        color: _isCorrect
                            ? AppTheme.successGreen
                            : AppTheme.errorRed,
                        fontWeight: FontWeight.w800,
                      ),
                ),
                if (explanation != null) ...[
                  const SizedBox(height: 2),
                  Text(
                    explanation,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: _isCorrect
                              ? AppTheme.successGreen.withValues(alpha: 0.8)
                              : AppTheme.errorRed.withValues(alpha: 0.8),
                        ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBottomBar(BuildContext context) {
    final exercise = _lesson?.exercises[_currentExerciseIndex];
    final showsButton = exercise != null &&
        (_isAnswered ||
            _showsTextInput(exercise) ||
            exercise.type == ExerciseType.speech ||
            exercise.type == ExerciseType.ordering);
    if (!showsButton) return const SizedBox.shrink();
    return Container(
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surface,
        boxShadow: [
          BoxShadow(
            color: AppTheme.primaryBlue.withValues(alpha: 0.08),
            blurRadius: 8,
            offset: const Offset(0, -2),
          ),
        ],
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 10, 24, 10),
          child: Center(
            child: ConstrainedBox(
              constraints:
                  const BoxConstraints(maxWidth: AppConstants.maxContentWidth),
              child: _buildActionButton(context),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildActionButton(BuildContext context) {
    final exercise = _lesson?.exercises[_currentExerciseIndex];

    if (!_isAnswered) {
      if (exercise != null &&
          (_showsTextInput(exercise) ||
              exercise.type == ExerciseType.speech ||
              exercise.type == ExerciseType.ordering)) {
        final textInput = _translationController.text.trim();
        final hasInput = textInput.isNotEmpty;

        return SizedBox(
          width: double.infinity,
          child: Semantics(
            button: true,
            label: AppLocalizations.of(context)!.typeAnswer,
            child: FilledButton(
              onPressed: hasInput ? () => _checkAnswer(textInput) : null,
              style: FilledButton.styleFrom(
                backgroundColor: AppTheme.primaryBlue,
                padding: const EdgeInsets.symmetric(vertical: 16),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16)),
              ),
              child: Text(
                AppLocalizations.of(context)!.verifyAnswer,
                style:
                    const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
              ),
            ),
          ),
        );
      }
      return const SizedBox.shrink();
    }

    return SizedBox(
      width: double.infinity,
      child: Semantics(
        button: true,
        label: _isLastExercise
            ? AppLocalizations.of(context)!.finishLessonTip
            : AppLocalizations.of(context)!.nextExerciseTip,
        child: FilledButton(
          onPressed: _nextExercise,
          style: FilledButton.styleFrom(
            backgroundColor:
                _isCorrect ? AppTheme.successGreen : context.accent,
            padding: const EdgeInsets.symmetric(vertical: 16),
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          ),
          child: Text(
            _isLastExercise
                ? AppLocalizations.of(context)!.finishLesson
                : AppLocalizations.of(context)!.next,
            style: const TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ),
    )
        .animate()
        .fadeIn(duration: 300.ms, delay: 100.ms)
        .slideY(begin: 0.3, end: 0, curve: Curves.easeOut, duration: 300.ms);
  }

  String _exerciseLabel(BuildContext context, dynamic exercise) {
    if (exercise.type == ExerciseType.multipleChoice &&
        exercise.audioAsset != null) {
      return '🎧 ${AppLocalizations.of(context)!.exListen}';
    }
    return _exerciseTypeLabel(context, exercise.type as ExerciseType);
  }

  Widget _buildListenButton(BuildContext context, dynamic exercise) {
    return SizedBox(
      width: double.infinity,
      child: OutlinedButton.icon(
        onPressed: () =>
            AudioService.instance.playAsset(exercise.audioAsset as String),
        icon: const Icon(Icons.volume_up_rounded),
        label: Text(AppLocalizations.of(context)!.listen),
        style: OutlinedButton.styleFrom(
          foregroundColor: context.accent,
          side: BorderSide(color: context.accent, width: 2),
          padding: const EdgeInsets.symmetric(vertical: 14),
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        ),
      ),
    );
  }

  String _exerciseTypeLabel(BuildContext context, ExerciseType type) {
    final l = AppLocalizations.of(context)!;
    return switch (type) {
      ExerciseType.multipleChoice => '🔘 ${l.exMultipleChoice}',
      ExerciseType.fillBlank => '✏️ ${l.exFillBlank}',
      ExerciseType.matching => '🔗 ${l.exMatching}',
      ExerciseType.audio => '🔊 ${l.exAudio}',
      ExerciseType.translation => '🌐 ${l.exTranslation}',
      ExerciseType.speech => '🎤 ${l.exSpeech}',
      ExerciseType.dictation => '🎧 ${l.exDictation}',
      ExerciseType.reading => '📖 ${l.exReading}',
      ExerciseType.ordering => '🧩 ${l.exOrdering}',
      ExerciseType.image => '🖼️ ${l.exImage}',
    };
  }
}

// ─── Diálogo de lección completada ──────────────────────────────────────────

class _LessonCompletedDialog extends StatelessWidget {
  final int xpEarned;
  final String lessonTitle;
  final VoidCallback onContinue;

  const _LessonCompletedDialog({
    required this.xpEarned,
    required this.lessonTitle,
    required this.onContinue,
  });

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: context.cardBg,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
      child: Container(
        constraints: const BoxConstraints(maxWidth: 400),
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            GabiWidget(
              state: GabiState.happy,
              size: 110,
              showMessage: true,
              message: AppLocalizations.of(context)!.lessonCompleted,
            ),
            const SizedBox(height: 24),
            Text(
              AppLocalizations.of(context)!.lessonCompletedTitle,
              style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 8),
            Text(
              lessonTitle,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: context.textSecondary,
                  ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 24),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
              decoration: BoxDecoration(
                gradient: AppTheme.oceanGradient,
                borderRadius: BorderRadius.circular(16),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const Text('⭐', style: TextStyle(fontSize: 24)),
                  const SizedBox(width: 10),
                  Text(
                    '+$xpEarned XP',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 22,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 24),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: onContinue,
                style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                  ),
                ),
                child: Text(
                  AppLocalizations.of(context)!.continuePath,
                  style: const TextStyle(
                      fontSize: 16, fontWeight: FontWeight.w700),
                ),
              ),
            ),
          ],
        ),
      ),
    )
        .animate()
        .scaleXY(
            begin: 0.8, end: 1.0, curve: Curves.elasticOut, duration: 600.ms)
        .fadeIn(duration: 300.ms);
  }
}

// ─── Widget de Emparejamiento Interactivo Premium ─────────────────────────────

class InteractiveMatchingWidget extends StatefulWidget {
  final List<Map<String, String>> matchingPairs;
  final VoidCallback onCompleted;
  final bool isAnswered;

  const InteractiveMatchingWidget({
    super.key,
    required this.matchingPairs,
    required this.onCompleted,
    required this.isAnswered,
  });

  @override
  State<InteractiveMatchingWidget> createState() =>
      _InteractiveMatchingWidgetState();
}

class _InteractiveMatchingWidgetState extends State<InteractiveMatchingWidget> {
  late List<String> _leftItems;
  late List<String> _rightItems;

  // Identificamos os ítems por ÍNDICE, non por valor: pode haber valores
  // repetidos na columna dereita (p. ex. "Sie" para "eles" e "elas").
  int? _selectedLeft;
  int? _selectedRight;

  final Map<int, int> _matches = {}; // índice esquerdo -> índice dereito

  int? _errorLeft;
  int? _errorRight;

  @override
  void initState() {
    super.initState();
    _initializePairs();
  }

  @override
  void didUpdateWidget(covariant InteractiveMatchingWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.matchingPairs != widget.matchingPairs) {
      _initializePairs();
    }
  }

  void _initializePairs() {
    _matches.clear();
    _selectedLeft = null;
    _selectedRight = null;
    _errorLeft = null;
    _errorRight = null;

    _leftItems = widget.matchingPairs.map((p) => p['left']!).toList();
    _rightItems = widget.matchingPairs.map((p) => p['right']!).toList();

    // Barajar de forma aleatoria
    _leftItems.shuffle();
    _rightItems.shuffle();
  }

  void _onLeftSelected(int index) {
    if (widget.isAnswered || _matches.containsKey(index)) return;

    setState(() {
      _errorLeft = null;
      _errorRight = null;

      if (_selectedLeft == index) {
        _selectedLeft = null;
      } else {
        _selectedLeft = index;
        _checkMatch();
      }
    });
  }

  void _onRightSelected(int index) {
    if (widget.isAnswered || _matches.containsValue(index)) return;

    setState(() {
      _errorLeft = null;
      _errorRight = null;

      if (_selectedRight == index) {
        _selectedRight = null;
      } else {
        _selectedRight = index;
        _checkMatch();
      }
    });
  }

  void _checkMatch() {
    final li = _selectedLeft;
    final ri = _selectedRight;
    if (li == null || ri == null) return;

    final isValid = widget.matchingPairs.any(
      (p) => p['left'] == _leftItems[li] && p['right'] == _rightItems[ri],
    );

    if (isValid) {
      AudioService.instance.play(SoundEffect.success);
      HapticFeedback.lightImpact();
      setState(() {
        _matches[li] = ri;
        _selectedLeft = null;
        _selectedRight = null;
      });
      if (_matches.length == widget.matchingPairs.length) {
        widget.onCompleted();
      }
    } else {
      AudioService.instance.play(SoundEffect.error);
      HapticFeedback.vibrate();
      setState(() {
        _errorLeft = li;
        _errorRight = ri;
        _selectedLeft = null;
        _selectedRight = null;
      });

      Future.delayed(const Duration(milliseconds: 600), () {
        if (mounted && _errorLeft == li && _errorRight == ri) {
          setState(() {
            _errorLeft = null;
            _errorRight = null;
          });
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        // Columna Izquierda (Gallego)
        Expanded(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              for (var i = 0; i < _leftItems.length; i++)
                _buildMatchingCard(
                  text: _leftItems[i],
                  isSelected: _selectedLeft == i,
                  isMatched: _matches.containsKey(i),
                  isError: _errorLeft == i,
                  onTap: () => _onLeftSelected(i),
                ),
            ],
          ),
        ),
        const SizedBox(width: 20),
        // Columna Derecha (Traducción)
        Expanded(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              for (var i = 0; i < _rightItems.length; i++)
                _buildMatchingCard(
                  text: _rightItems[i],
                  isSelected: _selectedRight == i,
                  isMatched: _matches.containsValue(i),
                  isError: _errorRight == i,
                  onTap: () => _onRightSelected(i),
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildMatchingCard({
    required String text,
    required bool isSelected,
    required bool isMatched,
    required bool isError,
    required VoidCallback onTap,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    Color borderColor =
        isDark ? Colors.white.withValues(alpha: 0.1) : Colors.grey.shade300;
    Color bgColor = isDark ? AppTheme.surfaceDark : Colors.white;
    Color textColor = isDark ? Colors.white : context.textPrimary;

    if (isMatched) {
      borderColor = AppTheme.successGreen.withValues(alpha: 0.4);
      bgColor = AppTheme.successGreenLight.withValues(alpha: 0.5);
      textColor = context.textSecondary.withValues(alpha: 0.5);
    } else if (isError) {
      borderColor = AppTheme.errorRed;
      bgColor = AppTheme.errorRedLight;
      textColor = AppTheme.errorRed;
    } else if (isSelected) {
      borderColor = context.accent;
      bgColor = isDark ? AppTheme.surfaceDark2 : context.accentSoft;
      textColor = isDark ? AppTheme.primaryBlueLight : context.accent;
    }

    return GestureDetector(
      onTap: isMatched ? null : onTap,
      child: MouseRegion(
        cursor: isMatched ? SystemMouseCursors.basic : SystemMouseCursors.click,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          width: double.infinity,
          padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 10),
          decoration: BoxDecoration(
            color: bgColor,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: borderColor,
              width: (isSelected || isError || isMatched) ? 2.5 : 1.5,
            ),
            boxShadow: [
              if (!isMatched)
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.03),
                  blurRadius: 6,
                  offset: const Offset(0, 3),
                ),
            ],
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Expanded(
                child: Text(
                  text,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: textColor,
                    decoration: isMatched ? TextDecoration.lineThrough : null,
                  ),
                  textAlign: TextAlign.center,
                ),
              ),
              if (isMatched) ...[
                const SizedBox(width: 6),
                const Icon(
                  Icons.check_circle_rounded,
                  color: AppTheme.successGreen,
                  size: 16,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
