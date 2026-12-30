import 'package:flutter/material.dart';

import 'package:croqui_forense_mvp/core/utils/protocol_formatter.dart';
import 'package:croqui_forense_mvp/data/models/atn_model.dart';
import 'package:croqui_forense_mvp/data/models/caso_model.dart';
import 'package:croqui_forense_mvp/data/models/causa_morte_model.dart';
import 'package:croqui_forense_mvp/data/models/dados_laudo_model.dart';
import 'package:croqui_forense_mvp/domain/services/laudo_parser_service.dart';
import 'package:croqui_forense_mvp/presentation/pages/controllers/laudo_lacunas_controller.dart';
import 'package:croqui_forense_mvp/presentation/providers/auth_provider.dart';

/// Agrupa os [TextEditingController]s correspondentes a uma cadeia de causa mortis
/// forense (imediata, devida a e consequência de).
class CausaMorteControllers {
  /// Controlador da causa imediata da morte.
  final TextEditingController imediataCtrl;

  /// Controlador da causa intermediária (devida a).
  final TextEditingController devidoACtrl;

  /// Controlador da causa básica (consequência de).
  final TextEditingController consequenciaCtrl;

  /// Inicializa os controladores de uma linha de cadeia causal do óbito.
  CausaMorteControllers({
    String imediata = '',
    String devidoA = '',
    String consequencia = '',
  }) : imediataCtrl = TextEditingController(text: imediata),
       devidoACtrl = TextEditingController(text: devidoA),
       consequenciaCtrl = TextEditingController(text: consequencia);

  /// Libera os controladores da cadeia causal.
  void dispose() {
    imediataCtrl.dispose();
    devidoACtrl.dispose();
    consequenciaCtrl.dispose();
  }
}

/// Coordenador de ciclo de vida e estado textual dos formulários do laudo cadavérico.
///
/// **Atenção: roda na UI thread.**
///
/// Centraliza a alocação, sincronização de lacunas via [LaudoParserService] e liberação
/// de todos os controladores de texto do exame físico e dos quesitos legais.
class CroquiFormCoordinator {
  /// Controlador do Código Digital (CD).
  late final TextEditingController numeroLaudoCtrl;

  /// Controlador do Número da Requisição pericial.
  late final TextEditingController numeroRequisicaoCtrl;

  /// Controlador do Boletim de Ocorrência (B.O.).
  late final TextEditingController boCtrl;

  /// Controlador do número do PIC.
  late final TextEditingController picCtrl;

  /// Controlador da autoridade requisitante.
  late final TextEditingController reqOrigemCtrl;

  /// Controlador da delegacia solicitante.
  late final TextEditingController delegaciaSolicitanteCtrl;

  /// Controlador do órgão de destino do laudo.
  late final TextEditingController reqDestinoCtrl;

  /// Controlador do nome da vítima.
  late final TextEditingController nomeVitimaCtrl;

  /// Controlador do número da Declaração de Óbito (D.O.).
  late final TextEditingController numeroDeclaracaoObitoCtrl;

  /// Controlador da data do óbito.
  late final TextEditingController dataObitoCtrl;

  /// Controlador da hora do óbito.
  late final TextEditingController horaObitoCtrl;

  /// Controlador do tipo de estimativa da hora do óbito.
  late final TextEditingController tipoEstimativaHoraObitoCtrl;

  /// Controlador do sexo biológico estimado.
  late final TextEditingController sexoBiologicoEstimadoCtrl;

  /// Controlador do estado de conservação do corpo.
  late final TextEditingController corpoEstadoCtrl;

  /// Controlador da descrição complementar quando estado do corpo for `'Outros'`.
  late final TextEditingController corpoEstadoOutrosCtrl;

  /// Coordenador reutilizável das frases com lacunas (Histórico e Características).
  late final LaudoLacunasController lacunas;

  /// Controlador da descrição das vestes do cadáver.
  late final TextEditingController vestesCtrl;

  /// Controlador dos sinais tanatológicos imediatos.
  late final TextEditingController tanatoImediatoCtrl;

