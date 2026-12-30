import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:uuid/uuid.dart';

import 'package:croqui_forense_mvp/data/models/caso_model.dart';
import 'package:croqui_forense_mvp/data/models/achado_model.dart';
import 'package:croqui_forense_mvp/data/models/dados_laudo_model.dart';
import 'package:croqui_forense_mvp/data/models/evidencia_multimidia_model.dart';
import 'package:croqui_forense_mvp/data/models/exame_solicitado_model.dart';
import 'package:croqui_forense_mvp/data/models/balistica_model.dart';
import 'package:croqui_forense_mvp/domain/services/laudo_parser_service.dart';
import 'package:croqui_forense_mvp/domain/services/achado_service.dart';
import 'package:croqui_forense_mvp/domain/services/case_service.dart';
import 'package:croqui_forense_mvp/presentation/providers/auth_provider.dart';
import 'package:croqui_forense_mvp/core/utils/image_helper.dart';
import 'package:croqui_forense_mvp/domain/services/pdf_report_engine.dart';
import 'package:croqui_forense_mvp/domain/services/active_case_lock_service.dart';
import 'package:croqui_forense_mvp/core/utils/globals.dart';
import 'package:croqui_forense_mvp/core/constants/diagram_constants.dart';
import 'package:croqui_forense_mvp/core/utils/uuid_helper.dart';
import 'package:croqui_forense_mvp/core/utils/protocol_formatter.dart';

import 'package:croqui_forense_mvp/data/models/exames/exame_solicitado_model.dart';

import 'package:croqui_forense_mvp/data/repositories/achado_repository.dart';
import 'package:croqui_forense_mvp/data/repositories/caso_repository.dart';
import 'package:croqui_forense_mvp/data/repositories/injury_type_repository.dart';
import 'package:croqui_forense_mvp/presentation/widgets/forms/injury_form_modal.dart';
import 'package:croqui_forense_mvp/core/constants/front_body_data.dart';
import 'package:croqui_forense_mvp/core/constants/back_body_data.dart';
import 'package:croqui_forense_mvp/core/constants/lateral_right_data.dart'
    as face_right;
import 'package:croqui_forense_mvp/core/constants/lateral_left_data.dart'
    as face_left;
import 'package:croqui_forense_mvp/core/constants/lateral_right_body_data.dart'
    as lat_right;
import 'package:croqui_forense_mvp/data/repositories/atn_repository.dart';
import 'package:croqui_forense_mvp/data/models/atn_model.dart';
import 'package:croqui_forense_mvp/core/constants/lateral_left_body_data.dart'
    as lat_left;
import 'package:croqui_forense_mvp/core/constants/trunk_right_data.dart'
    as trunk_right;
import 'package:croqui_forense_mvp/core/constants/trunk_left_data.dart'
    as trunk_left;
import 'package:croqui_forense_mvp/core/constants/perineal_data.dart'
    as perineal;
import 'package:croqui_forense_mvp/domain/services/case_lifecycle_service.dart';
import 'package:croqui_forense_mvp/presentation/pages/controllers/croqui_form_coordinator.dart';

export 'package:croqui_forense_mvp/presentation/pages/controllers/croqui_form_coordinator.dart'
    show CausaMorteControllers;

/// Gerenciador de estado principal da interface de necrópsia digital e croqui forense.
///
/// **Atenção: roda na UI thread.**
///
/// Coordena o fluxo completo do exame pericial:
/// - Mapeamento espacial de lesões ([Achado]s) sobre vistas anatômicas SVG e 2D.
/// - Vínculos de cadeia de custódia e projéteis balísticos ([BalisticaModel]).
/// - Gestão de exames complementares solicitados ([ExameSolicitadoModel]).
/// - Atribuição de técnicos/auxiliares de necrópsia ([AtnModel]).
/// - Delegação de formulários e auto-save para [CroquiFormCoordinator].
/// - Delegação de ciclo de vida e conclusões de laudo para [ICaseLifecycleService].
class CroquiController extends ChangeNotifier {
  final AchadoService _achadoService;
  final CaseService _caseService;
  final InjuryTypeRepository _injuryTypeRepository;
  final AchadoRepository _achadoRepository;
  final CasoRepository _casoRepository;
  final AtnRepository _atnRepository;
  final IActiveCaseLockService? _activeCaseLockService;
  final IPdfReportEngine _pdfEngine;
  final ICaseLifecycleService _lifecycleService;

  Caso casoAtual;
  List<Achado> achados = [];
  List<EvidenciaMultimidia> evidenciasGerais = [];
  List<ExameSolicitado> examesSolicitados = [];
  List<ExameSolicitadoModel> examesSolicitadosModel = [];
  List<AtnModel> atns = [];
  bool isLoading = false;
  bool _reloadPending = false;
  final bool _isExporting = false;
  bool get isExporting => _isExporting;

  bool _isProcessing = false;
  bool get isProcessing => _isProcessing;

  bool _isFetchingPic = false;
  bool get isFetchingPic => _isFetchingPic;

  String _lastSearchedPic = '';

  bool _isDisposed = false;

  final bool? _isReadOnlyInput;
  bool get isReadOnly =>
      (_isReadOnlyInput == true) ||
      casoAtual.status == StatusCaso.finalizado ||
      casoAtual.status == StatusCaso.sincronizado;

  late final CroquiFormCoordinator formCoordinator;

  TextEditingController get numeroLaudoCtrl => formCoordinator.numeroLaudoCtrl;
  TextEditingController get numeroRequisicaoCtrl =>
      formCoordinator.numeroRequisicaoCtrl;
  TextEditingController get boCtrl => formCoordinator.boCtrl;
  TextEditingController get picCtrl => formCoordinator.picCtrl;
  TextEditingController get reqOrigemCtrl => formCoordinator.reqOrigemCtrl;
  TextEditingController get delegaciaSolicitanteCtrl =>
      formCoordinator.delegaciaSolicitanteCtrl;
  TextEditingController get reqDestinoCtrl => formCoordinator.reqDestinoCtrl;
  TextEditingController get nomeVitimaCtrl => formCoordinator.nomeVitimaCtrl;

  TextEditingController get numeroDeclaracaoObitoCtrl =>
      formCoordinator.numeroDeclaracaoObitoCtrl;
  TextEditingController get dataObitoCtrl => formCoordinator.dataObitoCtrl;
  TextEditingController get horaObitoCtrl => formCoordinator.horaObitoCtrl;
  TextEditingController get tipoEstimativaHoraObitoCtrl =>
      formCoordinator.tipoEstimativaHoraObitoCtrl;
  TextEditingController get sexoBiologicoEstimadoCtrl =>
      formCoordinator.sexoBiologicoEstimadoCtrl;
  TextEditingController get corpoEstadoCtrl => formCoordinator.corpoEstadoCtrl;
  TextEditingController get corpoEstadoOutrosCtrl =>
      formCoordinator.corpoEstadoOutrosCtrl;

  TextEditingController get historicoCtrl =>
      formCoordinator.lacunas.historicoCtrl;
  TextEditingController get vestesCtrl => formCoordinator.vestesCtrl;
  TextEditingController get caracteristicasCtrl =>
      formCoordinator.lacunas.caracteristicasCtrl;

  /// Alterna o modo de edição do histórico entre modelo de lacunas e texto corrido, agendando auto-save.
  void setHistoricoModoLivre(bool livre) {
    formCoordinator.lacunas.setHistoricoModoLivre(livre);
    sincronizarDadosEmMemoria(null, false);
    notifyListeners();
    scheduleAutoSave();
  }

  /// Alterna o modo de edição das características entre modelo de lacunas e texto corrido, agendando auto-save.
  ///
  /// Delega a atualização de `casoAtual` (incluindo `versao` OCC e `atualizadoEm` UTC)
  /// exclusivamente para [sincronizarDadosEmMemoria].
  void setCaracteristicasModoLivre(bool livre) {
    formCoordinator.lacunas.setCaracteristicasModoLivre(livre);
    sincronizarDadosEmMemoria(null, false);
    notifyListeners();
    scheduleAutoSave();
  }

