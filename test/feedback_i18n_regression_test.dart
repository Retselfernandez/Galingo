import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:galingo/data/models/exercise_model.dart';

/// Regresión dos bugs reportados: as opcións/respostas avaliadas deben quedar
/// en galego en TODOS os idiomas da interface.
void main() {
  final data =
      jsonDecode(File('assets/content/a1_course.json').readAsStringSync())
          as Map<String, dynamic>;
  final byId = <String, ExerciseModel>{};
  for (final u in data['units'] as List) {
    for (final l in (u as Map)['lessons'] as List) {
      for (final e in (l as Map)['exercises'] as List) {
        final exercise = ExerciseModel.fromJson(e as Map<String, dynamic>);
        byId[exercise.id] = exercise;
      }
    }
  }

  const locales = ['es', 'en', 'de', 'fr', 'pt', 'it', 'ro', 'zh'];

  test('5V07 mantén as opcións de cor en galego en todos os idiomas', () {
    final base = byId['5V07']!;
    for (final loc in locales) {
      final e = base.localize(loc);
      expect(e.options, ['branco', 'negro', 'gris'], reason: loc);
      expect(e.correctAnswer, 'branco', reason: loc);
      expect(e.question, isNot(contains('What color is "white"')), reason: loc);
    }
  });

  test('4E01 mantén os números en galego en todos os idiomas', () {
    final base = byId['4E01']!;
    for (final loc in locales) {
      final e = base.localize(loc);
      expect(e.options, ['tres', 'dous', 'un'], reason: loc);
      expect(e.correctAnswer, 'tres', reason: loc);
    }
  });

  test('as respostas de lectura quedan en galego en todos os idiomas', () {
    const expected = <String, String>{
      '1L01': 'De Lugo',
      '1L02': 'Pedro',
      '1L03': 'Xoán',
      '1L04': 'Carlos',
      '3L01': 'Luns',
      '3L02': 'Ás nove',
      '3L03': 'Maio',
      '3L04': 'Non',
      '4L01': 'Catro',
      '4L02': 'Oito',
      '4L03': 'Nunha aldea',
      '4L04': 'A irmá de Brais',
      '5L01': 'Verde',
      '5L02': 'Alta, morena e simpática',
      '5L03': 'Vermello',
      '5L04': 'Non, son novos',
      '6L01': '3 euros',
      '6L02': 'Café con leite e pan',
      '6L03': 'Non',
      '6L04': 'Polbo, pataca e aceite',
      '6L05': 'Non, é caro',
      '7L01': 'Dous',
      '7L02': 'Un sofá, unha mesa e unha televisión',
      '7L03': 'Non',
      '7L04': 'No xardín',
      '8L01': 'Ata as catro',
      '8L02': 'Ás nove',
      '8L03': 'Pola tarde',
      '8L04': 'Na casa',
      '8L05': 'Xantan coa familia',
      '9L01': 'Á esquerda',
      '9L02': 'Non',
      '9L03': 'Dez minutos',
      '9L04': 'Ás nove',
      '9L05': 'A pé',
      '10L01': '25 euros',
      '10L02': 'Que é cara',
      '10L03': 'Non',
      '10L04': 'Un abrigo negro e uns zapatos novos',
      '11L01': 'No outono e no inverno',
      '11L02': 'Fai sol e frío',
      '11L03': 'Pola mañá',
      '11L04': 'Vai á praia',
      '11L05': 'Dez',
      '12L01': 'Catro',
      '12L02': 'Vigo',
      '12L03': 'Santiago de Compostela',
      '12L04': 'Unha escritora galega',
      '12L05': 'O Día das Letras Galegas',
      '12L06': 'Preto de Vigo',
      '12L07': 'Galego',
      '12L08': 'Camiñar',
      '12L09': 'De Galicia',
      '12L10': 'Un instrumento tradicional galego',
    };
    for (final entry in expected.entries) {
      final base = byId[entry.key];
      expect(base, isNotNull, reason: entry.key);
      for (final loc in locales) {
        expect(base!.localize(loc).correctAnswer, entry.value,
            reason: '${entry.key} / $loc');
      }
    }
  });
}