  /// Controlador dos sinais tanatológicos consecutivos.
  late final TextEditingController tanatoConsecutivoCtrl;

  /// Controlador dos comentários tanatológicos adicionais.
  late final TextEditingController tanatoObservacaoCtrl;

  /// Controlador do comentário médico-forense (discussão).
  late final TextEditingController discussaoCtrl;

  /// Controlador da conclusão pericial.
  late final TextEditingController conclusaoCtrl;

  /// Controlador da resposta ao 1º quesito oficial.
  late final TextEditingController quesito1Ctrl;

  /// Lista de controladores das cadeias de causa da morte (2º quesito).
  List<CausaMorteControllers> causasMorteCtrls = [];

  /// Controlador da resposta ao 3º quesito oficial (instrumento/meio).
  late final TextEditingController quesito3Ctrl;

  /// Controlador da resposta ao 4º quesito oficial (qualificadoras).
  late final TextEditingController quesito4Ctrl;

  /// Inicializa todos os controladores de texto com os valores persistidos em [caso].
  CroquiFormCoordinator(Caso caso) {
    _initControllers(caso);
  }

  void _initControllers(Caso caso) {
    final dados = caso.dadosLaudo;

    numeroLaudoCtrl = TextEditingController(
      text: formatarRequisicao(caso.numeroLaudoExterno ?? ''),
    );
    numeroRequisicaoCtrl = TextEditingController(
      text: formatarRequisicao(caso.numeroRequisicao),
    );
    boCtrl = TextEditingController(
      text: LaudoParserService.limparPlaceholder(caso.numeroBo),
    );
    picCtrl = TextEditingController(text: caso.numeroPic);
    reqOrigemCtrl = TextEditingController(text: caso.requisitante);
    delegaciaSolicitanteCtrl = TextEditingController(
      text: caso.delegaciaSolicitante ?? '',
    );
    reqDestinoCtrl = TextEditingController(text: caso.destino);
    nomeVitimaCtrl = TextEditingController(text: caso.nomeVitima);

    numeroDeclaracaoObitoCtrl = TextEditingController(
      text: caso.numeroDeclaracaoObito ?? '',
    );
    dataObitoCtrl = TextEditingController(text: caso.dataObito ?? '');
    horaObitoCtrl = TextEditingController(text: caso.horaObito ?? '');
    tipoEstimativaHoraObitoCtrl = TextEditingController(
      text: caso.tipoEstimativaHoraObito ?? '',
    );

    sexoBiologicoEstimadoCtrl = TextEditingController(
      text: LaudoParserService.normalizarSexo(caso.sexoBiologicoEstimado),
    );
    corpoEstadoCtrl = TextEditingController(text: caso.corpoEstado ?? '');
    corpoEstadoOutrosCtrl = TextEditingController(
      text: caso.corpoEstadoOutros ?? '',
    );

    vestesCtrl = TextEditingController(
      text:
          LaudoParserService.limparPlaceholder(
            dados.identificacao.vestes,
          ).isNotEmpty
          ? dados.identificacao.vestes
          : 'Despido no momento da necrópsia.',
    );

    lacunas = LaudoLacunasController(
      boCtrl: boCtrl,
      sexoCtrl: sexoBiologicoEstimadoCtrl,
      historicoInicial: dados.identificacao.historico,
      caracteristicasInicial: dados.caracteristicas.identificacao,
      sexoCasoFallback: caso.sexoBiologicoEstimado,
      sexoIdentificacaoFallback: dados.identificacao.sexo,
    );

    tanatoImediatoCtrl = TextEditingController(
      text: LaudoParserService.limparPlaceholder(
        dados.caracteristicas.tanatoImediato,
      ),
    );
    tanatoConsecutivoCtrl = TextEditingController(
      text: LaudoParserService.limparPlaceholder(
        dados.caracteristicas.tanatoConsecutivo,
      ),
    );
    tanatoObservacaoCtrl = TextEditingController(
      text: LaudoParserService.limparPlaceholder(
        dados.caracteristicas.tanatoObservacao,
      ),
    );

    discussaoCtrl = TextEditingController(text: dados.conclusao.discussao);
    conclusaoCtrl = TextEditingController(text: dados.conclusao.conclusaoTexto);
    quesito1Ctrl = TextEditingController(text: dados.conclusao.quesito1Morte);

    if (caso.causaMorte != null && caso.causaMorte!.isNotEmpty) {
      causasMorteCtrls = caso.causaMorte!.map((cm) {
        return CausaMorteControllers(
          imediata: cm.imediata,
          devidoA: cm.devidoA,
          consequencia: cm.consequencia,
        );
      }).toList();
    } else {
      final String causaAntiga = dados.conclusao.quesito2Causa;
      causasMorteCtrls = [CausaMorteControllers(imediata: causaAntiga)];
    }

    quesito3Ctrl = TextEditingController(
      text: dados.conclusao.quesito3Instrumento,
    );
    quesito4Ctrl = TextEditingController(text: dados.conclusao.quesito4Meio);
  }

