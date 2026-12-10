import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:croqui_forense_mvp/data/repositories/caso_repository.dart';
import 'package:croqui_forense_mvp/data/repositories/usuario_repository.dart';
import 'package:croqui_forense_mvp/data/models/caso_model.dart';
import 'package:croqui_forense_mvp/data/models/usuario_model.dart';
import 'package:croqui_forense_mvp/data/models/achado_model.dart';
import 'package:croqui_forense_mvp/data/models/evidencia_multimidia_model.dart';
import 'package:croqui_forense_mvp/data/models/dados_laudo_model.dart';
import 'package:croqui_forense_mvp/data/models/exame_solicitado_model.dart';
import 'package:croqui_forense_mvp/data/models/exames/exame_solicitado_model.dart';
import 'package:croqui_forense_mvp/data/models/protocolo_lookup_model.dart';
import 'package:croqui_forense_mvp/domain/repositories/remote_data_source.dart';

/// **Executa em isolate.**
///
/// Lê os arquivos físicos de imagem referenciados no laudo e os converte em buffers Base64 de forma assíncrona.
/// Isola o consumo de memória e a decodificação I/O para evitar travamentos na thread principal de renderização.
Future<Map<String, dynamic>> _gerarJsonBase64Background(
  Map<String, dynamic> params,
) async {
  final Map<String, dynamic> dadosBase = params['dados_json'];

  List<dynamic> anexosOriginais = dadosBase['6_anexos_fotograficos'] ?? [];
  List<Map<String, dynamic>> anexosComImagem = [];

  for (var anexo in anexosOriginais) {
    String path = anexo['caminho_arquivo'];
    File file = File(path);

    if (file.existsSync()) {
      try {
        final base64Buffer = StringBuffer();
        final base64Input = const Base64Encoder().startChunkedConversion(
          StringConversionSink.fromStringSink(base64Buffer),
        );

        await for (final chunk in file.openRead()) {
          base64Input.add(chunk);
        }

        base64Input.close();

        final String base64String = base64Buffer.toString();

        Map<String, dynamic> novoAnexo = Map.from(anexo);
        novoAnexo.remove('caminho_arquivo');
        novoAnexo['mime_type'] = 'image/jpeg';
        novoAnexo['conteudo_base64'] = base64String;

        anexosComImagem.add(novoAnexo);
      } catch (e) {
        Map<String, dynamic> anexoErro = Map.from(anexo);
        anexoErro['erro_exportacao'] = "Falha ao ler arquivo: $e";
        anexosComImagem.add(anexoErro);
      }
    }
  }
  dadosBase['6_anexos_fotograficos'] = anexosComImagem;
  return dadosBase;
}

/// Serviço de domínio encarregado de gerenciar o ciclo de vida do [Caso] (Laudo Pericial Oficial).
///
/// Coordena a criação, o salvamento de rascunhos, a finalização e o congelamento de laudos
/// para fins de auditoria e assinatura, garantindo a integridade digital de todos os dados do exame pericial.
class CaseService {
  final CasoRepository _repository;
  final UsuarioRepository _usuarioRepository;
  final IRemoteDataSource? _remoteDataSource;

  CaseService(
    this._repository,
    this._usuarioRepository, [
    this._remoteDataSource,
  ]);

  /// Consulta os dados cadastrais prévios de um procedimento pericial no servidor central a partir do PIC.
  Future<ProtocoloLookupModel?> getDadosPorPic(String pic) async {
    if (_remoteDataSource == null) return null;
    return await _remoteDataSource.getDadosPorPic(pic);
  }

