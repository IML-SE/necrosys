import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:sentry_flutter/sentry_flutter.dart';
import 'package:uuid/uuid.dart';

import 'package:dio/dio.dart';
import 'dart:convert';
import 'package:sqflite_sqlcipher/sqflite.dart';
import 'package:croqui_forense_mvp/core/network/api_client.dart';
import 'package:croqui_forense_mvp/data/models/caso_model.dart';
import 'package:croqui_forense_mvp/data/models/achado_model.dart';
import 'package:croqui_forense_mvp/data/models/balistica_model.dart';
import 'package:croqui_forense_mvp/data/models/evidencia_multimidia_model.dart';
import 'package:croqui_forense_mvp/data/models/parsed_sync_payload.dart';
import 'package:croqui_forense_mvp/core/utils/uuid_helper.dart';
import 'package:croqui_forense_mvp/domain/services/device_info_service.dart';
import 'package:croqui_forense_mvp/core/utils/sentry_helper.dart';
import 'package:croqui_forense_mvp/domain/repositories/remote_data_source.dart';
import 'package:croqui_forense_mvp/domain/services/auth_service.dart';
import 'package:croqui_forense_mvp/core/exceptions/auth_exception.dart';
import 'package:croqui_forense_mvp/core/security/key_storage_interface.dart';
import 'package:croqui_forense_mvp/core/security/secure_key_storage.dart';
import 'package:croqui_forense_mvp/data/models/usuario_model.dart';
import 'package:croqui_forense_mvp/core/utils/storage_path_helper.dart';
import 'package:croqui_forense_mvp/domain/services/laudo_builder_service.dart';
import 'package:croqui_forense_mvp/domain/services/active_case_lock_service.dart';

/// Contrato de repositório local responsável pelas operações de leitura, gravação e integridade
/// dos [Caso]s (Laudos), [Achado]s e [EvidenciaMultimidia] durante o processo de sincronização.
abstract interface class ISyncRepository {
  /// Instância do banco de dados SQLite criptografado (SQLCipher) para auditoria e operações de baixo nível.
  Future<Database> get database;

  /// Obtém todos os [Caso]s pendentes de sincronização do perito (EM_ANDAMENTO, RASCUNHO, LAUDO_PENDENTE ou FINALIZADO) com `is_draft_synced = 0`.
  Future<List<Caso>> getCasosPendentesSync(String usuarioId);

  /// Obtém todos os [Caso]s finalizados do usuário que ainda não foram sincronizados com o servidor central.
  Future<List<Caso>> getCasosNaoSincronizados(String usuarioId);

  /// Obtém todos os [Caso]s em rascunho do usuário com `is_draft_synced = 0` pendentes de envio.
  Future<List<Caso>> getRascunhosNaoSincronizados(String usuarioId);

  /// Recupera todas as lesões corporais ([Achado]s) associadas a um determinado [Caso] pelo seu identificador único.
  Future<List<Achado>> getAchadosPorCaso(String casoUuid);

  /// Recupera em lote todos os [Achado]s pertencentes aos identificadores de [Caso]s informados.
  Future<Map<String, List<Achado>>> getAchadosEmLote(List<String> casoUuids);

  /// Retorna as lesões que possuem evidência fotográfica capturada localmente mas ainda pendente de envio.
  Future<Map<String, List<Achado>>> getAchadosComFotosPendentesEmLote(
    List<String> casoUuids,
  );

  /// Atualiza o status local do [Caso] finalizado para sincronizado (`StatusCaso.sincronizado`).
  Future<void> marcarCasoComoSincronizado(Caso caso);

  /// Registra localmente erro ou conflito de concorrência na sincronização do caso.
  Future<void> marcarCasoComErroDeSincronizacao(String casoUuid);

  /// Atualiza a marcação local de um rascunho como sincronizado no SQLite (`is_draft_synced = 1`).
  /// Quando [expectedVersao] é informado, aplica a atualização apenas se a versão local não tiver avançado.
  Future<void> marcarRascunhoComoSincronizado(
    String casoUuid, {
    int? expectedVersao,
  });

  /// Atualiza o status local da evidência fotográfica de um [Achado] para sincronizada.
  Future<void> marcarFotoComoSincronizada(Achado achado);

  /// Recupera as evidências multimídia pendentes de envio para um caso específico.
  Future<List<Map<String, dynamic>>> getEvidenciasPendentesPorCaso(
    String casoUuid,
  );

  /// Motor de Upsert transacional (Sincronização PULL). Resolve conflitos de versão e persiste casos, achados e evidências.
  Future<void> upsertCasoTransaction(ParsedSyncPayload payload);

  /// Obtém todas as evidências pendentes globalmente (desacopladas do status do Caso).
  Future<List<Map<String, dynamic>>> getTodasEvidenciasPendentesGlobais();

  /// Recupera todas as evidências multimídia vinculadas ao [casoUuid].
  Future<List<EvidenciaMultimidia>> getEvidenciasPorCaso(
    String casoUuid, {
    bool incluirRemovidas = false,
  });

  /// Marca uma evidência multimídia como sincronizada pelo seu [uuid].
  Future<void> marcarEvidenciaComoSincronizada(
    String uuid, {
    String? chaveStorage,
    String? hashArquivo,
  });

  /// Invalida (soft-delete) uma evidência multimídia órfã cujo arquivo físico não existe mais em disco.
  Future<void> invalidarEvidenciaOrfa(String uuid);

  /// Atualiza a URL remota do documento PDF (`pdf_url`) no SQLite após upload bem-sucedido.
  Future<void> atualizarPdfUrl(String casoUuid, String pdfUrl);
}

/// Exceção lançada quando a comunicação com a API central falha devido à indisponibilidade do backend ou problemas de conectividade.
class SyncNetworkException implements Exception {
  /// Mensagem descritiva da falha de rede.
  final String message;

  /// Código de status HTTP, quando disponível.
  final int? statusCode;

  const SyncNetworkException(this.message, {this.statusCode});

  @override
  String toString() => message;
}

