import 'package:flutter_test/flutter_test.dart';
import 'package:croqui_forense_mvp/core/enums/estado_nutricional.dart';
import 'package:croqui_forense_mvp/core/enums/raca_cor.dart';
import 'package:croqui_forense_mvp/core/utils/date_time_input_formatters.dart';

void main() {
  group('HoraInputFormatter', () {
    const formatter = HoraInputFormatter();

    test('formata dígitos válidos para HH:mm', () {
      const oldVal = TextEditingValue(text: '14:3');
      const newVal = TextEditingValue(text: '1435');
      final res = formatter.formatEditUpdate(oldVal, newVal);
      expect(res.text, '14:35');
    });

    test('rejeita hora maior que 23 e minuto maior que 59', () {
      const oldHour = TextEditingValue(text: '2');
      expect(
        formatter
            .formatEditUpdate(oldHour, const TextEditingValue(text: '24'))
            .text,
        '2',
      );
      const oldMin = TextEditingValue(text: '12:5');
      expect(
        formatter
            .formatEditUpdate(oldMin, const TextEditingValue(text: '1260'))
            .text,
        '12:5',
      );
    });
  });

  group('DataCurtaInputFormatter', () {
    const formatter = DataCurtaInputFormatter();

    test('formata 6 dígitos para dd/MM/aa', () {
      final res = formatter.formatEditUpdate(
        const TextEditingValue(text: '15/03/2'),
        const TextEditingValue(text: '150326'),
      );
      expect(res.text, '15/03/26');
    });

    test('rejeita mês maior que 12', () {
      const oldVal = TextEditingValue(text: '15/1');
      final res = formatter.formatEditUpdate(
        oldVal,
        const TextEditingValue(text: '1513'),
      );
      expect(res.text, '15/1');
    });
  });

  group('Enums tipados (RacaCor e EstadoNutricional)', () {
    test('RacaCor contém opções IBGE e faz parse case-insensitive', () {
      expect(RacaCor.opcoesLabels, [
        'Branca',
        'Preta',
        'Parda',
        'Amarela',
        'Indígena',
        'Não informada',
      ]);
      expect(RacaCor.fromString('parda'), RacaCor.parda);
      expect(RacaCor.fromString('indigena'), RacaCor.indigena);
      expect(RacaCor.fromString(''), isNull);
    });

    test('EstadoNutricional faz parse de sinônimos e rótulos oficiais', () {
      expect(
        EstadoNutricional.fromString('Eutrófico'),
        EstadoNutricional.eutrofico,
      );
      expect(
        EstadoNutricional.fromString('regular'),
        EstadoNutricional.eutrofico,
      );
      expect(
        EstadoNutricional.fromString('desnutrido'),
        EstadoNutricional.desnutrido,
      );
      expect(EstadoNutricional.fromString('obeso'), EstadoNutricional.obeso);
    });
  });
}