  /// Inicializa e registra um novo [Caso] (Laudo Pericial Oficial) no repositório do dispositivo.
  ///
  /// Vincula o laudo ao [Usuario] criador através de seu identificador funcional.
  ///
  /// Throws [Exception] caso o repositório falhe na persistência inicial dos dados do laudo.
  Future<Caso> createNewCase({
    String? uuid,
    required Usuario criador,
    required String numeroLaudo,
    Map<String, dynamic> dadosIniciais = const {},
    String numeroPic = '',
    String numeroBo = '',
    String numeroRequisicao = '',
    String nomeVitima = '',
    String destino = '',
    String requisitante = '',
    String? delegaciaSolicitante,
    String? numeroDeclaracaoObito,
    String? dataObito,
    String? horaObito,
    String? sexoBiologicoEstimado,
    List<String> atnsIds = const [],
    List<EvidenciaMultimidia> evidencias = const [],
  }) async {
    if (uuid != null && uuid.isNotEmpty) {
      final casoExistente = await _repository.getCaseByUuid(uuid);
      if (casoExistente != null) {
        debugPrint(
          '[CaseService] 🔄 Caso com UUID oficial $uuid já existe localmente. Retornando existente sem duplicar.',
        );
        return casoExistente;
      }
    }

    final novoCaso = Caso.novo(
      uuid: uuid,
      idUsuarioCriador: criador.id,
      numeroLaudoExterno: numeroLaudo,
      dadosLaudo: DadosLaudoModel.fromMap(dadosIniciais),
      numeroPic: numeroPic,
      numeroBo: numeroBo,
      numeroRequisicao: numeroRequisicao,
      nomeVitima: nomeVitima,
      destino: destino,
      requisitante: requisitante,
      delegaciaSolicitante: delegaciaSolicitante,
      numeroDeclaracaoObito: numeroDeclaracaoObito,
      dataObito: dataObito,
      horaObito: horaObito,
      sexoBiologicoEstimado: sexoBiologicoEstimado,
      atnsIds: atnsIds,
      evidenciasMultimidia: evidencias,
    );
    if (evidencias.isNotEmpty) {
      await _repository.insertCaseComEvidenciasLote(novoCaso, evidencias);
    } else {
      await _repository.insertCase(novoCaso);
    }
    return novoCaso;
  }

  /// Persiste um caso recém-criado junto com seu lote de evidências multimídia iniciais.
  Future<void> salvarCasoComEvidenciasLote(
    Caso caso,
    List<EvidenciaMultimidia> evidencias,
  ) async {
    await _repository.insertCaseComEvidenciasLote(caso, evidencias);
  }

  /// Retorna todos os [Caso]s (Laudos) do usuário logado gravados no repositório local.
  Future<List<Caso>> listarCasos(String usuarioId) async =>
      await _repository.getAllCases(usuarioId);

  /// Localiza um [Caso] (Laudo) específico com base em seu identificador universal único ([uuid]).
  Future<Caso?> buscarCasoPorUuid(String uuid) async =>
      _repository.getCaseByUuid(uuid);

  /// Finaliza e congela o [Caso] (Laudo) para auditoria e assinatura eletrônica do perito.
  ///
  /// Altera o status do caso para [StatusCaso.finalizado], bloqueando modificações diretas
  /// em lesões e fotos associadas a fim de manter a inalterabilidade da prova técnica.
  ///
  /// Throws [Exception] caso o laudo com o [casoUuid] fornecido não seja localizado no banco local.
  Future<void> finalizarCaso(
    String casoUuid,
    Map<String, dynamic> dadosConclusao,
  ) async {
    final casoAtual = await _repository.getCaseByUuid(casoUuid);
    if (casoAtual == null) throw Exception('Caso não encontrado: $casoUuid');

    final Map<String, dynamic> dadosAtualizados = casoAtual.dadosLaudo.toMap();
    dadosAtualizados.addAll(dadosConclusao);

    final casoFinalizado = casoAtual.copyWith(
      status: StatusCaso.finalizado,
      dadosLaudo: DadosLaudoModel.fromMap(dadosAtualizados),
      versao: casoAtual.versao + 1,
      atualizadoEm: DateTime.now(),
    );
    await _repository.updateCase(casoFinalizado);
  }

  /// Recupera a lista de evidências multimídia gerais associadas a um laudo ([casoUuid]).
  Future<List<EvidenciaMultimidia>> getEvidenciasGerais(String casoUuid) =>
      _repository.getEvidenciasGerais(casoUuid);

  /// Salva uma nova evidência multimídia geral com trava de imutabilidade forense.
  ///
  /// Throws [Exception] caso o laudo já esteja finalizado.
  Future<void> salvarEvidenciaGeral(EvidenciaMultimidia ev) async {
    final caso = await _repository.getCaseByUuid(ev.casoUuid);
    if (caso != null && caso.status == StatusCaso.finalizado) {
      throw Exception(
        "Segurança Jurídica: Este laudo já está finalizado e é imutável.",
      );
    }
    await _repository.insertEvidenciaGeral(ev);
  }

