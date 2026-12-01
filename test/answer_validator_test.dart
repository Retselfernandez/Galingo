import 'package:flutter_test/flutter_test.dart';
import 'package:galingo/core/utils/answer_validator.dart';

void main() {
  group('AnswerValidator', () {
    test('aceita números e palabras galegas/castelás equivalentes', () {
      expect(AnswerValidator.isEquivalent('8', 'Oito'), isTrue);
      expect(AnswerValidator.isEquivalent('oito', 'Oito'), isTrue);
      expect(AnswerValidator.isEquivalent('ocho', 'Oito'), isTrue);
      expect(AnswerValidator.isEquivalent('4', 'Catro'), isTrue);
      expect(AnswerValidator.isEquivalent('cuatro', 'Catro'), isTrue);
      expect(AnswerValidator.isEquivalent('10 minutos', 'Dez minutos'), isTrue);
      expect(AnswerValidator.isEquivalent('3 euros', 'Tres euros'), isTrue);
    });

    test('ignora acentos, puntuación e espazos', () {
      expect(
          AnswerValidator.isEquivalent('a irma de brais.', 'A irmá de Brais'),
          isTrue);
      expect(AnswerValidator.isEquivalent('  NON  ', 'Non'), isTrue);
      expect(AnswerValidator.isEquivalent('no', 'Non'), isTrue);
    });

    test('non acepta respostas distintas', () {
      expect(AnswerValidator.isEquivalent('Azul', 'Verde'), isFalse);
      expect(AnswerValidator.isEquivalent('8', 'Nove'), isFalse);
      expect(AnswerValidator.isEquivalent('', 'Oito'), isFalse);
    });
  });
}