/// Exceção lançada quando o push dos dados textuais de sincronização dos laudos é rejeitado pelo servidor central.
class SyncPushTextualException implements Exception {
  /// Mensagem retornada pelo servidor ou camada de transporte.
  final String message;

  /// Código de resposta HTTP.
  final int? statusCode;

  const SyncPushTextualException(this.message, {this.statusCode});

  @override
  String toString() => message;
}

/// Exceção lançada quando ocorre uma falha no upload de uma Evidência Fotográfica de um achado para a central.
class SyncUploadEvidenciaException implements Exception {
  /// Mensagem detalhada da falha.
  final String message;

  /// Identificador único do caso relacionado.
  final String casoUuid;

  /// Identificador do achado pericial, se houver vínculo direto.
  final String? achadoUuid;

  /// Código HTTP associado à falha.
  final int? statusCode;

  const SyncUploadEvidenciaException(
    this.message, {
    required this.casoUuid,
    this.achadoUuid,
    this.statusCode,
  });

  @override
  String toString() => message;
}

/// Indica que a evidência esperada não está disponível no armazenamento local.
class EvidenceNotFoundException implements Exception {
  /// Identificador único do caso.
  final String casoUuid;

  /// Identificador do achado pericial.
  final String? achadoUuid;

  /// Caminho do arquivo em disco não localizado.
  final String? filePath;

  const EvidenceNotFoundException({
    required this.casoUuid,
    this.achadoUuid,
    this.filePath,
  });

  @override
  String toString() =>
      'EvidenceNotFoundException(caso: $casoUuid, achado: $achadoUuid, arquivo: $filePath)';
}

/// Exceção geral lançada para falhas na integridade ou processamento da sincronização pericial.
class SyncException implements Exception {
  /// Descrição da inconsistência ou falha no ciclo de sincronização.
  final String message;

  const SyncException(this.message);

  @override
  String toString() => message;
}

/// Representa o resultado estruturado de um ciclo de sincronização pericial.
class SyncResult {
  /// Quantidade de laudos periciais enviados com sucesso nesta execução.
  final int casosEnviados;

  /// Quantidade de laudos periciais recebidos da base central nesta execução.
  final int casosRecebidos;

  /// Quantidade de evidências multimídia transmitidas com sucesso.
  final int fotosEnviadas;

  /// Quantidade de laudos que sofreram divergência ou conflito de concorrência.
  final int casosConflito;

  /// Quantidade de evidências multimídia que falharam durante a transmissão binária.
  final int fotosFalhas;

  /// Indica se a operação concluiu com pendências parciais.
  final bool temPendencias;

  /// Mensagem textual de feedback semântico para exibição ao perito legista.
  final String mensagem;

  const SyncResult({
    required this.casosEnviados,
    required this.casosRecebidos,
    required this.fotosEnviadas,
    required this.casosConflito,
    required this.fotosFalhas,
    required this.temPendencias,
    required this.mensagem,
  });

  /// Instancia um resultado de sucesso total ou ausência de pendências.
  factory SyncResult.sucesso({
    int casosEnviados = 0,
    int casosRecebidos = 0,
    int fotosEnviadas = 0,
  }) {
    final String msg;
    if (casosEnviados == 0 && casosRecebidos == 0) {
      msg = 'Tudo atualizado. Nenhum laudo pendente de sincronização.';
    } else if (casosEnviados > 0 && casosRecebidos > 0) {
      msg =
          '$casosEnviados laudo(s) sincronizado(s) e $casosRecebidos recebido(s).';
    } else if (casosEnviados > 0) {
      msg = casosEnviados == 1
          ? '1 laudo sincronizado com sucesso!'
          : '$casosEnviados laudos sincronizados com sucesso!';
    } else {
      msg = casosRecebidos == 1
          ? '1 laudo atualizado da central.'
          : '$casosRecebidos laudos atualizados da central.';
    }

    return SyncResult(
      casosEnviados: casosEnviados,
      casosRecebidos: casosRecebidos,
      fotosEnviadas: fotosEnviadas,
      casosConflito: 0,
      fotosFalhas: 0,
      temPendencias: false,
      mensagem: msg,
    );
  }

  /// Instancia um resultado com falhas parciais ou conflitos identificados.
  factory SyncResult.parcial({
    required int casosEnviados,
    required int casosRecebidos,
    required int fotosEnviadas,
    required int casosConflito,
    required int fotosFalhas,
  }) {
    final partes = <String>[];
    if (casosEnviados > 0) {
      partes.add('$casosEnviados enviado(s)');
    }
    if (casosConflito > 0) {
      partes.add('$casosConflito em conflito');
    }
    if (fotosFalhas > 0) {
      partes.add('$fotosFalhas foto(s) pendente(s)');
    }

    final resumo = partes.join(', ');
    return SyncResult(
      casosEnviados: casosEnviados,
      casosRecebidos: casosRecebidos,
      fotosEnviadas: fotosEnviadas,
      casosConflito: casosConflito,
      fotosFalhas: fotosFalhas,
      temPendencias: true,
      mensagem: 'Sincronização parcial: $resumo.',
    );
  }
}

/// Serviço de domínio encarregado da sincronização e conformidade dos dados periciais do IML.
///
/// Garante a integridade da cadeia de custódia dos laudos ([Caso]s), lesões ([Achado]s),
/// evidências fotográficas ([EvidenciaMultimidia]) e laudos compilados em PDF através de:
/// - Ordem estrita de reconciliação: Health Check -> PULL Primeiro -> PUSH Estruturado -> Upload de Mídias -> Upload de PDFs.
/// - Isolamento em Background Isolate para parsing de payloads massivos sem congelar a UI.
/// - Resolução determinística de conflitos (OCC - Optimistic Concurrency Control) com marcação de erros locais.
class SyncService {
  final IRemoteDataSource _remoteDataSource;
  final ISyncRepository _repository;
  final AuthService? _authService;
  final KeyStorageInterface _keyStorage;
  final IActiveCaseLockService? _activeCaseLockService;
  final LaudoBuilderService _laudoBuilderService;