  /// Remove uma evidência multimídia geral respeitando a trava de imutabilidade de laudos finalizados.
  ///
  /// Throws [Exception] caso o laudo vinculado esteja finalizado.
  Future<void> removerEvidenciaGeral(String uuid) async {
    final ev = await _repository.getEvidenciaByUuid(uuid);
    if (ev != null) {
      final caso = await _repository.getCaseByUuid(ev.casoUuid);
      if (caso != null && caso.status == StatusCaso.finalizado) {
        throw Exception(
          "Segurança Jurídica: Este laudo já está finalizado e é imutável.",
        );
      }
    }
    await _repository.deleteEvidenciaGeral(uuid);
  }

  /// Recupera a lista simplificada de exames solicitados de um laudo.
  Future<List<ExameSolicitado>> getExamesSolicitados(String casoUuid) =>
      _repository.getExamesSolicitados(casoUuid);

  /// Salva ou atualiza os lacres dos exames complementares solicitados.
  ///
  /// Throws [Exception] caso o laudo já esteja com status finalizado.
  Future<void> salvarExamesSolicitados({
    required String casoUuid,
    required String? anatomoLacre,
    required String? toxicologicoLacre,
    required String? geneticaLacre,
    required String? outrosLacre,
  }) async {
    final caso = await _repository.getCaseByUuid(casoUuid);
    if (caso != null && caso.status == StatusCaso.finalizado) {
      throw Exception(
        "Segurança Jurídica: Este laudo já está finalizado e é imutável.",
      );
    }
    await _repository.salvarExamesSolicitados(
      casoUuid: casoUuid,
      anatomoLacre: anatomoLacre,
      toxicologicoLacre: toxicologicoLacre,
      geneticaLacre: geneticaLacre,
      outrosLacre: outrosLacre,
    );
  }

  /// Executa o expurgo de laudos antigos finalizados no banco local SQLite (retenção forense > 15 dias).
  ///
  /// Garante que o armazenamento local não se esgote, mantendo a integridade de laudos em andamento.
  Future<void> expurgarCasosAntigos() => _repository.expurgarCasosAntigos();

  /// Recupera todas as evidências multimídia associadas a um laudo (tanto gerais quanto de lesões).
  Future<List<EvidenciaMultimidia>> getEvidenciasPorCaso(String casoUuid) =>
      _repository.getEvidenciasPorCaso(casoUuid);

  /// Recupera a lista completa e estruturada de exames complementares solicitados ([ExameSolicitadoModel]).
  Future<List<ExameSolicitadoModel>> getExamesPorCaso(String casoUuid) =>
      _repository.getExamesPorCaso(casoUuid);

  /// Salva ou atualiza a coleção completa de exames complementares ([ExameSolicitadoModel]).
  ///
  /// Throws [Exception] caso o laudo já esteja finalizado.
  Future<void> salvarExames(
    String casoUuid,
    List<ExameSolicitadoModel> exames,
  ) async {
    final caso = await _repository.getCaseByUuid(casoUuid);
    if (caso != null && caso.status == StatusCaso.finalizado) {
      throw Exception(
        'Segurança Jurídica: Este laudo já está finalizado e é imutável.',
      );
    }
    await _repository.salvarExames(casoUuid, exames);
  }

  /// Reabre um [Caso] (Laudo) finalizado, restaurando seu status para rascunho.
  ///
  /// Limpa as assinaturas de integridade e incrementa a versão do documento, permitindo
  /// que o perito altere ou insira novas marcações de lesões antes do fechamento oficial definitivo.
  ///
  /// Throws [Exception] caso o laudo com o [casoUuid] fornecido não seja localizado no repositório.
  Future<void> reabrirCaso(String casoUuid) async {
    final casoAtual = await _repository.getCaseByUuid(casoUuid);
    if (casoAtual == null) {
      throw Exception('Caso não encontrado: $casoUuid');
    }

    final casoReaberto = casoAtual.copyWith(
      status: StatusCaso.emAndamento,
      hashIntegridade: null,
      versao: casoAtual.versao + 1,
      atualizadoEm: DateTime.now(),
    );
    await _repository.reabrirCaso(casoReaberto);
  }