  TextEditingController get tanatoImediatoCtrl =>
      formCoordinator.tanatoImediatoCtrl;
  TextEditingController get tanatoConsecutivoCtrl =>
      formCoordinator.tanatoConsecutivoCtrl;
  TextEditingController get tanatoObservacaoCtrl =>
      formCoordinator.tanatoObservacaoCtrl;

  TextEditingController get discussaoCtrl => formCoordinator.discussaoCtrl;
  TextEditingController get conclusaoCtrl => formCoordinator.conclusaoCtrl;
  TextEditingController get quesito1Ctrl => formCoordinator.quesito1Ctrl;
  List<CausaMorteControllers> get causasMorteCtrls =>
      formCoordinator.causasMorteCtrls;
  TextEditingController get quesito3Ctrl => formCoordinator.quesito3Ctrl;
  TextEditingController get quesito4Ctrl => formCoordinator.quesito4Ctrl;

  void setCorpoEstado(String value) {
    formCoordinator.setCorpoEstado(value);
    notifyListeners();
  }

  CroquiController(
    this.casoAtual,
    this._achadoService,
    this._caseService,
    this._injuryTypeRepository,
    this._achadoRepository,
    this._casoRepository,
    this._atnRepository, {
    IActiveCaseLockService? activeCaseLockService,
    IPdfReportEngine? pdfEngine,
    ICaseLifecycleService? lifecycleService,
    bool? isReadOnly,
  }) : _activeCaseLockService = activeCaseLockService,
       _pdfEngine = pdfEngine ?? PdfReportEngine(),
       _lifecycleService =
           lifecycleService ??
           CaseLifecycleService(
             caseService: _caseService,
             pdfEngine: pdfEngine ?? PdfReportEngine(),
           ),
       _isReadOnlyInput = isReadOnly {
    formCoordinator = CroquiFormCoordinator(casoAtual);
    if (!this.isReadOnly) {
      _sincronizarEstadoInicialDerivado();
    }
    _activeCaseLockService?.acquireLock(casoAtual.uuid);
    scheduleMicrotask(() => _loadAchados());
  }

  /// Sincroniza na memória do [casoAtual] os textos iniciais derivados pelo [formCoordinator].
  ///
  /// Exceção intencional de OCC: executa apenas na abertura do caso em memória e não
  /// incrementa [Caso.versao] nem [Caso.atualizadoEm] para evitar falsos conflitos de
  /// sincronização antes de qualquer edição efetiva do perito.
  void _sincronizarEstadoInicialDerivado() {
    casoAtual = casoAtual.copyWith(
      sexoBiologicoEstimado:
          formCoordinator.sexoBiologicoEstimadoCtrl.text.trim().isNotEmpty
          ? formCoordinator.sexoBiologicoEstimadoCtrl.text.trim()
          : casoAtual.sexoBiologicoEstimado,
      dadosLaudo: casoAtual.dadosLaudo.copyWith(
        identificacao: casoAtual.dadosLaudo.identificacao.copyWith(
          historico: formCoordinator.lacunas.historicoCtrl.text,
          vestes: formCoordinator.vestesCtrl.text,
          sexo: formCoordinator.sexoBiologicoEstimadoCtrl.text.trim().isNotEmpty
              ? formCoordinator.sexoBiologicoEstimadoCtrl.text.trim()
              : casoAtual.dadosLaudo.identificacao.sexo,
        ),
        caracteristicas: casoAtual.dadosLaudo.caracteristicas.copyWith(
          identificacao: formCoordinator.lacunas.caracteristicasCtrl.text,
          tanatoImediato: formCoordinator.tanatoImediatoCtrl.text,
          tanatoConsecutivo: formCoordinator.tanatoConsecutivoCtrl.text,
          tanatoObservacao: formCoordinator.tanatoObservacaoCtrl.text,
        ),
      ),
    );
  }

  void adicionarCausaMorte() {
    formCoordinator.adicionarCausaMorte();
    notifyListeners();
  }

  void removerCausaMorte(int index) {
    formCoordinator.removerCausaMorte(index);
    notifyListeners();
    scheduleAutoSave();
  }

  /// Motor vetorial de PDF injetado no controller.
  IPdfReportEngine get pdfEngine => _pdfEngine;

  /// Repositório de persistência de casos periciais (compatibilidade retroativa).
  CasoRepository get casoRepository => _casoRepository;

  /// Serviço coordenador do ciclo de vida e conclusões do caso pericial.
  ICaseLifecycleService get lifecycleService => _lifecycleService;

  /// Valida se todos os quesitos obrigatórios foram respondidos no laudo.
  bool validarCamposObrigatorios() =>
      formCoordinator.validarCamposObrigatorios();

  /// Gera um UUID v4 determinístico baseado em UUID v5 com formato compatível com o backend.
  String _toDeterministicUuidV4(String namespace, String name) {
    final String uuidV5 = const Uuid().v5(namespace, name);
    return '${uuidV5.substring(0, 14)}4${uuidV5.substring(15, 19)}a${uuidV5.substring(20)}';
  }

  /// Carrega as coleções vinculadas ao caso do banco local SQLite (achados, evidências, exames e ATNs).
  ///
  /// **Atenção: roda na UI thread.**
  Future<void> _loadAchados() async {
    if (_isDisposed) return;
    if (isLoading) {
      _reloadPending = true;
      return;
    }
    isLoading = true;
    if (!_isDisposed) notifyListeners();
    try {
      do {
        _reloadPending = false;
        achados = await _achadoService.listarAchados(casoAtual.uuid);
        evidenciasGerais = await _caseService.getEvidenciasGerais(
          casoAtual.uuid,
        );
        final todasEvidencias = await _caseService.getEvidenciasPorCaso(
          casoAtual.uuid,
        );
        casoAtual = casoAtual.copyWith(evidenciasMultimidia: todasEvidencias);
        examesSolicitados = await _caseService.getExamesSolicitados(
          casoAtual.uuid,
        );
        examesSolicitadosModel = await _caseService.getExamesPorCaso(
          casoAtual.uuid,
        );
        final casoPersistido = await _caseService.buscarCasoPorUuid(
          casoAtual.uuid,
        );
        casoAtual = casoAtual.copyWith(
          exames: examesSolicitadosModel,
          balisticas: casoPersistido != null
              ? casoPersistido.balisticas
              : casoAtual.balisticas,
        );
        atns = await _atnRepository.getAtns();
      } while (_reloadPending && !_isDisposed);
    } finally {
      isLoading = false;
      if (!_isDisposed) notifyListeners();
    }
  }

  /// Atualiza a lista de identificadores dos Auxiliares Técnicos de Necrópsia ([atnsIdsSelecionados]).
  ///
  /// Dispara auto-save e atualização na raiz do [casoAtual].
  Future<void> atualizarAtnsResponsaveis(
    List<String> atnsIdsSelecionados,
  ) async {
    casoAtual = casoAtual.copyWith(
      atnsIds: atnsIdsSelecionados,
      atualizadoEm: DateTime.now(),
    );

    debugPrint(
      '[CroquiController] 🔄 ATNs Atualizados na RAIZ do Caso: atns_ids=${casoAtual.atnsIds}',
    );

    notifyListeners();
    scheduleAutoSave();
  }

  /// Incrementa a versão OCC do caso e persiste o rascunho no SQLite.
  Future<void> _bumpRootVersion() async {
    casoAtual = casoAtual.copyWith(
      versao: casoAtual.versao + 1,
      atualizadoEm: DateTime.now().toUtc(),
    );
    await _caseService.salvarRascunho(casoAtual);
    notifyListeners();
  }