  SyncService({
    required IRemoteDataSource remoteDataSource,
    required ISyncRepository repository,
    AuthService? authService,
    KeyStorageInterface? keyStorage,
    IActiveCaseLockService? activeCaseLockService,
    LaudoBuilderService? laudoBuilderService,
  }) : _remoteDataSource = remoteDataSource,
       _repository = repository,
       _authService = authService,
       _keyStorage = keyStorage ?? SecureKeyStorage(),
       _activeCaseLockService = activeCaseLockService,
       _laudoBuilderService = laudoBuilderService ?? LaudoBuilderService();

  final Set<String> _uuidsEmTransito = {};
  final Set<String> _laudosIgnoradosPorEdicaoAtiva = <String>{};
  bool _isSyncing = false;

  /// Conjunto imutável de identificadores ([Caso.uuid]s) de laudos remotos recebidos
  /// no ciclo mais recente de Pull que foram ignorados por estarem sob edição ativa
  /// no dispositivo pelo perito (ADR-0002).
  Set<String> get laudosIgnoradosPorEdicaoAtiva =>
      Set.unmodifiable(_laudosIgnoradosPorEdicaoAtiva);

  bool _isSessionExpiredError(Object error) {
    if (error is DioException) {
      if (error.response?.statusCode == 401 ||
          error.response?.statusCode == 403 ||
          error.error is SessionExpiredException) {
        return true;
      }
    }
    if (error is SyncUploadEvidenciaException) {
      if (error.statusCode == 401 || error.statusCode == 403) {
        return true;
      }
    }
    if (error is SessionExpiredException) return true;
    return false;
  }

  /// Executa o fluxo completo de sincronização pericial do dispositivo com a central.
  ///
  /// Valida a conectividade real através de health check preliminar para evitar falsos positivos
  /// quando o backend estiver inoperante. Realiza o pull dos casos remotos atualizados e o push
  /// em lote dos laudos pendentes (JSON, mídias e relatórios PDF).
  Future<SyncResult> execute() async {
    if (_isSyncing) {
      debugPrint(
        '[SyncService] Sincronização já em andamento. Abortando duplo-clique.',
      );
      return const SyncResult(
        casosEnviados: 0,
        casosRecebidos: 0,
        fotosEnviadas: 0,
        casosConflito: 0,
        fotosFalhas: 0,
        temPendencias: false,
        mensagem: 'Sincronização em processamento.',
      );
    }
    _isSyncing = true;
    try {
      debugPrint('[SyncService] Iniciando sincronização...');

      final isServerAlive = await _remoteDataSource.checkHealth();
      if (!isServerAlive) {
        throw const SyncNetworkException(
          'Servidor central indisponível. Verifique se o backend está ativo e acessível na rede.',
        );
      }

      final usuarioId = _authService?.usuario?.id;
      if (usuarioId == null || usuarioId.isEmpty) {
        throw const AuthException(
          'Nenhum perito autenticado para sincronizar laudos.',
        );
      }

      // 1. PULL PRIMEIRO: Baixar casos atualizados da central
      final int casosRecebidos = await _pullCasosInternal();

      // 2. PUSH DEPOIS: Buscar e enviar laudos e rascunhos pendentes locais
      final List<Caso> casosParaEnviar = await _repository
          .getCasosPendentesSync(usuarioId);

      int totalCasosConflito = 0;
      int totalFotosFalhas = 0;
      int totalFotosEnviadas = 0;
      int casosEnviadosComSucesso = 0;

      if (casosParaEnviar.isNotEmpty) {
        debugPrint(
          '[SyncService] Preparando push sequencial de ${casosParaEnviar.length} casos pendentes.',
        );

        final Map<String, dynamic> syncResult;
        try {
          debugPrint(
            '[SyncService] Fazendo push textual (Bulk) de ${casosParaEnviar.length} casos...',
          );
          syncResult = await _pushTextual(casosParaEnviar);
        } on DioException catch (e, stackTrace) {
          if (_isSessionExpiredError(e)) {
            rethrow;
          }
          await Sentry.captureException(e, stackTrace: stackTrace);
          throw SyncNetworkException(
            'Falha de rede ao transmitir laudos para a central: ${e.message ?? 'conexão interrompida'}',
            statusCode: e.response?.statusCode,
          );
        } on SyncPushTextualException catch (e, stackTrace) {
          await Sentry.captureException(e, stackTrace: stackTrace);
          rethrow;
        } catch (e, stackTrace) {
          await Sentry.captureException(e, stackTrace: stackTrace);
          throw SyncException('Erro inesperado na transmissão dos laudos: $e');
        }

        final conflitosUuids = Set<String>.from(
          syncResult['conflitos'] ?? const <String>[],
        );
        final salvosUuids = Set<String>.from(
          syncResult['casos_salvos'] ?? const <String>[],
        );

        totalCasosConflito = conflitosUuids.length;

        for (final caso in casosParaEnviar) {
          if (_authService != null && !_authService.isLogged) {
            throw const AuthException(
              'Sessão expirada durante o ciclo de envio.',
            );
          }

          if (conflitosUuids.contains(caso.uuid) ||
              !salvosUuids.contains(caso.uuid)) {
            debugPrint(
              '[SyncService] Caso ${caso.uuid} em conflito ou rejeitado no Passo 1 (JSON). Pulando mídias e PDFs (Fail-Fast).',
            );
            await _repository.marcarCasoComErroDeSincronizacao(caso.uuid);
            continue;
          }

          bool falhaNoCaso = false;

          final List<Map<String, dynamic>> evidenciasPendentes =
              await _repository.getEvidenciasPendentesPorCaso(caso.uuid);

          for (final ev in evidenciasPendentes) {
            try {
              final uploaded = await _processarUploadEvidencia(caso.uuid, ev);
              if (uploaded) totalFotosEnviadas++;
            } on DioException catch (e, stackTrace) {
              if (_isSessionExpiredError(e)) {
                rethrow;
              }
              falhaNoCaso = true;
              totalFotosFalhas++;
              debugPrint(
                '[SyncService] Falha de rede ao subir mídia ${ev['evidencia_uuid']}: $e',
              );
              await Sentry.captureException(e, stackTrace: stackTrace);
            } catch (e, stackTrace) {
              if (_isSessionExpiredError(e)) {
                rethrow;
              }
              falhaNoCaso = true;
              totalFotosFalhas++;
              debugPrint(
                '[SyncService] Falha inesperada ao subir mídia ${ev['evidencia_uuid']}: $e',
              );
              await Sentry.captureException(e, stackTrace: stackTrace);
            }
          }

          Caso casoAtualizado = caso;
          if (!falhaNoCaso) {
            try {
              casoAtualizado = await _sincronizarPdfCaso(caso);
            } on DioException catch (e, stackTrace) {
              falhaNoCaso = true;
              if (_isSessionExpiredError(e)) rethrow;
              debugPrint(
                '[SyncService] Falha de rede ao enviar PDF do caso ${caso.uuid}: $e',
              );
              await Sentry.captureException(e, stackTrace: stackTrace);
            } catch (e, stackTrace) {
              falhaNoCaso = true;
              debugPrint(
                '[SyncService] Falha inesperada ao enviar PDF do caso ${caso.uuid}: $e',
              );
              await Sentry.captureException(e, stackTrace: stackTrace);
            }
          }

          if (!falhaNoCaso) {
            try {
              if (caso.status == StatusCaso.finalizado) {
                await _confirmarCaso(casoAtualizado);
              } else {
                await _repository.marcarRascunhoComoSincronizado(caso.uuid);
              }
              casosEnviadosComSucesso++;
            } catch (e, stackTrace) {
              debugPrint(
                '[SyncService] Erro inesperado ao confirmar caso ${caso.uuid}: $e',
              );
              SentryHelper.setSyncErrorTag(caso.uuid);
              await Sentry.captureException(e, stackTrace: stackTrace);
              await _repository.marcarCasoComErroDeSincronizacao(caso.uuid);
            }
          } else {
            await _repository.marcarCasoComErroDeSincronizacao(caso.uuid);
          }
        }
      } else {
        debugPrint(
          '[SyncService] Nenhum caso pendente de sincronização para envio.',
        );
      }

      debugPrint('[SyncService] Ciclo concluído.');
      onPullCompleted?.call();

      if (totalCasosConflito > 0 || totalFotosFalhas > 0) {
        if (casosEnviadosComSucesso == 0 && casosRecebidos == 0) {
          throw SyncException(
            'Falha na sincronização: nenhum laudo pôde ser concluído ($totalCasosConflito conflito(s), $totalFotosFalhas falha(s) de mídia).',
          );
        }
        return SyncResult.parcial(
          casosEnviados: casosEnviadosComSucesso,
          casosRecebidos: casosRecebidos,
          fotosEnviadas: totalFotosEnviadas,
          casosConflito: totalCasosConflito,
          fotosFalhas: totalFotosFalhas,
        );
      }

      return SyncResult.sucesso(
        casosEnviados: casosEnviadosComSucesso,
        casosRecebidos: casosRecebidos,
        fotosEnviadas: totalFotosEnviadas,
      );
    } finally {
      _isSyncing = false;
    }
  }