  /// Persiste as atualizações em modo rascunho de um [Caso] (Laudo).
  ///
  /// Throws [Exception] caso o laudo já tenha sido finalizado (bloqueado para edição) e
  /// o perito tente salvar alterações sem antes realizar a reabertura formal.
  Future<void> salvarRascunho(Caso caso) async {
    final casoExistente = await _repository.getCaseByUuid(caso.uuid);
    if (casoExistente != null &&
        casoExistente.status == StatusCaso.finalizado) {
      if (caso.status != StatusCaso.finalizado) {
        throw Exception(
          "Segurança Jurídica: Para alterar um laudo finalizado, utilize a reabertura formal.",
        );
      }
      throw Exception(
        "Segurança Jurídica: Este laudo já está finalizado e é imutável.",
      );
    }

    final casoAtualizado = caso.copyWith(
      atualizadoEm: DateTime.now(),
      isDraftSynced: false,
    );
    await _repository.updateCase(casoAtualizado);
  }

  /// Atualiza exclusivamente o caminho físico local do PDF gerado.
  ///
  /// Utilizado após a geração do documento em disco para registrar onde o arquivo final foi salvo.
  /// Contorna a trava de rascunho intencionalmente, pois a exportação física do arquivo não altera
  /// o mérito probatório nem fere a segurança jurídica de um laudo finalizado.
  ///
  /// Throws [Exception] caso o laudo não seja localizado.
  Future<void> atualizarCaminhoPdf(String casoUuid, String pdfPath) async {
    final casoExistente = await _repository.getCaseByUuid(casoUuid);
    if (casoExistente == null) {
      throw Exception('Caso não encontrado: $casoUuid');
    }

    final casoAtualizado = casoExistente.copyWith(pdfLocalPath: pdfPath);
    await _repository.updateCase(casoAtualizado);
  }

  /// **Executa em isolate.**
  ///
  /// Exporta o [Caso] (Laudo) em um arquivo JSON consolidado para auditoria externa.
  ///
  /// Realiza a conversão de todas as evidências fotográficas cadastradas para codificação Base64.
  /// A leitura e codificação de imagens são processadas em segundo plano via `compute()`
  /// para evitar o travamento da interface visual (UI Thread) no dispositivo do perito.
  ///
  /// Throws [Exception] caso o laudo com [casoUuid] não exista ou ocorra um erro de leitura
  /// dos arquivos físicos das evidências de imagem.
  Future<File> exportarJsonUnicoComBase64({
    required String casoUuid,
    required String nomeExportador,
    required String diretorioTemp,
  }) async {
    final caso = await _repository.getCaseByUuid(casoUuid);
    if (caso == null) throw Exception('Caso não encontrado: $casoUuid');
    final achados = await _repository.getAchadosPorCaso(casoUuid);

    final usuarioCriador = await _usuarioRepository.getUsuarioById(
      caso.idUsuarioCriador,
    );
    final String nomeRealCriador =
        usuarioCriador?.nomeCompleto ??
        "Perito Desconhecido (ID: ${caso.idUsuarioCriador})";
    final Map<String, dynamic> dadosBase = _montarMapaBase(
      caso,
      achados,
      nomeRealCriador,
      nomeExportador,
    );

    final Map<String, dynamic> jsonFinalMap = await compute(
      _gerarJsonBase64Background,
      {'dados_json': dadosBase},
    );

    final String safeLaudoNum = (caso.numeroLaudoExterno ?? 'sem_numero')
        .replaceAll('/', '-');
    final String fileName = 'laudo_completo_$safeLaudoNum.json';
    final File file = File('$diretorioTemp/$fileName');
    final String jsonString = const JsonEncoder.withIndent(
      '  ',
    ).convert(jsonFinalMap);
    await file.writeAsString(jsonString, flush: true);

    return file;
  }

  Map<String, dynamic> _montarMapaBase(
    Caso caso,
    List<Achado> achados,
    String nomeCriador,
    String nomeExportador,
  ) {
    return {
      'documento': {
        'titulo': 'Laudo Pericial Cadavérico',
        'versao_schema': '2.0',
      },
      '1_cabecalho': _buildCabecalho(caso, nomeCriador),
      '2_descritivo_lesoes': _buildListaAchados(achados),
      '3_exames_complementares': _buildExamesComplementares(
        caso.dadosLaudo.toMap(),
      ),
      '4_analise_medico_legal': _buildAnaliseMedicoLegal(
        caso.dadosLaudo.toMap(),
      ),
      '5_respostas_quesitos': _buildRespostasQuesitos(caso.dadosLaudo.toMap()),
      '6_anexos_fotograficos': _buildGaleriaFotos(
        caso.dadosLaudo.toMap(),
        achados,
      ),
      '7_auditoria_exportacao': _buildAuditoria(nomeExportador),
    };
  }