  /// Persiste a lista estruturada de [ExameSolicitadoModel] no banco local e atualiza o estado em memória.
  ///
  /// **Atenção: roda na UI thread.**
  ///
  /// Incrementa a versão do caso matriz para garantir sincronização no backend.
  Future<void> salvarExamesModel(List<ExameSolicitadoModel> exames) async {
    debugPrint('--- CONTROLLER TEST (RECEBIMENTO) ---');
    for (var e in exames) {
      debugPrint(
        'Recebido Exame: ${e.tipoExame} | Detalhes nulo: ${e.detalhes == null}',
      );
      if (e.detalhes != null) debugPrint('  Detalhes: ${e.detalhes}');
    }

    examesSolicitadosModel = exames;
    await _caseService.salvarExames(casoAtual.uuid, exames);

    // A MÁGICA DE VERSÃO FICA AQUI:
    // Suja o caso matriz para o backend saber que o pacote de exames mudou
    casoAtual = casoAtual.copyWith(
      versao: casoAtual.versao + 1,
      atualizadoEm: DateTime.now().toUtc(),
      exames: List<ExameSolicitadoModel>.from(exames),
    );

    // CRÍTICO: Devemos salvar o rascunho do caso para persistir o exames_offline_backup no SQLite!
    await _caseService.salvarRascunho(casoAtual);

    debugPrint(
      '🔍 [AUDITORIA 1 - MEMORIA] Exames no Caso Atual: ${casoAtual.exames.length}',
    );
    debugPrint(
      '🔍 [AUDITORIA 1 - MEMORIA] Detalhes (toSyncMap): ${casoAtual.exames.map((e) => e.toSyncMap()).toList()}',
    );

    notifyListeners();
    scheduleAutoSave(); // Garante que o SQLite salve a versão nova antes do Sync
  }

  /// Adiciona uma nova cadeia balística ([BalisticaModel]) ao caso em memória e salva no banco.
  void adicionarBalistica(BalisticaModel balistica) {
    final novasBalisticas = List<BalisticaModel>.from(casoAtual.balisticas)
      ..add(balistica);
    casoAtual = casoAtual.copyWith(
      balisticas: novasBalisticas,
      versao: casoAtual.versao + 1,
      atualizadoEm: DateTime.now().toUtc(),
    );
    _caseService.salvarRascunho(casoAtual);
    notifyListeners();
  }

  /// Salva as solicitações de exames laboratoriais complementares em formato legível de lacres.
  Future<void> salvarExamesSolicitados({
    required String? anatomoLacre,
    required String? toxicologicoLacre,
    required String? geneticaLacre,
    required String? outrosLacre,
  }) async {
    await _caseService.salvarExamesSolicitados(
      casoUuid: casoAtual.uuid,
      anatomoLacre: anatomoLacre,
      toxicologicoLacre: toxicologicoLacre,
      geneticaLacre: geneticaLacre,
      outrosLacre: outrosLacre,
    );
    examesSolicitados = await _caseService.getExamesSolicitados(casoAtual.uuid);

    // Suja a raiz (OCC Bump)
    casoAtual = casoAtual.copyWith(
      versao: casoAtual.versao + 1,
      atualizadoEm: DateTime.now().toUtc(),
    );

    notifyListeners();
    scheduleAutoSave(); // Garante salvamento no SQLite local
  }

  /// Retorna a lista de [Achado]s registrados filtrados pela projeção ou vista anatômica ([view]).
  List<Achado> getMarkersForView(String view) {
    return achados
        .where((a) => (a.dadosPreenchidos['view'] ?? '') == view)
        .toList();
  }

  /// Adiciona uma nova lesão/achado espacial ao croqui corporal a partir das coordenadas normalizadas ([x], [y]).
  ///
  /// **Atenção: roda na UI thread.**
  ///
  /// Abre o modal interativo [InjuryFormModal], comprime eventuais fotos capturadas via [ImageHelper.compressImage],
  /// gera o vínculo balístico se houverem dados de PAF, persiste no banco via [AchadoService.salvarAchado]
  /// e incrementa a versão do caso.
  Future<void> addAchado(
    BuildContext context,
    String viewType,
    String partId,
    double x,
    double y,
  ) async {
    if (isReadOnly) {
      _snack("Caso finalizado. Edição bloqueada.");
      return;
    }
    if (_isProcessing) return;
    _isProcessing = true;
    notifyListeners();

    try {
      try {
        await _caseService.salvarRascunho(casoAtual);
      } catch (e) {
        debugPrint("Erro ao garantir salvamento do caso: $e");
        globalMessengerKey.currentState?.showSnackBar(
          const SnackBar(
            content: Text("Erro ao preparar o caso."),
            backgroundColor: Colors.red,
          ),
        );
        return;
      }

      final String realPartName = _resolveBodyPartName(viewType, partId);

      if (!context.mounted) return;

      final result = await showModalBottomSheet<Map<String, dynamic>>(
        context: context,
        isScrollControlled: true,
        builder: (context) => InjuryFormModal(
          bodyPartName: realPartName,
          injuryTypeRepository: _injuryTypeRepository,
          achadoRepository: _achadoRepository,
          casoUuid: casoAtual.uuid,
        ),
      );

      if (result == null) return;

      final String size = result['size']?.toString() ?? '';
      final String depth = result['depth']?.toString() ?? '';
      final String description = result['description']?.toString() ?? '';
      final String tipoLesaoNome =
          result['type']?.toString() ?? 'Não especificado';
      final String tipoLesaoId = result['typeId']?.toString() ?? 'outro';
      final bool isInterno = result['isInterno'] ?? false;
      final String? achadoRelacionadoUuid = result['achadoRelacionadoUuid']
          ?.toString();

      final String? tipoFerimento = result['tipoFerimento']?.toString();
      final String? tipoObjeto = result['tipoObjeto']?.toString();
      final String? comentarioAdicional = result['comentarioAdicional']
          ?.toString();

      final String? finalPhotoPath = await _comprimirFotoSeNecessario(
        result['photoPath']?.toString(),
      );

      final Map<String, dynamic> dadosExtras = {
        'view': viewType,
        'local_anatomico_id': partId,
        'local_anatomico_nome': realPartName,
        'type_label': tipoLesaoNome,
        'size': size,
        'depth': depth,
        'photo_path': finalPhotoPath,
        'is_interno': isInterno,
        if (result['dados_dinamicos_json'] is Map)
          'dados_dinamicos_json': result['dados_dinamicos_json'],
      };

      final String diagramaCasoUuid = _toDeterministicUuidV4(
        casoAtual.uuid,
        viewType,
      );

      final achadoFinal = Achado(
        uuid: const Uuid().v4(),
        casoUuid: casoAtual.uuid,
        diagramaCasoUuid: diagramaCasoUuid,
        diagramaNome: DiagramTemplates.templateIdParaView(viewType),
        tipoAchadoId: tipoLesaoId,
        achadoRelacionadoUuid: achadoRelacionadoUuid,
        numeroSequencial: achados.length + 1,
        posX: x,
        posY: y,
        isInterno: isInterno,
        dadosPreenchidos: dadosExtras,
        observacoesTexto: description,
        removido: false,
        versao: 1,
        criadoEm: DateTime.now(),
        tamanho: size,
        vistaAnatomica: viewType,
        localAnatomico: realPartName,
        tipoFerimento: tipoFerimento,
        tipoObjeto: tipoObjeto,
        numeroLacre: null,
        comentarioAdicional: comentarioAdicional,
      );

      List<BalisticaModel> novasBalisticas = List.from(casoAtual.balisticas);
      final bool temBalisticaReal =
          (tipoFerimento != null && tipoFerimento.trim().isNotEmpty) ||
          (tipoObjeto != null && tipoObjeto.trim().isNotEmpty) ||
          (comentarioAdicional != null &&
              comentarioAdicional.trim().isNotEmpty);

      if (temBalisticaReal) {
        final String balisticaId = deterministicUuidV5(
          achadoFinal.uuid,
          'balistica',
        );
        novasBalisticas.add(
          BalisticaModel(
            id: balisticaId,
            exameId: casoAtual.uuid,
            achadoUuid: achadoFinal.uuid,
            tipoFerimento: tipoFerimento,
            tipoObjeto: tipoObjeto,
            numeroLacre: null,
            comentarioAdicional: comentarioAdicional,
          ),
        );
      }

      casoAtual = casoAtual.copyWith(balisticas: novasBalisticas);

      try {
        await _achadoService.salvarAchado(achadoFinal);
        await _loadAchados();
        await _bumpRootVersion();

        globalMessengerKey.currentState?.hideCurrentSnackBar();
        globalMessengerKey.currentState?.showSnackBar(
          const SnackBar(content: Text("Achado adicionado!")),
        );
      } catch (e) {
        debugPrint("Erro real ao salvar achado: $e");
        globalMessengerKey.currentState?.hideCurrentSnackBar();
        globalMessengerKey.currentState?.showSnackBar(
          SnackBar(
            content: Text("Erro ao salvar: $e"),
            backgroundColor: Colors.red,
          ),
        );
      }
    } finally {
      _isProcessing = false;
      notifyListeners();
    }
  }