  VoidCallback? onPullCompleted;

  /// Baixa casos da base central e sincroniza localmente através de Upsert com resolução de conflito.
  ///
  /// **Executa em isolate.**
  ///
  /// A desserialização e o parse pesado das estruturas dos casos remotos recebidos
  /// são executados em segundo plano via `compute(_parseCasosEmBackground, casosRemotos)`,
  /// garantindo fluidez da interface mesmo durante a ingestão de grandes volumes de laudos.
  Future<void> pullCasos() async {
    if (_isSyncing) {
      debugPrint(
        '[SyncService] Sincronização já em andamento. Abortando pullCasos.',
      );
      return;
    }
    _isSyncing = true;
    try {
      await _pullCasosInternal();
    } finally {
      _isSyncing = false;
    }
  }

  /// Executa internamente o procedimento de Pull garantindo reutilização de thread sem conflito de locks.
  Future<int> _pullCasosInternal() async {
    debugPrint('[SyncService] Iniciando Pull Synchronization...');
    try {
      final lastSync = await _keyStorage.read(key: 'last_sync_timestamp');

      final casosRemotos = await _remoteDataSource.pullCasos(
        lastSyncTimestamp: lastSync,
      );

      if (casosRemotos.isEmpty) {
        debugPrint('[SyncService] Nenhum caso recebido no pull.');
        return 0;
      }

      debugPrint(
        '[SyncService] Recebidos ${casosRemotos.length} caso(s) remoto(s) para sincronização local.',
      );
      _laudosIgnoradosPorEdicaoAtiva.clear();
      String? lastSuccessfulSyncTimestamp;

      final payloads = await compute(_parseCasosEmBackground, casosRemotos);

      for (final payload in payloads) {
        final casoUuid = payload.caso.uuid;

        // Proteção contra concorrência: se o laudo estiver em edição ativa na UI, não sobrescreve (ADR-0002).
        if (_activeCaseLockService != null &&
            _activeCaseLockService.isLocked(casoUuid)) {
          debugPrint(
            '[SyncService] ⚠️ Caso $casoUuid está sob edição ativa na UI. Ignorando upsert para evitar sobrescrita (ADR-0002).',
          );
          _laudosIgnoradosPorEdicaoAtiva.add(casoUuid);
          continue;
        }

        try {
          final statusRemoto = payload.caso.status;
          final dataLimiteExpurgo = DateTime.now().toUtc().subtract(
            const Duration(days: 15),
          );
          final atualizadoEmRemoto =
              payload.caso.atualizadoEm ??
              DateTime.tryParse(
                payload.rawJson['atualizado_em']?.toString() ?? '',
              );
          final bool ehFinalizadoAntigo =
              (statusRemoto == StatusCaso.finalizado ||
                  statusRemoto == StatusCaso.sincronizado) &&
              atualizadoEmRemoto != null &&
              atualizadoEmRemoto.toUtc().isBefore(dataLimiteExpurgo);

          if (ehFinalizadoAntigo) {
            debugPrint(
              '[SyncService] Caso finalizado antigo ($casoUuid, atualizado_em=$atualizadoEmRemoto) ignorado no Pull (fora da janela de retenção de 15 dias).',
            );
          } else {
            await _repository.upsertCasoTransaction(payload);
          }

          final atualizadoEm = payload.rawJson['atualizado_em']?.toString();
          if (atualizadoEm != null && atualizadoEm.isNotEmpty) {
            final parsedNovo = DateTime.tryParse(atualizadoEm);
            final parsedAtual = lastSuccessfulSyncTimestamp != null
                ? DateTime.tryParse(lastSuccessfulSyncTimestamp)
                : null;
            if (parsedAtual == null ||
                (parsedNovo != null && parsedNovo.isAfter(parsedAtual))) {
              lastSuccessfulSyncTimestamp = atualizadoEm;
            }
          }
        } catch (e, stackTrace) {
          debugPrint(
            '[SyncService] Erro ao sincronizar (upsert) o caso ${payload.caso.uuid}: $e\n$stackTrace',
          );
          final casoUuid = payload.caso.uuid;
          if (casoUuid.isNotEmpty) {
            try {
              await _repository.marcarCasoComErroDeSincronizacao(casoUuid);
            } catch (markError, markStackTrace) {
              debugPrint(
                '[SyncService] Não foi possível registrar sync_error para $casoUuid: $markError\n$markStackTrace',
              );
            }
          }
          continue;
        }
      }

      if (lastSuccessfulSyncTimestamp != null) {
        await _keyStorage.save(
          key: 'last_sync_timestamp',
          value: lastSuccessfulSyncTimestamp,
        );
      }

      debugPrint('[SyncService] Pull Synchronization concluído com sucesso.');
      onPullCompleted?.call();
      return casosRemotos.length;
    } on DioException catch (e, stackTrace) {
      if (_isSessionExpiredError(e)) {
        debugPrint('[SyncService] Sessão expirada (401) no Pull. Abortando.');
        rethrow;
      }
      debugPrint('[SyncService] Falha na rede durante o Pull: $e\n$stackTrace');
      rethrow;
    } catch (e, stackTrace) {
      debugPrint('[SyncService] Erro inesperado no Pull: $e\n$stackTrace');
      rethrow;
    }
  }

