/// Normalización y comparación de respuestas escritas.
///
/// El contenido evaluado debe estar en galego, pero el usuario puede escribir
/// números (`8`) o la palabra en castelán (`ocho`) en una pregunta de lectura.
/// Este validador canonicaliza ambas formas para no rechazar respuestas válidas.
class AnswerValidator {
  AnswerValidator._();

  static const Map<String, String> _numbers = {
    // Galego
    'cero': '0', 'un': '1', 'unha': '1', 'dous': '2', 'duas': '2',
    'tres': '3', 'catro': '4', 'cinco': '5', 'seis': '6', 'sete': '7',
    'oito': '8', 'nove': '9', 'dez': '10', 'once': '11', 'doce': '12',
    'trece': '13', 'catorce': '14', 'quince': '15', 'dezaseis': '16',
    'dezasete': '17', 'dezaoito': '18', 'dezanove': '19', 'vinte': '20',
    'trinta': '30', 'corenta': '40', 'cincuenta': '50', 'sesenta': '60',
    'setenta': '70', 'oitenta': '80', 'noventa': '90', 'cen': '100',
    'cento': '100',
    // Castelán (para preguntas respondidas desde unha UI española).
    'uno': '1', 'una': '1', 'dos': '2', 'cuatro': '4', 'siete': '7',
    'ocho': '8', 'nueve': '9', 'diez': '10', 'dieciseis': '16',
    'diecisiete': '17', 'dieciocho': '18', 'diecinueve': '19',
    'veinte': '20', 'treinta': '30', 'cuarenta': '40',
    'ochenta': '80', 'cien': '100', 'ciento': '100',
    // Variantes de "no/non" usadas nas lecturas.
    'no': 'non',
  };

  /// Normaliza acentos, puntuación, espazos e números.
  static String normalize(String input) {
    var text = input.toLowerCase().trim();
    const accents = 'áàâãäéèêëíìîïóòôõöúùûüñç';
    const plain = 'aaaaaeeeeiiiiooooouuuunc';
    final buffer = StringBuffer();
    for (final rune in text.runes) {
      final char = String.fromCharCode(rune);
      final index = accents.indexOf(char);
      buffer.write(index >= 0 ? plain[index] : char);
    }
    text = buffer
        .toString()
        .replaceAll(RegExp(r'[.,;:!?¡¿"()]'), '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();

    final tokens = text
        .split(' ')
        .where((token) => token.isNotEmpty)
        .map((token) {
          final cleaned = token.replaceAll(RegExp(r'[^a-z0-9]'), '');
          if (cleaned.isEmpty) return '';
          if (RegExp(r'^\d+$').hasMatch(cleaned)) return cleaned;
          return _numbers[cleaned] ?? cleaned;
        })
        .where((token) => token.isNotEmpty)
        .toList();

    return tokens.join(' ');
  }

  /// Compara dúas respostas ignorando acentos, puntuación, espazos e
  /// equivalentes numéricos galego/castelán.
  static bool isEquivalent(String user, String target) {
    final a = normalize(user);
    final b = normalize(target);
    if (a.isEmpty || b.isEmpty) return false;
    return a == b;
  }
}