  /// Edita as propriedades clínicas e posicionais de um [Achado] existente.
  ///
  /// **Atenção: roda na UI thread.**
  ///
  /// Atualiza fotos com recompressão se alteradas, ajusta vínculos balísticos e persiste no SQLite.
  Future<void> editAchado(BuildContext context, Achado achado) async {
    if (isReadOnly) return;
    if (_isProcessing) return;
    _isProcessing = true;
    notifyListeners();

    try {
      final dados = achado.dadosPreenchidos;
      final String localNome =
          dados['local_anatomico_nome'] ??
          _resolveBodyPartName(
            dados['view'],
            dados['local_anatomico_id'] ?? '',
          );

      final result = await showModalBottomSheet<Map<String, dynamic>>(
        context: context,
        isScrollControlled: true,
        builder: (context) => InjuryFormModal(
          bodyPartName: localNome,
          injuryTypeRepository: _injuryTypeRepository,
          achadoRepository: _achadoRepository,
          casoUuid: casoAtual.uuid,
          achadoToEdit: achado,
        ),
      );

      if (result == null) return;

      final String size = result['size']?.toString() ?? '';
      final String depth = result['depth']?.toString() ?? '';
      final String description = result['description']?.toString() ?? '';
      final String tipoLesaoNome = result['type']?.toString() ?? achado.type;
      final String tipoLesaoId =
          result['typeId']?.toString() ?? achado.tipoAchadoId;
      final bool isInterno = result['isInterno'] ?? achado.isInterno;
      final String? achadoRelacionadoUuid = result['achadoRelacionadoUuid']
          ?.toString();

      final String? tipoFerimento = result['tipoFerimento']?.toString();
      final String? tipoObjeto = result['tipoObjeto']?.toString();
      final String? comentarioAdicional = result['comentarioAdicional']
          ?.toString();

      final String? rawPhotoPath = result['photoPath']?.toString();
      final String? oldPhotoPath = achado.dadosPreenchidos['photo_path']
          ?.toString();
      final String? finalPhotoPath =
          (rawPhotoPath != null && rawPhotoPath != oldPhotoPath)
          ? await _comprimirFotoSeNecessario(rawPhotoPath)
          : rawPhotoPath;

      if (!context.mounted) return;

      final Map<String, dynamic> novosDados = Map<String, dynamic>.from(
        achado.dadosPreenchidos,
      );
      novosDados['type_label'] = tipoLesaoNome;
      novosDados['size'] = size;
      novosDados['depth'] = depth;
      novosDados['photo_path'] = finalPhotoPath;
      if (result['photoRemoved'] == true && finalPhotoPath == null) {
        novosDados['_photo_removed'] = true;
      } else {
        novosDados.remove('_photo_removed');
      }
      novosDados['is_interno'] = isInterno;
      if (result['dados_dinamicos_json'] is Map) {
        novosDados['dados_dinamicos_json'] = result['dados_dinamicos_json'];
      }

      // Constrói diretamente em vez de copyWith para permitir limpar (null)
      // campos opcionais como tipoFerimento, tipoObjeto, comentarioAdicional e achadoRelacionadoUuid.
      final achadoAtualizado = Achado(
        uuid: achado.uuid,
        casoUuid: achado.casoUuid,
        diagramaCasoUuid: achado.diagramaCasoUuid,
        diagramaNome: achado.diagramaNome,
        tipoAchadoId: tipoLesaoId,
        achadoRelacionadoUuid: achadoRelacionadoUuid,
        numeroSequencial: achado.numeroSequencial,
        posX: achado.posX,
        posY: achado.posY,
        isInterno: isInterno,
        dadosPreenchidos: novosDados,
        observacoesTexto: description,
        removido: achado.removido,
        versao: achado.versao + 1,
        criadoEm: achado.criadoEm,
        atualizadoEm: DateTime.now(),
        deviceId: achado.deviceId,
        tamanho: size,
        vistaAnatomica: achado.vistaAnatomica,
        localAnatomico: localNome,
        tipoFerimento: tipoFerimento,
        numeroLacre: null,
        tipoObjeto: tipoObjeto,
        comentarioAdicional: comentarioAdicional,
      );

      List<BalisticaModel> novasBalisticas = List.from(casoAtual.balisticas);
      final String balisticaId = deterministicUuidV5(
        achadoAtualizado.uuid,
        'balistica',
      );
      final achadoUuidLower = achadoAtualizado.uuid.trim().toLowerCase();
      final balisticaIdLower = balisticaId.toLowerCase();

      BalisticaModel? balisticaExistente;
      for (final b in novasBalisticas) {
        if (b.id.trim().toLowerCase() == balisticaIdLower ||
            (b.achadoUuid != null &&
                b.achadoUuid!.trim().toLowerCase() == achadoUuidLower)) {
          balisticaExistente = b;
          break;
        }
      }

      novasBalisticas.removeWhere(
        (b) =>
            b.id.trim().toLowerCase() == balisticaIdLower ||
            (b.achadoUuid != null &&
                b.achadoUuid!.trim().toLowerCase() == achadoUuidLower),
      );

      final bool temBalisticaReal =
          (tipoFerimento != null && tipoFerimento.trim().isNotEmpty) ||
          (tipoObjeto != null && tipoObjeto.trim().isNotEmpty) ||
          (comentarioAdicional != null &&
              comentarioAdicional.trim().isNotEmpty);

      if (temBalisticaReal) {
        if (balisticaExistente != null) {
          novasBalisticas.add(
            balisticaExistente.copyWith(
              achadoUuid: achadoAtualizado.uuid,
              tipoFerimento: tipoFerimento,
              tipoObjeto: tipoObjeto,
              comentarioAdicional: comentarioAdicional,
            ),
          );
        } else {
          novasBalisticas.add(
            BalisticaModel(
              id: balisticaId,
              exameId: casoAtual.uuid,
              achadoUuid: achadoAtualizado.uuid,
              tipoFerimento: tipoFerimento,
              tipoObjeto: tipoObjeto,
              numeroLacre: achado.numeroLacre,
              comentarioAdicional: comentarioAdicional,
            ),
          );
        }
      }

      casoAtual = casoAtual.copyWith(balisticas: novasBalisticas);

      try {
        await _achadoService.atualizarAchado(achadoAtualizado);
        await _bumpRootVersion();
        await _loadAchados();
        _snack("Achado atualizado!");
      } catch (e) {
        _snack("Erro ao atualizar: $e", color: Colors.red);
      }
    } finally {
      _isProcessing = false;
      notifyListeners();
    }
  }