  /// Dispara a sincronização silenciosa de um novo rascunho de caso para rastreamento no backend.
  /// Não bloqueia a interface. Caso falhe por queda de rede, a marcação `is_draft_synced = 0` no SQLite
  /// garante o reenvio automático assim que a conectividade retornar.
  Future<void> pushCasoRascunho(Caso caso) async {
    if (_isSyncing || _uuidsEmTransito.contains(caso.uuid)) {
      debugPrint(
        '[SyncService] ⏸️ Sincronização já em andamento ou caso ${caso.uuid} em trânsito. Ignorando push duplicado.',
      );
      return;
    }
    _uuidsEmTransito.add(caso.uuid);

    try {
      debugPrint(
        '[SyncService] 🚀 Disparando push silencioso de rascunho para o caso ${caso.uuid}...',
      );
      await Sentry.captureMessage(
        'Iniciando ciclo de sincronização para o caso ${caso.uuid}',
        level: SentryLevel.info,
      );

      final achados = await _repository.getAchadosPorCaso(caso.uuid);
      final achadoUuidsNoSnapshot = achados.map((a) => a.uuid).toSet();

      final evidenciasBanco = await _repository.getEvidenciasPorCaso(
        caso.uuid,
        incluirRemovidas: true,
      );
      final casoParaEnvio = evidenciasBanco.isNotEmpty
          ? caso.copyWith(evidenciasMultimidia: evidenciasBanco)
          : caso;

      final casoJson = await _casoParaJson(casoParaEnvio, achados);
      final deviceId = await DeviceInfoService.getDeviceId();

      final payload = {
        'device_id': deviceId,
        'timestamp_sincronizacao': DateTime.now().toUtc().toIso8601String(),
        'casos': [casoJson],
      };

      final response = await _remoteDataSource.pushTextual(payload);

      final salvosUuids = Set<String>.from(
        response['casos_salvos'] ?? const <String>[],
      );
      final conflitosUuids = Set<String>.from(
        response['conflitos'] ?? const <String>[],
      );

      if (!salvosUuids.contains(caso.uuid) ||
          conflitosUuids.contains(caso.uuid)) {
        debugPrint(
          '[SyncService] ⚠️ Caso ${caso.uuid} em conflito ou rejeitado no Passo 1 (JSON). Pulando mídias e PDFs (Fail-Fast).',
        );
        return;
      }

      bool todasFotosSincronizadas = true;
      final evidenciasPendentes = await _repository
          .getEvidenciasPendentesPorCaso(caso.uuid);
      for (final ev in evidenciasPendentes) {
        final achadoUuidEv = ev['achado_uuid'] as String?;
        if (achadoUuidEv != null &&
            achadoUuidEv.isNotEmpty &&
            !achadoUuidsNoSnapshot.contains(achadoUuidEv)) {
          // Achado criado concorrentemente após o snapshot do Passo 1; evita ForeignKeyViolation no backend.
          todasFotosSincronizadas = false;
          continue;
        }

        try {
          await _processarUploadEvidencia(caso.uuid, ev);
        } catch (e, stackTrace) {
          if (_isSessionExpiredError(e)) {
            rethrow;
          }
          todasFotosSincronizadas = false;
          debugPrint(
            '[SyncService] ⚠️ Erro no upload de mídia de rascunho ${ev['evidencia_uuid']}: $e',
          );
          await Sentry.captureException(e, stackTrace: stackTrace);
        }
      }

      await _sincronizarPdfCaso(casoParaEnvio);

      if (todasFotosSincronizadas) {
        final pendentesAposUpload = await _repository
            .getEvidenciasPendentesPorCaso(caso.uuid);
        if (pendentesAposUpload.isEmpty) {
          await _repository.marcarRascunhoComoSincronizado(
            caso.uuid,
            expectedVersao: casoParaEnvio.versao,
          );
          debugPrint(
            '[SyncService] ✅ Push silencioso do rascunho ${caso.uuid} concluído e marcado como sincronizado.',
          );
        }
      }
    } catch (e, stackTrace) {
      if (_isSessionExpiredError(e)) {
        debugPrint(
          '[SyncService] 🛑 Sessão expirada (401/403) no push silencioso do rascunho. Abortando.',
        );
        rethrow;
      }
      debugPrint(
        '[SyncService] ⚠️ Push silencioso do rascunho falhou (dispositivo offline ou servidor indisponível): $e',
      );
      SentryHelper.setSyncErrorTag(caso.uuid);
      await Sentry.captureException(e, stackTrace: stackTrace);
    } finally {
      _uuidsEmTransito.remove(caso.uuid);
    }
  }