  /// Adiciona uma nova linha de causa mortis ao formulário.
  void adicionarCausaMorte() {
    causasMorteCtrls.add(CausaMorteControllers());
  }

  /// Remove uma linha de causa mortis pelo seu índice de posição.
  void removerCausaMorte(int index) {
    if (causasMorteCtrls.length > 1 && index < causasMorteCtrls.length) {
      final ctrl = causasMorteCtrls.removeAt(index);
      ctrl.dispose();
    }
  }

  /// Atualiza o campo descritivo do estado de conservação do cadáver.
  void setCorpoEstado(String value) {
    corpoEstadoCtrl.text = value;
  }

  /// Valida se os quesitos forenses obrigatórios e cadeias de causa da morte foram devidamente preenchidos.
  bool validarCamposObrigatorios() {
    if (quesito1Ctrl.text.trim().length < 3) return false;

    for (var ctrl in causasMorteCtrls) {
      if (ctrl.imediataCtrl.text.trim().length < 3) return false;
      if (ctrl.devidoACtrl.text.trim().length < 3) return false;
      if (ctrl.consequenciaCtrl.text.trim().length < 3) return false;
    }

    if (quesito3Ctrl.text.trim().length < 3) return false;
    if (quesito4Ctrl.text.trim().length < 3) return false;

    return true;
  }