  /// Remove o registro de um [Achado] e suas evidências balísticas correspondentes.
  ///
  /// **Atenção: roda na UI thread.**
  Future<void> deleteAchado(BuildContext context, String uuid) async {
    if (isReadOnly) return;

    List<BalisticaModel> novasBalisticas = List.from(casoAtual.balisticas);
    final balisticaIdLower = deterministicUuidV5(
      uuid,
      'balistica',
    ).toLowerCase();
    final legacyBalisticaIdLower = deterministicUuidV4(
      uuid,
      'balistica',
    ).toLowerCase();
    final achadoUuidLower = uuid.trim().toLowerCase();
    novasBalisticas.removeWhere((b) {
      final bId = b.id.trim().toLowerCase();
      final bAchado = b.achadoUuid?.trim().toLowerCase();
      return bId == balisticaIdLower ||
          bId == legacyBalisticaIdLower ||
          bAchado == achadoUuidLower;
    });

    casoAtual = casoAtual.copyWith(balisticas: novasBalisticas);

    try {
      await _achadoService.removerAchado(uuid);
      await _bumpRootVersion();
      await _loadAchados();
      _snack("Achado removido.");
    } catch (e) {
      _snack("Erro ao deletar", color: Colors.red);
    }
  }

  /// Remove a solicitação de vestígio balístico vinculada a um achado (ex: após recusa pelo ATN),
  /// preservando a lesão anatômica no croqui.
  Future<void> removerSolicitacaoBalistica(
    BuildContext context,
    Achado achado,
  ) async {
    if (isReadOnly) return;

    final balisticaIdLower = deterministicUuidV5(
      achado.uuid,
      'balistica',
    ).toLowerCase();
    final legacyBalisticaIdLower = deterministicUuidV4(
      achado.uuid,
      'balistica',
    ).toLowerCase();
    final achadoUuidLower = achado.uuid.trim().toLowerCase();
    List<BalisticaModel> novasBalisticas = List.from(casoAtual.balisticas);
    novasBalisticas.removeWhere((b) {
      final bId = b.id.trim().toLowerCase();
      final bAchado = b.achadoUuid?.trim().toLowerCase();
      return bId == balisticaIdLower ||
          bId == legacyBalisticaIdLower ||
          bAchado == achadoUuidLower;
    });
    casoAtual = casoAtual.copyWith(balisticas: novasBalisticas);

    final achadoAtualizado = Achado(
      uuid: achado.uuid,
      casoUuid: achado.casoUuid,
      diagramaCasoUuid: achado.diagramaCasoUuid,
      diagramaNome: achado.diagramaNome,
      tipoAchadoId: achado.tipoAchadoId,
      numeroSequencial: achado.numeroSequencial,
      posX: achado.posX,
      posY: achado.posY,
      isInterno: achado.isInterno,
      achadoRelacionadoUuid: achado.achadoRelacionadoUuid,
      dadosPreenchidos: achado.dadosPreenchidos,
      observacoesTexto: achado.observacoesTexto,
      removido: achado.removido,
      versao: achado.versao + 1,
      criadoEm: achado.criadoEm,
      atualizadoEm: DateTime.now(),
      deviceId: achado.deviceId,
      tamanho: achado.tamanho,
      vistaAnatomica: achado.vistaAnatomica,
      localAnatomico: achado.localAnatomico,
      tipoFerimento: null,
      numeroLacre: null,
      tipoObjeto: null,
      comentarioAdicional: null,
    );

    try {
      await _achadoService.atualizarAchado(achadoAtualizado);
      await _bumpRootVersion();
      await _loadAchados();
      _snack("Solicitação de balística removida com sucesso.");
    } catch (e) {
      _snack("Erro ao remover balística: $e", color: Colors.red);
    }
  }

  /// Atualiza o objeto [DadosLaudoModel] em memória e agenda a persistência via auto-save.
  void atualizarDadosLaudoMemoria(DadosLaudoModel novosDados) {
    casoAtual = casoAtual.copyWith(
      dadosLaudo: novosDados,
      atualizadoEm: DateTime.now(),
    );
    notifyListeners();
    scheduleAutoSave();
  }

