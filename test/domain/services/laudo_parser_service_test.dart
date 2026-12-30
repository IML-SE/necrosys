import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:croqui_forense_mvp/core/enums/sexo_biologico.dart';
import 'package:croqui_forense_mvp/data/models/caso_model.dart';
import 'package:croqui_forense_mvp/domain/services/laudo_parser_service.dart';
import 'package:croqui_forense_mvp/presentation/pages/controllers/laudo_lacunas_controller.dart';

void main() {
  group('LaudoParserService - Frases com lacunas e compatibilidade legada', () {
    test(
      '1. comporCaracteristicas monta a frase oficial sem XXX quando campos estão preenchidos ou vazios',
      () {
        expect(
          LaudoParserService.comporCaracteristicas(
            sexo: 'Masculino',
            raca: 'parda',
            estadoNutricional: 'eutrófico',
            idadeAparente: '35',
          ),
          equals(
            'Cadáver do sexo masculino, raça parda, estado nutricional eutrófico, e idade aparente de 35 anos.',
          ),
        );

        final parcial = LaudoParserService.comporCaracteristicas(
          sexo: '',
          raca: 'XXX',
          estadoNutricional: '',
          idadeAparente: 'XX',
        );
        expect(parcial.contains('XXX'), isFalse);
        expect(parcial.contains('XX'), isFalse);
        expect(
          parcial,
          equals(
            'Cadáver do sexo não informado, raça não informada, estado nutricional não informado, e idade aparente não estimada.',
          ),
        );
      },
    );

    test(
      '2. extrairCaracteristicas preserva sexo de casos legados mesmo quando sexoBiologicoEstimado está vazio',
      () {
        final extraido = LaudoParserService.extrairCaracteristicas(
          'Cadáver do sexo feminino, raça branca, estado nutricional emagrecido, e idade aparente de 42 anos.',
          sexoCaso: null,
          sexoIdentificacao: '',
        );

        expect(extraido.ehFormatoPadrao, isTrue);
        expect(extraido.sexo, equals('Feminino'));
        expect(extraido.raca, equals('branca'));
        expect(extraido.estadoNutricional, equals('emagrecido'));
        expect(extraido.idadeAparente, equals('42'));

        final textoLivre = LaudoParserService.extrairCaracteristicas(
          'Ossada humana incompleta sem tecidos moles.',
          sexoCaso: 'Indeterminado',
        );
        expect(textoLivre.ehFormatoPadrao, isFalse);
      },
    );

    test(
      '3. extrairHistorico não trunca endereços abreviados com ponto (ex: Av. Brasil, nº 100.)',
      () {
        final frase = LaudoParserService.comporHistorico(
          numeroBo: '2026/999',
          hora: '14:30',
          data: '10 de dezembro de 2026',
          localidade: 'Av. Brasil, nº 100, Bairro Siqueira Campos',
        );

        expect(
          frase,
          equals(
            'Consta em Boletim de Ocorrência de número 2026/999 que, às 14:30 horas, no dia 10 de dezembro de 2026, o fato descrito teria ocorrido na localidade conhecida como Av. Brasil, nº 100, Bairro Siqueira Campos.',
          ),
        );

        final extraido = LaudoParserService.extrairHistorico(frase);
        expect(extraido.ehFormatoPadrao, isTrue);
        expect(extraido.hora, equals('14:30'));
        expect(extraido.data, equals('10 de dezembro de 2026'));
        expect(
          extraido.localidade,
          equals('Av. Brasil, nº 100, Bairro Siqueira Campos'),
        );
      },
    );

    test(
      '4. resolverHistoricoCaso e resolverCaracteristicasCaso higienizam templates legados com XXX e B.O. vazio com gramática íntegra',
      () {
        final casoLegado = Caso.fromMap({
          'uuid': 'caso-legado-01',
          'id_usuario_criador': 'perito-1',
          'numero_bo': '',
          'status': 'EM_ANDAMENTO',
          'versao': 1,
          'dados_laudo_json': {
            'identificacao': {
              'sexo': 'Feminino',
              'historico':
                  'Consta em Boletim de Ocorrência de número  que às XX horas do dia XX de XXX do corrente ano. O fato descrito teria ocorrido na localidade conhecida como XXX.',
            },
            'caracteristicas': {
              'identificacao':
                  'Cadáver do sexo XXX, raça XXX, estado nutricional XXX, e idade aparente de XX anos.',
            },
          },
        });

        final histResolvido = LaudoParserService.resolverHistoricoCaso(
          casoLegado,
        );
        expect(histResolvido.contains('XX'), isFalse);
        expect(histResolvido.contains('de número  que'), isFalse);
        expect(
          histResolvido,
          equals(
            'Consta em Boletim de Ocorrência não informado que, em horário não informado, em data não informada, o fato descrito teria ocorrido em localidade não informada.',
          ),
        );

        final caracResolvida = LaudoParserService.resolverCaracteristicasCaso(
          casoLegado,
        );
        expect(caracResolvida.contains('XXX'), isFalse);
        expect(
          caracResolvida,
          equals(
            'Cadáver do sexo feminino, raça não informada, estado nutricional não informado, e idade aparente não estimada.',
          ),
        );
      },
    );

    test(
      '5. SexoBiologico normaliza variações legadas e resolverNumeroLaudoCd prioriza CD sobre Requisição',
      () {
        expect(SexoBiologico.fromString('M'), SexoBiologico.masculino);
        expect(SexoBiologico.fromString('feminino'), SexoBiologico.feminino);
        expect(SexoBiologico.fromString('XXX'), isNull);
        expect(SexoBiologico.fromString(''), isNull);

        final casoComCd = Caso.fromMap({
          'uuid': 'caso-cd-1',
          'id_usuario_criador': 'perito-1',
          'numero_laudo_externo': '12342026',
          'numero_requisicao': '99992026',
          'status': 'EM_ANDAMENTO',
          'versao': 1,
        });
        expect(
          LaudoParserService.resolverNumeroLaudoCd(casoComCd),
          equals('1234/2026'),
        );

        final casoSemCd = Caso.fromMap({
          'uuid': 'caso-cd-2',
          'id_usuario_criador': 'perito-1',
          'numero_laudo_externo': 'XXX',
          'numero_requisicao': '',
          'status': 'EM_ANDAMENTO',
          'versao': 1,
        });
        expect(
          LaudoParserService.resolverNumeroLaudoCd(casoSemCd),
          equals('Não informado'),
        );
      },
    );

    test(
      '6. LaudoLacunasController alterna modos e não descarta controllers externos no dispose',
      () {
        final boCtrl = TextEditingController(text: 'BO-55');
        final sexoCtrl = TextEditingController(text: 'Masculino');
        final lacunas = LaudoLacunasController(
          boCtrl: boCtrl,
          sexoCtrl: sexoCtrl,
        );

        lacunas.caracRacaCtrl.text = 'parda';
        lacunas.setCaracteristicasModoLivre(true);
        expect(lacunas.caracteristicasModoLivre, isTrue);
        expect(lacunas.caracteristicasCtrl.text, contains('raça parda'));

        lacunas.dispose();
        // Controllers externos devem permanecer utilizáveis após dispose do LaudoLacunasController.
        boCtrl.text = 'BO-56';
        sexoCtrl.text = 'Feminino';
        expect(boCtrl.text, equals('BO-56'));
        expect(sexoCtrl.text, equals('Feminino'));

        boCtrl.dispose();
        sexoCtrl.dispose();
      },
    );
  });
}