  /// Consolida os campos de texto do formulário e retorna uma nova instância de [Caso] atualizada.
  Caso extrairCasoAtualizado({
    required Caso casoBase,
    required List<AtnModel> atns,
    AuthProvider? authProvider,
  }) {
    final String nomePerito;
    final String dataFinalizacao;
    if (authProvider != null) {
      nomePerito =
          authProvider.usuario?.nomeCompleto ?? "Perito não identificado";
      dataFinalizacao = DateTime.now().toUtc().toIso8601String();
    } else {
      nomePerito =
          casoBase.dadosLaudo.auditoria.peritoResponsavel ??
          "Perito não identificado";
      dataFinalizacao =
          casoBase.dadosLaudo.auditoria.dataFinalizacao ??
          DateTime.now().toUtc().toIso8601String();
    }

    final nomesAtns = casoBase.atnsIds
        .map((id) {
          final match = atns.where((a) => a.id == id).firstOrNull;
          return match?.nome ?? id;
        })
        .join(", ");

    final Map<String, dynamic> novosDados = {
      'auditoria': {
        'perito_responsavel': nomePerito,
        'data_finalizacao': dataFinalizacao,
        'atns_nomes': nomesAtns,
      },
      'identificacao': {
        'vestes': vestesCtrl.text,
        'historico': lacunas.historicoCtrl.text,
        'sexo': sexoBiologicoEstimadoCtrl.text.trim().isNotEmpty
            ? sexoBiologicoEstimadoCtrl.text.trim()
            : casoBase.dadosLaudo.identificacao.sexo,
      },
      'caracteristicas': {
        'identificacao': lacunas.caracteristicasCtrl.text,
        'tanato_imediato': tanatoImediatoCtrl.text,
        'tanato_observacao': tanatoObservacaoCtrl.text,
        'tanato_consecutivo': tanatoConsecutivoCtrl.text,
      },
      'conclusao': {
        'discussao': discussaoCtrl.text,
        'quesito_1_morte': quesito1Ctrl.text,
        'quesito_3_instrumento': quesito3Ctrl.text,
        'quesito_4_meio': quesito4Ctrl.text,
        'conclusao_texto': conclusaoCtrl.text,
      },
    };

    final String corpoEstOu = corpoEstadoOutrosCtrl.text.trim();
    final now = DateTime.now();
    final dataNecropsiaFinal =
        "${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}";
    final horaNecropsiaFinal =
        "${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}:${now.second.toString().padLeft(2, '0')}";

    final causasMorteList = causasMorteCtrls
        .map(
          (ctrl) => CausaMorteModel(
            imediata: ctrl.imediataCtrl.text,
            devidoA: ctrl.devidoACtrl.text,
            consequencia: ctrl.consequenciaCtrl.text,
          ),
        )
        .toList();

    final cdNum = sanitizarRequisicao(numeroLaudoCtrl.text);
    final reqNum = sanitizarRequisicao(numeroRequisicaoCtrl.text);

    return casoBase.copyWith(
      numeroBo: boCtrl.text,
      numeroPic: picCtrl.text,
      numeroRequisicao: reqNum,
      numeroLaudoExterno: cdNum.isNotEmpty
          ? cdNum
          : casoBase.numeroLaudoExterno,
      nomeVitima: nomeVitimaCtrl.text,
      destino: reqDestinoCtrl.text,
      requisitante: reqOrigemCtrl.text,
      delegaciaSolicitante: delegaciaSolicitanteCtrl.text,
      dadosLaudo: DadosLaudoModel.fromMap(novosDados),
      numeroDeclaracaoObito: numeroDeclaracaoObitoCtrl.text,
      dataObito: dataObitoCtrl.text,
      horaObito: horaObitoCtrl.text,
      tipoEstimativaHoraObito: tipoEstimativaHoraObitoCtrl.text,
      sexoBiologicoEstimado: sexoBiologicoEstimadoCtrl.text,
      corpoEstado: corpoEstadoCtrl.text,
      corpoEstadoOutros: corpoEstOu,
      dataNecropsia: dataNecropsiaFinal,
      horaNecropsia: horaNecropsiaFinal,
      causaMorte: causasMorteList,
      isDraftSynced: false,
      atualizadoEm: DateTime.now().toUtc(),
      versao: casoBase.versao + 1,
    );
  }

  /// Descarta todos os controladores de texto ativos.
  void dispose() {
    numeroLaudoCtrl.dispose();
    numeroRequisicaoCtrl.dispose();
    boCtrl.dispose();
    picCtrl.dispose();
    reqOrigemCtrl.dispose();
    delegaciaSolicitanteCtrl.dispose();
    reqDestinoCtrl.dispose();
    nomeVitimaCtrl.dispose();
    numeroDeclaracaoObitoCtrl.dispose();
    dataObitoCtrl.dispose();
    horaObitoCtrl.dispose();
    tipoEstimativaHoraObitoCtrl.dispose();
    sexoBiologicoEstimadoCtrl.dispose();
    corpoEstadoCtrl.dispose();
    corpoEstadoOutrosCtrl.dispose();
    lacunas.dispose();
    vestesCtrl.dispose();
    tanatoImediatoCtrl.dispose();
    tanatoConsecutivoCtrl.dispose();
    tanatoObservacaoCtrl.dispose();
    discussaoCtrl.dispose();
    conclusaoCtrl.dispose();
    quesito1Ctrl.dispose();
    quesito3Ctrl.dispose();
    quesito4Ctrl.dispose();

    for (var ctrl in causasMorteCtrls) {
      ctrl.dispose();
    }
  }
}