  /// Conduz o fluxo pericial de finalização direta ou transição para laudo pendente.
  ///
  /// **Atenção: roda na UI thread.**
  ///
  /// Valida os quesitos forenses obrigatórios, bloqueia conclusão definitiva se houverem
  /// exames laboratoriais pendentes de resultado e dispara os diálogos de confirmação.
  Future<void> finalizarCasoDireto(BuildContext context) async {
    if (_isProcessing) return;
    _isProcessing = true;
    notifyListeners();

    try {
      final auth = Provider.of<AuthProvider>(context, listen: false);

      // 1. Sincronizar dados em memória (rascunho)
      sincronizarDadosEmMemoria(auth);

      // 2. Validação obrigatória
      if (!validarCamposObrigatorios()) {
        globalMessengerKey.currentState?.showSnackBar(
          const SnackBar(
            content: Text(
              "Por favor, responda todos os quesitos obrigatórios.",
            ),
            backgroundColor: Colors.orange,
          ),
        );

        try {
          DefaultTabController.of(context).animateTo(6);
        } catch (_) {}
        _isProcessing = false;
        notifyListeners();
        return;
      }

      final statusAtual = casoAtual.status;

      // Cenário A: Se o status for EM_ANDAMENTO/RASCUNHO, exibe o Modal 1 ("Finalizar Exame Físico?")
      if (statusAtual == StatusCaso.emAndamento ||
          statusAtual == StatusCaso.rascunho) {
        final confirmExame = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text("Finalizar Exame Físico?"),
            content: const Text(
              "A etapa de exame corporal será concluída. Você poderá optar por concluir o laudo agora ou manter pendente para finalizar o texto depois.",
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text("Voltar"),
              ),
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.indigo,
                  foregroundColor: Colors.white,
                ),
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text("Sim, prosseguir"),
              ),
            ],
          ),
        );

        if (confirmExame != true) return;
      }

      // Cenário B: Se for LAUDO_PENDENTE, pula o Modal 1 e vai DIRETAMENTE ao Modal 2
      if (!context.mounted) return;
      final opcaoSelecionada = await showDialog<String>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => AlertDialog(
          title: const Text("Conclusão do Laudo"),
          content: const Text(
            "Deseja concluir o laudo pericial definitivamente agora (com geração automática do PDF e assinatura) ou deixar pendente?",
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, "PENDENTE"),
              child: const Text("Deixar Pendente"),
            ),
            ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.green,
                foregroundColor: Colors.white,
              ),
              icon: const Icon(Icons.check_circle),
              label: const Text("Concluir Laudo Agora"),
              onPressed: () => Navigator.pop(ctx, "CONCLUIR"),
            ),
          ],
        ),
      );

      if (opcaoSelecionada == null) return;

      if (opcaoSelecionada == "PENDENTE") {
        if (!context.mounted) return;
        await _processarDeixarPendente(context);
      } else if (opcaoSelecionada == "CONCLUIR") {
        /// Trava Processual: Exames Complementares e Balística Pendentes de Confirmação ATN
        /// Bloqueio apenas se o perito tentar FINALIZAR o laudo.
        /// A transição para LAUDO_PENDENTE é livre.
        final bool temExamePendente = casoAtual.temPendenciasAtn(
          examesModel: examesSolicitadosModel,
          examesLegados: examesSolicitados,
        );
        if (temExamePendente) {
          debugPrint(
            '[CroquiController] Abortando finalização: exames complementares pendentes detectados.',
          );
          globalMessengerKey.currentState?.showSnackBar(
            const SnackBar(
              content: Text(
                "O laudo não pode ser finalizado com exames complementares pendentes.",
              ),
              backgroundColor: Colors.red,
            ),
          );
          return;
        }

        if (!context.mounted) return;
        await _processarConcluirLaudoAgora(context);
      }
    } finally {
      _isProcessing = false;
      notifyListeners();
    }
  }

  /// Processa a transição de estado para [StatusCaso.laudoPendente], disparando push em background.
  Future<void> _processarDeixarPendente(BuildContext context) async {
    try {
      final casoAtualizado = await _lifecycleService.markPending(casoAtual);
      casoAtual = casoAtualizado;
      notifyListeners();

      _snack(
        "Exame finalizado. Laudo mantido em andamento.",
        color: Colors.orange[800],
      );
    } catch (e) {
      _snack("Erro ao salvar status pendente: $e", color: Colors.red);
    }
  }

  /// Executa a geração oficial do documento pericial em PDF e transiciona o status para [StatusCaso.finalizado].
  ///
  /// **Atenção: roda na UI thread.**
  ///
  /// Delega a compilação do documento, assinatura e agendamento de sincronização para [ICaseLifecycleService].
  Future<void> _processarConcluirLaudoAgora(BuildContext context) async {
    // 1. Exibe indicador de carregamento bloqueante
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => const PopScope(
        canPop: false,
        child: AlertDialog(
          content: Row(
            children: [
              CircularProgressIndicator(),
              SizedBox(width: 20),
              Expanded(child: Text("Gerando laudo PDF e finalizando caso...")),
            ],
          ),
        ),
      ),
    );

    try {
      final auth = Provider.of<AuthProvider>(context, listen: false);
      final usuarioLogado = auth.usuario;

      if (usuarioLogado == null) {
        throw Exception("Usuário não autenticado.");
      }

      final casoFinalizado = await _lifecycleService.concludeCase(
        caso: casoAtual,
        perito: usuarioLogado,
        achados: achados,
        examesModel: examesSolicitadosModel,
        exames: examesSolicitados,
        evidenciasGerais: evidenciasGerais,
      );

      casoAtual = casoFinalizado;
      notifyListeners();

      if (context.mounted) {
        Navigator.pop(context);
        _snack(
          "Laudo concluído com sucesso e PDF gerado!",
          color: Colors.green,
        );
        Navigator.pop(context);
      }
    } catch (e) {
      debugPrint("Erro ao concluir laudo programaticamente: $e");
      if (context.mounted) {
        Navigator.pop(context);
      }
      _snack("Erro ao concluir laudo: ${e.toString()}", color: Colors.red);
    }
  }

  /// Reabre um laudo pericial finalizado para edição corretiva autorizada.
  Future<void> reabrirCaso(BuildContext context) async {
    try {
      final casoAtualizado = await _lifecycleService.reopenCase(casoAtual.uuid);
      casoAtual = casoAtualizado;
      await _loadAchados();
      notifyListeners();
      _snack("Edição habilitada.");
    } catch (e) {
      globalMessengerKey.currentState?.hideCurrentSnackBar();
      globalMessengerKey.currentState?.showSnackBar(
        SnackBar(
          content: Text("Erro ao reabrir: $e"),
          backgroundColor: Colors.red,
        ),
      );
    }
  }

  /// Gera e compartilha via Share Intent o arquivo PDF do laudo pericial atual.
  ///
  /// **Atenção: roda na UI thread.**
  Future<void> exportarCaso(BuildContext context) async {
    if (_isProcessing) return;
    _isProcessing = true;
    notifyListeners();

    final auth = Provider.of<AuthProvider>(context, listen: false);
    final usuarioLogado = auth.usuario;

    if (usuarioLogado == null) {
      globalMessengerKey.currentState?.showSnackBar(
        const SnackBar(
          content: Text("Usuário não autenticado."),
          backgroundColor: Colors.red,
        ),
      );
      _isProcessing = false;
      notifyListeners();
      return;
    }

    _snack("Gerando laudo PDF oficial...");

    try {
      if (!isReadOnly) {
        await _caseService.salvarRascunho(casoAtual);
      }

      final injuryTypes = await _injuryTypeRepository.getAllTypes();
      final Map<String, dynamic> schemas = {
        for (var t in injuryTypes) t.id: t.schemaFormulario,
      };

      await _lifecycleService.shareTemporaryReport(
        caso: casoAtual,
        perito: usuarioLogado,
        achados: achados,
        examesModel: examesSolicitadosModel,
        exames: examesSolicitados,
        evidenciasGerais: evidenciasGerais,
        schemas: schemas,
      );
    } catch (e) {
      debugPrint("Erro na exportação do PDF: $e");
      globalMessengerKey.currentState?.hideCurrentSnackBar();
      globalMessengerKey.currentState?.showSnackBar(
        SnackBar(
          content: Text("Erro ao gerar PDF: ${e.toString()}"),
          backgroundColor: Colors.red,
        ),
      );
    } finally {
      _isProcessing = false;
      notifyListeners();
    }
  }

  /// Faz o download do laudo compilado em Word (.docx) pelo backend e abre o compartilhamento nativo.
  Future<void> exportarCasoDocx(BuildContext context) async {
    if (_isProcessing) return;
    _isProcessing = true;
    notifyListeners();

    final auth = Provider.of<AuthProvider>(context, listen: false);
    final usuarioLogado = auth.usuario;

    if (usuarioLogado == null) {
      globalMessengerKey.currentState?.showSnackBar(
        const SnackBar(
          content: Text("Usuário não autenticado."),
          backgroundColor: Colors.red,
        ),
      );
      _isProcessing = false;
      notifyListeners();
      return;
    }

    _snack("Solicitando laudo em Word (.docx) ao servidor...");

    try {
      if (!isReadOnly) {
        await _caseService.salvarRascunho(casoAtual);
      }

      await _lifecycleService.shareDocxReport(caso: casoAtual);
    } catch (e) {
      debugPrint("Erro na exportação do DOCX: $e");
      globalMessengerKey.currentState?.hideCurrentSnackBar();
      globalMessengerKey.currentState?.showSnackBar(
        SnackBar(
          content: Text("Erro ao gerar Word: ${e.toString()}"),
          backgroundColor: Colors.red,
        ),
      );
    } finally {
      _isProcessing = false;
      notifyListeners();
    }
  }

  /// Retorna o sexo biológico inferido do examinado ('Feminino', 'Masculino' ou 'Indeterminado').
  String get sexoDoExaminado {
    final sEstimado = casoAtual.sexoBiologicoEstimado?.trim().toLowerCase();
    if (sEstimado != null && sEstimado.isNotEmpty) {
      if (sEstimado.startsWith('f')) return 'Feminino';
      if (sEstimado.startsWith('m')) return 'Masculino';
      if (sEstimado.startsWith('i')) return 'Indeterminado';
    }
    final s = casoAtual.dadosLaudo.identificacao.sexo.trim().toLowerCase();
    if (s.isNotEmpty) {
      return s.startsWith('f') ? 'Feminino' : 'Masculino';
    }
    final caracteristicas = casoAtual.dadosLaudo.caracteristicas.identificacao
        .toLowerCase();
    if (caracteristicas.contains('feminino') ||
        caracteristicas.contains('mulher')) {
      return 'Feminino';
    }
    if (caracteristicas.contains('masculino') ||
        caracteristicas.contains('homem')) {
      return 'Masculino';
    }
    return 'Indeterminado';
  }

  /// Atualiza o sexo biológico do examinado e ajusta automaticamente o texto padrão da qualificação tanatológica.
  Future<void> alterarSexoExaminado(
    BuildContext context,
    String novoSexo,
  ) async {
    sexoBiologicoEstimadoCtrl.text = novoSexo;
    casoAtual = casoAtual.copyWith(sexoBiologicoEstimado: novoSexo);

    IdentificacaoModel novaId = casoAtual.dadosLaudo.identificacao.copyWith(
      sexo: novoSexo,
    );
    CaracteristicasModel novaCarac = casoAtual.dadosLaudo.caracteristicas;

    if (!formCoordinator.lacunas.caracteristicasModoLivre) {
      formCoordinator.lacunas.atualizarFraseCaracteristicas();
      novaCarac = novaCarac.copyWith(identificacao: caracteristicasCtrl.text);
    } else {
      final String caracteristicas =
          LaudoParserService.atualizarSexoEmTextoLivre(
            novaCarac.identificacao,
            novoSexo,
          );
      novaCarac = novaCarac.copyWith(identificacao: caracteristicas);
      caracteristicasCtrl.text = caracteristicas;
    }

    final novosDados = casoAtual.dadosLaudo.copyWith(
      identificacao: novaId,
      caracteristicas: novaCarac,
    );
    atualizarDadosLaudoMemoria(novosDados);
  }

  /// Resolve o nome anatômico da região do corpo a partir da vista e do identificador do polígono.
  String _resolveBodyPartName(String view, String partId) {
    if ((view == 'frente' || view == 'front') &&
        kIdToDefinitionFrontMap.containsKey(partId)) {
      return kIdToDefinitionFrontMap[partId]!.name;
    }
    if ((view == 'costas' || view == 'back') &&
        kIdToDefinitionBackMap.containsKey(partId)) {
      return kIdToDefinitionBackMap[partId]!.name;
    }
    if (view == 'lateral_dir' &&
        lat_right.kIdToDefinitionLateralRightMap.containsKey(partId)) {
      return lat_right.kIdToDefinitionLateralRightMap[partId]!.name;
    }
    if (view == 'lateral_esq' &&
        lat_left.kIdToDefinitionLateralLeftMap.containsKey(partId)) {
      return lat_left.kIdToDefinitionLateralLeftMap[partId]!.name;
    }
    if (view == 'trunk_dir' &&
        trunk_right.kIdToDefinitionTrunkRightMap.containsKey(partId)) {
      return trunk_right.kIdToDefinitionTrunkRightMap[partId]!.name;
    }
    if (view == 'trunk_esq' &&
        trunk_left.kIdToDefinitionTrunkLeftMap.containsKey(partId)) {
      return trunk_left.kIdToDefinitionTrunkLeftMap[partId]!.name;
    }
    if (view == 'perineal' &&
        perineal.kIdToDefinitionPerinealMap.containsKey(partId)) {
      return perineal.kIdToDefinitionPerinealMap[partId]!.name;
    }
    if (view == 'face_dir' &&
        face_right.kIdToDefinitionLateralRightMap.containsKey(partId)) {
      return face_right.kIdToDefinitionLateralRightMap[partId]!.name;
    }
    if (view == 'face_esq' &&
        face_left.kIdToDefinitionLateralLeftMap.containsKey(partId)) {
      return face_left.kIdToDefinitionLateralLeftMap[partId]!.name;
    }
    return partId.replaceAll('_', ' ').toUpperCase();
  }

  /// Comprime um arquivo de imagem local apenas se ele ainda não tiver sido processado para `/evidencias/`.
  Future<String?> _comprimirFotoSeNecessario(String? photoPath) async {
    if (photoPath == null ||
        photoPath.isEmpty ||
        photoPath.startsWith('http://') ||
        photoPath.startsWith('https://') ||
        photoPath.replaceAll('\\', '/').contains('/evidencias/')) {
      return photoPath;
    }
    final String existingUuid = extractValidUuidOrGenerate(photoPath);
    final File compressedFile = await ImageHelper.compressImage(
      File(photoPath),
      existingUuid,
    );
    return compressedFile.path;
  }

  /// Adiciona uma fotografia geral de necropsia ([EvidenciaMultimidia]) ao caso.
  Future<void> adicionarFotoGeral(String path) async {
    final ev = EvidenciaMultimidia.novo(
      casoUuid: casoAtual.uuid,
      tipo: 'GERAL',
      caminhoArquivoEncriptado: path,
    );
    await _caseService.salvarEvidenciaGeral(ev);
    await _loadAchados();
    await _bumpRootVersion();
  }

  /// Remove uma fotografia geral de necropsia pelo seu identificador [uuid].
  Future<void> removerFotoGeral(String uuid) async {
    await _caseService.removerEvidenciaGeral(uuid);
    await _loadAchados();
    await _bumpRootVersion();
  }

  /// Atualiza os campos textuais, burocráticos e clínicos do laudo e agenda o salvamento automático.
  ///
  /// **Atenção: roda na UI thread.**
  ///
  /// Incrementa a propriedade [Caso.versao] e atualiza [Caso.atualizadoEm] em UTC para o motor OCC.
  void salvarDadosGerais({
    String numeroBo = '',
    String numeroPic = '',
    String numeroRequisicao = '',
    String? numeroLaudoExterno,
    String nomeVitima = '',
    String destino = '',
    String requisitante = '',
    String? delegaciaSolicitante,
    required DadosLaudoModel novosDadosLaudo,
    String? numeroDeclaracaoObito,
    String? dataObito,
    String? horaObito,
    String? tipoEstimativaHoraObito,
    String? sexoBiologicoEstimado,
    String? corpoEstado,
    String? corpoEstadoOutros,
    String? dataNecropsia,
    String? horaNecropsia,
    dynamic causaMorte,
    bool notify = true,
  }) {
    casoAtual = casoAtual.copyWith(
      numeroBo: numeroBo,
      numeroPic: numeroPic,
      numeroRequisicao: numeroRequisicao,
      numeroLaudoExterno: numeroLaudoExterno ?? casoAtual.numeroLaudoExterno,
      isDraftSynced: false,
      nomeVitima: nomeVitima,
      destino: destino,
      requisitante: requisitante,
      delegaciaSolicitante: delegaciaSolicitante,
      dadosLaudo: novosDadosLaudo,
      numeroDeclaracaoObito: numeroDeclaracaoObito,
      dataObito: dataObito,
      horaObito: horaObito,
      tipoEstimativaHoraObito: tipoEstimativaHoraObito,
      sexoBiologicoEstimado: sexoBiologicoEstimado,
      corpoEstado: corpoEstado,
      corpoEstadoOutros: corpoEstadoOutros,
      dataNecropsia: dataNecropsia,
      horaNecropsia: horaNecropsia,
      causaMorte: causaMorte,

      /// Atualiza os metadados clínicos do laudo e prepara para o AutoSave.
      /// O incremento da propriedade [versao] e a padronização via [toUtc]
      /// são requisitos inegociáveis da arquitetura Offline-First para
      /// garantir integridade no motor de concorrência (OCC) do repositório.
      atualizadoEm: DateTime.now().toUtc(),
      versao: casoAtual.versao + 1,
    );

    debugPrint(
      '[CroquiController] 📦 atualizarCasoCamposEJson - atns_ids na RAIZ: ${casoAtual.atnsIds}',
    );

    if (notify) {
      notifyListeners();
      scheduleAutoSave();
    }
  }

  /// Salva a descrição pericial ou anotação associada a uma foto geral do cadáver.
  Future<void> salvarDescricaoFotoGeral(String uuid, String descricao) async {
    final index = evidenciasGerais.indexWhere((e) => e.uuid == uuid);
    if (index != -1) {
      final atual = evidenciasGerais[index];
      final evAtualizada = atual.copyWith(
        descricao: descricao,
        versao: atual.versao + 1,
        atualizadoEm: DateTime.now().toUtc(),
      );
      await _caseService.salvarEvidenciaGeral(evAtualizada);
      await _loadAchados();
      await _bumpRootVersion();
    }
  }

  Timer? _autoSaveTimer;
  Timer? _quickNotesDebounceTimer;

  /// Atualiza as anotações rápidas do perito (Face 2) e agenda o salvamento
  /// local no SQLite com debounce de 1500ms sem bloquear a UI.
  void atualizarAnotacoesRapidas(String texto) {
    if (isReadOnly || _isDisposed) return;

    casoAtual = casoAtual.copyWith(quickNotes: texto);

    _quickNotesDebounceTimer?.cancel();
    _quickNotesDebounceTimer = Timer(const Duration(milliseconds: 1500), () {
      if (!_isDisposed && !isReadOnly) {
        _casoRepository.updateCase(casoAtual).catchError((e) {
          debugPrint(
            '[CroquiController] ⚠️ Erro ao salvar anotações rápidas no SQLite: $e',
          );
        });
      }
    });
  }

  /// Agenda o salvamento automático com debounce de 1000ms para evitar I/O excessivo durante digitação contínua.
  void scheduleAutoSave() {
    if (isReadOnly || _isDisposed) return;
    _autoSaveTimer?.cancel();
    _autoSaveTimer = Timer(const Duration(milliseconds: 1000), () {
      if (!_isDisposed && !isReadOnly) {
        salvarRascunhoImediato();
      }
    });
  }

  /// Despacha imediatamente a persistência do estado atual do caso no banco SQLite local.
  Future<void> salvarRascunhoImediato() async {
    if (isReadOnly) return;
    try {
      sincronizarDadosEmMemoria(null, false);
      // Fire-and-forget: não usamos await para não travar quem chama,
      // mas garantimos que a gravação será despachada.
      _caseService.salvarRascunho(casoAtual).catchError((e) {
        debugPrint(
          '[CroquiController] ⚠️ Erro no auto-save fire-and-forget: $e',
        );
      });
    } catch (e) {
      debugPrint(
        '[CroquiController] ⚠️ Erro ao preparar dados para auto-save: $e',
      );
    }
  }

  /// Cancela qualquer timer de auto-save pendente e executa a persistência síncrona/imediata no SQLite.
  Future<void> flushAutoSave() async {
    _autoSaveTimer?.cancel();
    _quickNotesDebounceTimer?.cancel();
    // Agora o flushAutoSave apenas garante a sincronização e o salvamento síncrono.
    if (!isReadOnly) {
      try {
        sincronizarDadosEmMemoria(null, false);
        await _caseService.salvarRascunho(casoAtual);
        debugPrint(
          '[CroquiController] 💾 Flush imediato de rascunho gravado no SQLite.',
        );
      } catch (e) {
        debugPrint(
          '[CroquiController] ⚠️ Erro ao forçar flush de rascunho: $e',
        );
      }
    }
  }

  @override
  void dispose() {
    _isDisposed = true;
    _autoSaveTimer?.cancel();
    _quickNotesDebounceTimer?.cancel();
    _activeCaseLockService?.releaseLock(casoAtual.uuid);

    // Sincroniza os controllers de texto com o casoAtual ANTES de liberar
    // os recursos e sem chamar notifyListeners (pois estamos no dispose).
    if (!isReadOnly) {
      sincronizarDadosEmMemoria(null, false);
    }

    // Copia o estado necessário ANTES de liberar os controllers
    // para evitar use-after-free na escrita assíncrona pós-dispose.
    final casoParaFlush = casoAtual;
    final deveFlush =
        !isReadOnly; // Sempre garante que o último estado da memória vai pro banco

    // Libera todos os recursos síncronos imediatamente
    formCoordinator.dispose();

    super.dispose();

    // Dispara o flush DEPOIS do super.dispose() operando apenas
    // sobre a cópia local — nunca sobre membros já liberados.
    if (deveFlush) {
      _caseService
          .salvarRascunho(casoParaFlush)
          .catchError(
            (e) => debugPrint(
              '[CroquiController] ⚠️ Erro no flush pós-dispose: $e',
            ),
          );
    }
  }

  /// Consolida o texto digitado em todos os controladores de formulário na estrutura [DadosLaudoModel] do caso.
  ///
  /// **Atenção: roda na UI thread.**
  void sincronizarDadosEmMemoria([
    AuthProvider? authProvider,
    bool notify = true,
  ]) {
    if (isReadOnly) return;

    casoAtual = formCoordinator.extrairCasoAtualizado(
      casoBase: casoAtual,
      atns: atns,
      authProvider: authProvider,
    );

    if (notify) {
      notifyListeners();
      scheduleAutoSave();
    }
  }

  /// Busca dados burocráticos associados ao número do PIC no serviço remoto.
  ///
  /// Executa o autopreenchimento seguro sem sobrescrever valores já preenchidos
  /// pelo perito e sem bloquear a interação do usuário.
  ///
  /// O guarda de ciclo de vida é `_isDisposed` (e não o `BuildContext` da aba),
  /// pois os `TextEditingController`s pertencem a este controller: trocar de aba
  /// não deve descartar o resultado, mas sair do croqui sim.
  ///
  /// Em caso de falha, o cache `_lastSearchedPic` é liberado para permitir
  /// nova tentativa pela lupa sem precisar alterar o PIC.
  Future<void> buscarDadosPorPic({bool forcar = false}) async {
    final sanitizedPic = picCtrl.text.trim();
    if (_isDisposed ||
        sanitizedPic.isEmpty ||
        _isFetchingPic ||
        (!forcar && sanitizedPic == _lastSearchedPic)) {
      return;
    }

    _isFetchingPic = true;
    _lastSearchedPic = sanitizedPic;
    notifyListeners();

    try {
      final dto = await _caseService.getDadosPorPic(sanitizedPic);

      if (_isDisposed) return;

      if (dto == null) {
        _lastSearchedPic = '';
        _snack(
          'Rede instável ou PIC não localizado. Continue o preenchimento manual.',
          color: Colors.orange,
        );
        return;
      }

      bool altered = false;

      if (boCtrl.text.isEmpty && dto.numeroBo != null) {
        boCtrl.text = dto.numeroBo!;
        altered = true;
      }

      if (dto.numeroCd != null && dto.numeroCd!.isNotEmpty) {
        final cdFmt = formatarRequisicao(dto.numeroCd);
        if (numeroLaudoCtrl.text.isEmpty || forcar) {
          numeroLaudoCtrl.text = cdFmt;
          altered = true;
        }
      }

      if (dto.numeroRequisicao != null && dto.numeroRequisicao!.isNotEmpty) {
        final reqFmt = formatarRequisicao(dto.numeroRequisicao);
        if (numeroRequisicaoCtrl.text.isEmpty || forcar) {
          numeroRequisicaoCtrl.text = reqFmt;
          altered = true;
        }
      }

      if (reqOrigemCtrl.text.isEmpty && dto.requisitante != null) {
        reqOrigemCtrl.text = dto.requisitante!;
        altered = true;
      }

      if (delegaciaSolicitanteCtrl.text.isEmpty &&
          dto.delegaciaSolicitante != null) {
        delegaciaSolicitanteCtrl.text = dto.delegaciaSolicitante!;
        altered = true;
      }

      if (numeroDeclaracaoObitoCtrl.text.isEmpty &&
          dto.numeroDeclaracaoObito != null) {
        numeroDeclaracaoObitoCtrl.text = dto.numeroDeclaracaoObito!;
        altered = true;
      }

      if (reqDestinoCtrl.text.isEmpty && dto.destinoLaudo != null) {
        reqDestinoCtrl.text = dto.destinoLaudo!;
        altered = true;
      }

      if (nomeVitimaCtrl.text.isEmpty && dto.nomeVitima != null) {
        nomeVitimaCtrl.text = dto.nomeVitima!;
        altered = true;
      }

      if (sexoBiologicoEstimadoCtrl.text.isEmpty &&
          dto.sexoBiologicoEstimado != null) {
        sexoBiologicoEstimadoCtrl.text = dto.sexoBiologicoEstimado!;
        altered = true;
      }

      if (dto.dataFato != null && dto.dataFato!.isNotEmpty) {
        final dtFmt = formatarDataBr(dto.dataFato);
        if (dataObitoCtrl.text.isEmpty || forcar) {
          dataObitoCtrl.text = dtFmt;
          altered = true;
        }
      }

      if (dto.horaFato != null && dto.horaFato!.isNotEmpty) {
        final hrFmt = formatarHoraBr(dto.horaFato);
        if (horaObitoCtrl.text.isEmpty || forcar) {
          horaObitoCtrl.text = hrFmt;
          altered = true;
        }
      }

      if (altered) {
        sincronizarDadosEmMemoria(null, false);
        scheduleAutoSave();
        _snack(
          "Dados burocráticos autopreenchidos com sucesso!",
          color: Colors.teal,
        );
      }
    } finally {
      _isFetchingPic = false;
      if (!_isDisposed) notifyListeners();
    }
  }

  void _snack(String msg, {Color? color}) {
    final messenger = globalMessengerKey.currentState;
    if (messenger == null) return;
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        content: Text(msg),
        backgroundColor: color,
        duration: const Duration(seconds: 2),
      ),
    );
  }
}