  /// Executa o upload binário de uma evidência pendente e atualiza seu estado no SQLite.
  /// Retorna `true` se houve envio físico do arquivo ao servidor.
  Future<bool> _processarUploadEvidencia(
    String casoUuid,
    Map<String, dynamic> ev,
  ) async {
    final evidenciaUuid = ev['evidencia_uuid'] as String? ?? '';
    final filePath = ev['caminho_arquivo_encriptado'] as String? ?? '';
    if (filePath.isEmpty || evidenciaUuid.isEmpty) return false;

    final file = File(filePath);
    if (!await file.exists()) {
      final trimmedPath = filePath.trim();
      final isExplicitRemoteKey =
          StoragePathHelper.isHttpUrl(trimmedPath) ||
          trimmedPath.startsWith('evidencias_multimidia/') ||
          trimmedPath.startsWith('casos/');
      if (isExplicitRemoteKey) {
        await _repository.marcarEvidenciaComoSincronizada(evidenciaUuid);
      } else {
        debugPrint(
          '[SyncService] Arquivo de evidência órfão não encontrado em disco ($filePath). Invalidando referência zumbi ($evidenciaUuid).',
        );
        await _repository.invalidarEvidenciaOrfa(evidenciaUuid);
      }
      return false;
    }

    var hash = (ev['hash_arquivo'] as String?) ?? '';
    if (hash.isEmpty) {
      final bytes = await file.readAsBytes();
      hash = sha256.convert(bytes).toString();
    }

    final chaveStorage = await _remoteDataSource.uploadEvidencia(
      casoUuid: casoUuid,
      achadoUuid: ev['achado_uuid'] as String?,
      evidenciaUuid: evidenciaUuid,
      hash: hash,
      filePath: filePath,
      descricao: ev['descricao'] as String?,
    );

    await _repository.marcarEvidenciaComoSincronizada(
      evidenciaUuid,
      chaveStorage: chaveStorage,
      hashArquivo: hash,
    );
    return true;
  }

  Future<Map<String, dynamic>> _pushTextual(List<Caso> casos) async {
    final achadosPorCaso = await _repository.getAchadosEmLote(
      casos.map((c) => c.uuid).toList(),
    );

    final List<Map<String, dynamic>> casosJson = [];
    for (final caso in casos) {
      debugPrint(
        '🔍 [AUDITORIA 2 - SQLITE] Caso ${caso.uuid} carregado do SQLite. Exames encontrados: ${caso.exames.length}',
      );
      final achados = achadosPorCaso[caso.uuid] ?? [];
      casosJson.add(await _casoParaJson(caso, achados));
    }

    final deviceId = await DeviceInfoService.getDeviceId();
    final payload = {
      'device_id': deviceId,
      'timestamp_sincronizacao': DateTime.now().toUtc().toIso8601String(),
      'casos': casosJson,
    };

    return await _remoteDataSource.pushTextual(payload);
  }

  Future<void> _confirmarCaso(Caso caso) async {
    await _repository.marcarCasoComoSincronizado(caso);
  }

  /// Sincroniza o PDF compilado do laudo via upload Multipart.
  /// Retorna um [Caso] atualizado contendo a `pdfUrl` remota gerada pelo backend.
  Future<Caso> _sincronizarPdfCaso(Caso caso) async {
    final localPath = caso.pdfLocalPath;
    if (localPath != null && localPath.isNotEmpty) {
      final pdfFile = File(localPath);
      if (pdfFile.existsSync()) {
        try {
          debugPrint(
            '[SyncService] 📄 Fazendo upload físico do Laudo PDF: ${caso.pdfLocalPath}',
          );
          final pdfUrl = await _remoteDataSource.uploadLaudoPdf(
            casoUuid: caso.uuid,
            filePath: pdfFile.path,
          );
          await _repository.atualizarPdfUrl(caso.uuid, pdfUrl);
          await Sentry.captureMessage(
            'Upload do Laudo concluído com sucesso: ${caso.uuid}',
            level: SentryLevel.info,
          );
          return caso.copyWith(pdfUrl: pdfUrl);
        } catch (e, stackTrace) {
          debugPrint(
            '[SyncService] ⚠️ Erro ao fazer upload do PDF para o caso ${caso.uuid}: $e',
          );
          SentryHelper.setSyncErrorTag(caso.uuid);
          await Sentry.captureException(e, stackTrace: stackTrace);
          rethrow;
        }
      }
    }
    return caso;
  }

  String _toDeterministicUuidV4(String namespace, String name) {
    return deterministicUuidV4(namespace, name);
  }