  Map<String, dynamic> _buildCabecalho(Caso caso, String nomeCriador) {
    final cabecalho = caso.dadosLaudo.cabecalho.toMap();
    final identificacao = caso.dadosLaudo.identificacao.toMap();

    return {
      'meta_info': {
        'uuid': caso.uuid,
        'data_criacao': caso.criadoEmDispositivo.toIso8601String(),
        'data_exportacao': DateTime.now().toIso8601String(),
        'perito_responsavel': nomeCriador,
        'numero_laudo': caso.numeroLaudoExterno,
        'versao_app': '1.1.0',
      },
      'dados_requisicao': cabecalho,
      'dados_identificacao': identificacao,
    };
  }

  List<Map<String, dynamic>> _buildListaAchados(List<Achado> achados) {
    return achados.map((a) {
      final d = a.dadosPreenchidos;
      return {
        'sequencial': a.numeroSequencial,
        'tipo': d['type_label'],
        'local': d['local_anatomico_nome'],
        'tamanho': a.tamanho,
        'profundidade': a.profundidade,
        'descricao': a.observacoesTexto,
        'posicao_croqui': d['view'],
      };
    }).toList();
  }

  Map<String, dynamic> _buildExamesComplementares(Map<String, dynamic> dados) {
    final exames = dados['exames_complementares'] ?? {};
    return {
      'anatomo_patologico': exames['anatomo'],
      'toxicologico': exames['toxicologico'],
      'outros_exames': exames['outros'],
    };
  }

  Map<String, dynamic> _buildAnaliseMedicoLegal(Map<String, dynamic> dados) {
    final conclusao = dados['conclusao'] ?? {};
    return {
      'discussao_do_caso': conclusao['discussao'],
      'conclusao_texto': conclusao['conclusao_texto'],
    };
  }

  Map<String, dynamic> _buildRespostasQuesitos(Map<String, dynamic> dados) {
    final conclusao = dados['conclusao'] ?? {};
    return {
      '1_houve_morte': conclusao['quesito_1_morte'],
      '2_qual_causa': conclusao['causas_morte'] ?? conclusao['quesito_2_causa'],
      '3_qual_instrumento': conclusao['quesito_3_instrumento'],
      '4_qual_meio': conclusao['quesito_4_meio'],
    };
  }

  List<Map<String, dynamic>> _buildGaleriaFotos(
    Map<String, dynamic> dados,
    List<Achado> achados,
  ) {
    List<Map<String, dynamic>> galeria = [];
    final identificacao = dados['identificacao'] ?? {};

    if (identificacao['fotos'] != null && identificacao['fotos'] is List) {
      List<dynamic> fotosId = identificacao['fotos'];
      for (int i = 0; i < fotosId.length; i++) {
        galeria.add({
          'contexto': 'IDENTIFICACAO',
          'ordem': 'ID_${i + 1}',
          'titulo': 'Foto Identificação ${i + 1}',
          'caminho_arquivo': fotosId[i].toString(),
        });
      }
    }

    for (var a in achados) {
      final d = a.dadosPreenchidos;
      List<String> fotos = [];
      if (d['photos'] != null) {
        fotos = List<String>.from(d['photos']);
      } else if (d['photo_path'] != null) {
        fotos.add(d['photo_path']);
      }

      for (int i = 0; i < fotos.length; i++) {
        galeria.add({
          'contexto': 'LESÃO',
          'ordem': 'ACHADO_${a.numeroSequencial}',
          'titulo':
              "Foto do Achado #${a.numeroSequencial} - ${d['type_label']}",
          'descricao':
              "Local: ${d['local_anatomico_nome']}. Obs: ${a.observacoesTexto ?? ''}",
          'caminho_arquivo': fotos[i],
        });
      }
    }
    return galeria;
  }

  Map<String, dynamic> _buildAuditoria(String nomeExportador) {
    return {
      'responsavel_pela_exportacao': nomeExportador,
      'data_hora_exportado': DateTime.now().toIso8601String(),
      'software_origem': 'Necropsia Digital App v1.1',
    };
  }
}