  Future<Map<String, dynamic>> _casoParaJson(
    Caso caso,
    List<Achado> achados,
  ) async {
    final uniqueDiagramNames = achados.map((a) => a.diagramaNome).toSet();

    final List<Map<String, dynamic>> diagramasJson = [];
    for (final diagName in uniqueDiagramNames) {
      final String diagramaUuid = _toDeterministicUuidV4(caso.uuid, diagName);

      diagramasJson.add({
        'uuid': diagramaUuid,
        'caso_uuid': caso.uuid,
        'nome_diagrama': diagName,
        'versao': 1,
        'removido': false,
        'criado_em': caso.criadoEmDispositivo.toUtc().toIso8601String(),
        'atualizado_em': (caso.atualizadoEm ?? caso.criadoEmDispositivo)
            .toUtc()
            .toIso8601String(),
      });
    }

    final payload = caso.toSyncMap();
    debugPrint(
      '🔍 [AUDITORIA 3 - JSON DART] Nó exames_solicitados gerado: ${jsonEncode(payload['exames_solicitados'])}',
    );
    payload['diagramas'] = diagramasJson;
    payload['achados'] = achados.map(_achadoParaJson).toList();

    // Contrato laudo-pacote/1 (Frente B): compilação canônica do laudo para renderização no backend
    try {
      final perito =
          _authService?.usuario ??
          Usuario(
            id: caso.idUsuarioCriador,
            nomeCompleto: 'Perito Médico-Legista',
            matriculaFuncional: '',
            roles: const ['PERITO'],
            ativo: true,
            hashPinOffline: '',
            salt: '',
            criadoEm: caso.criadoEmDispositivo,
          );

      final pacote = _laudoBuilderService.buildPacote(
        caso: caso,
        achados: achados,
        perito: perito,
        examesModel: caso.exames,
      );
      payload['laudo_pacote'] = pacote.toMap();
    } catch (e, st) {
      debugPrint(
        '[SyncService] Aviso: erro ao compilar laudo_pacote para o caso ${caso.uuid}: $e\n$st',
      );
    }

    return payload;
  }

  Map<String, dynamic> _achadoParaJson(Achado achado) {
    return achado.toSyncMap();
  }
}

/// Função pura e estática executada em uma Isolate secundária (Background Thread via `compute`).
///
/// Otimiza a ingestão massiva de dados do servidor central (`GET /sync/pull`), transferindo o parsing
/// e a alocação de memória (jsonDecode, factory instantiations) para fora da Main Thread,
/// prevenindo bloqueios ou travamentos de tela durante a sincronização Offline-First.
List<ParsedSyncPayload> _parseCasosEmBackground(
  List<Map<String, Object?>> payload,
) {
  final result = <ParsedSyncPayload>[];

  for (final jsonCaso in payload) {
    try {
      final casoBackend = Caso.fromMap(jsonCaso);

      final List<dynamic> rawEvidenciasList = [];
      if (jsonCaso['evidencias_multimidia'] is List) {
        rawEvidenciasList.addAll(jsonCaso['evidencias_multimidia'] as List);
      }
      if (jsonCaso['evidencias'] is List) {
        rawEvidenciasList.addAll(jsonCaso['evidencias'] as List);
      }

      if (jsonCaso['achados'] is List) {
        final achadosList = jsonCaso['achados'] as List;
        for (final achadoJson in achadosList) {
          if (achadoJson is Map) {
            final aMap = Map<String, dynamic>.from(achadoJson);
            if (aMap['evidencias_multimidia'] is List) {
              rawEvidenciasList.addAll(aMap['evidencias_multimidia'] as List);
            }
            if (aMap['evidencias'] is List) {
              rawEvidenciasList.addAll(aMap['evidencias'] as List);
            }
          }
        }
      }

      final evidencias = <EvidenciaMultimidia>[];
      final achadosComEvidenciaExplicita = <String>{};

      for (final evJson in rawEvidenciasList) {
        if (evJson is! Map) continue;
        final evMap = Map<String, dynamic>.from(evJson);
        final evBackend = EvidenciaMultimidia.fromMap(evMap);
        if (evBackend.uuid.isEmpty) continue;

        final bool isRemovido =
            evJson['removido'] == true || evJson['removido'] == 1;
        evidencias.add(
          evBackend.copyWith(
            fotoSincronizada: true,
            removido: isRemovido || evBackend.removido,
          ),
        );

        if (evBackend.achadoUuid != null && evBackend.achadoUuid!.isNotEmpty) {
          achadosComEvidenciaExplicita.add(evBackend.achadoUuid!);
        }
      }

      final achados = <Achado>[];
      final List<BalisticaModel> todasBalisticas = [];
      todasBalisticas.addAll(casoBackend.balisticas);

      if (jsonCaso['balisticas'] is List) {
        for (final rawB in (jsonCaso['balisticas'] as List)) {
          if (rawB is! Map) continue;
          final bMap = Map<String, dynamic>.from(rawB);
          final bModel = BalisticaModel.fromMap(bMap);
          if (bModel.id.isNotEmpty &&
              !todasBalisticas.any(
                (b) =>
                    b.id.trim().toLowerCase() == bModel.id.trim().toLowerCase(),
              )) {
            todasBalisticas.add(bModel);
          }
        }
      }

      final Map<String, BalisticaModel> balisticasById = {};
      final Map<String, BalisticaModel> balisticasByAchadoUuid = {};
      final Map<String, BalisticaModel> balisticasByExameId = {};

      for (final b in todasBalisticas) {
        final bId = b.id.trim().toLowerCase();
        if (bId.isNotEmpty) {
          balisticasById[bId] = b;
        }
        if (b.achadoUuid != null && b.achadoUuid!.trim().isNotEmpty) {
          balisticasByAchadoUuid[b.achadoUuid!.trim().toLowerCase()] = b;
        }
        final bExameId = b.exameId.trim().toLowerCase();
        if (bExameId.isNotEmpty) {
          balisticasByExameId[bExameId] = b;
        }
      }

      if (jsonCaso['balisticas'] is List) {
        for (final rawB in (jsonCaso['balisticas'] as List)) {
          if (rawB is! Map) continue;
          final achadoId =
              rawB['achado_uuid']?.toString() ?? rawB['achado_id']?.toString();
          final bId = (rawB['id']?.toString() ?? rawB['uuid']?.toString())
              ?.trim()
              .toLowerCase();
          if (achadoId != null && achadoId.trim().isNotEmpty && bId != null) {
            final bModel = balisticasById[bId];
            if (bModel != null) {
              balisticasByAchadoUuid[achadoId.trim().toLowerCase()] = bModel;
            }
          }
        }
      }

      if (jsonCaso['achados'] is List) {
        final achadosList = jsonCaso['achados'] as List;
        for (final achadoJson in achadosList) {
          if (achadoJson is! Map) continue;
          final aMap = Map<String, dynamic>.from(achadoJson);

          if (aMap['caso_uuid'] == null ||
              aMap['caso_uuid'].toString().isEmpty) {
            aMap['caso_uuid'] = casoBackend.uuid;
          }

          if (aMap['diagrama_nome'] == null ||
              aMap['diagrama_nome'].toString().isEmpty) {
            final vistaRaw = aMap['vista_anatomica']?.toString();
            if (vistaRaw != null && vistaRaw.isNotEmpty) {
              aMap['diagrama_nome'] = vistaRaw;
            } else {
              try {
                final dpRaw = aMap['dados_preenchidos_json'];
                final dpMap = dpRaw is Map
                    ? dpRaw
                    : (dpRaw is String ? jsonDecode(dpRaw) as Map? : null);
                final viewVal = dpMap?['view']?.toString();
                aMap['diagrama_nome'] = (viewVal != null && viewVal.isNotEmpty)
                    ? viewVal
                    : 'GERAL';
              } catch (_) {
                aMap['diagrama_nome'] = 'GERAL';
              }
            }
          }

          if (aMap['diagrama_caso_uuid'] == null ||
              aMap['diagrama_caso_uuid'].toString().isEmpty) {
            aMap['diagrama_caso_uuid'] = casoBackend.uuid;
          }

          final achadoBackend = Achado.fromMap(aMap);
          if (achadoBackend.uuid.isEmpty) continue;

          final achadoUuidLower = achadoBackend.uuid.trim().toLowerCase();
          final detBalisticaId = deterministicUuidV5(
            achadoBackend.uuid,
            'balistica',
          ).toLowerCase();
          final legacyDetBalisticaId = deterministicUuidV4(
            achadoBackend.uuid,
            'balistica',
          ).toLowerCase();

          BalisticaModel? matchedBalistica =
              (detBalisticaId.isNotEmpty
                  ? balisticasById[detBalisticaId]
                  : null) ??
              (legacyDetBalisticaId.isNotEmpty
                  ? balisticasById[legacyDetBalisticaId]
                  : null);
          matchedBalistica ??= balisticasByAchadoUuid[achadoUuidLower];
          matchedBalistica ??= balisticasByExameId[achadoUuidLower];
          matchedBalistica ??= balisticasById[achadoUuidLower];
          if (matchedBalistica == null) {
            for (final b in todasBalisticas) {
              final bId = b.id.trim().toLowerCase();
              final bAchado = b.achadoUuid?.trim().toLowerCase();
              final bExame = b.exameId.trim().toLowerCase();
              if ((detBalisticaId.isNotEmpty && bId == detBalisticaId) ||
                  (legacyDetBalisticaId.isNotEmpty &&
                      bId == legacyDetBalisticaId) ||
                  (bAchado != null && bAchado == achadoUuidLower) ||
                  bExame == achadoUuidLower ||
                  bId == achadoUuidLower) {
                matchedBalistica = b;
                break;
              }
            }
          }

          final achadoReconciliado = matchedBalistica != null
              ? achadoBackend.copyWith(
                  tipoFerimento:
                      matchedBalistica.tipoFerimento ??
                      achadoBackend.tipoFerimento,
                  tipoObjeto:
                      matchedBalistica.tipoObjeto ?? achadoBackend.tipoObjeto,
                  numeroLacre:
                      matchedBalistica.numeroLacre ?? achadoBackend.numeroLacre,
                  comentarioAdicional:
                      matchedBalistica.comentarioAdicional ??
                      achadoBackend.comentarioAdicional,
                )
              : achadoBackend;

          final bool isRemovido =
              achadoJson['removido'] == true || achadoJson['removido'] == 1;
          achados.add(
            achadoReconciliado.copyWith(
              removido: isRemovido || achadoReconciliado.removido,
            ),
          );

          if (achadoBackend.photoPath != null &&
              achadoBackend.photoPath!.isNotEmpty &&
              !achadosComEvidenciaExplicita.contains(achadoBackend.uuid)) {
            final evidenciaUuid = const Uuid().v5(
              casoBackend.uuid,
              'achado-evidencia-${achadoBackend.uuid}',
            );

            final rawPath = achadoBackend.photoPath!;
            final bool isRemote = StoragePathHelper.isRemoteKeyOrUrl(rawPath);

            evidencias.add(
              EvidenciaMultimidia(
                uuid: evidenciaUuid,
                casoUuid: casoBackend.uuid,
                achadoUuid: achadoBackend.uuid,
                tipo: 'ACHADO',
                caminhoArquivoEncriptado: isRemote ? null : rawPath,
                chaveStorage: isRemote ? rawPath : null,
                urlStorage: StoragePathHelper.isHttpUrl(rawPath)
                    ? rawPath
                    : null,
                fotoSincronizada: true,
                removido: achadoBackend.removido,
                versao: achadoBackend.versao,
                criadoEm: achadoBackend.criadoEm.toUtc(),
              ),
            );
          }
        }
      }

      final bool casoRemovido =
          jsonCaso['removido'] == true || jsonCaso['removido'] == 1;

      result.add(
        ParsedSyncPayload(
          caso: casoBackend.copyWith(
            isDraftSynced: true,
            balisticas: todasBalisticas,
            removido: casoRemovido || casoBackend.removido,
          ),
          achados: achados,
          evidencias: evidencias,
          rawJson: jsonCaso,
        ),
      );
    } catch (e) {
      debugPrint('[Background Isolate] Erro no parseamento do caso: $e');
    }
  }

  return result;
}
