import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'package:croqui_forense_mvp/data/models/caso_model.dart';
import 'package:croqui_forense_mvp/data/models/achado_model.dart';
import 'package:croqui_forense_mvp/domain/services/achado_service.dart';
import 'package:croqui_forense_mvp/domain/services/case_service.dart';
import 'package:croqui_forense_mvp/data/repositories/achado_repository.dart';
import 'package:croqui_forense_mvp/core/utils/protocol_formatter.dart';
import 'package:croqui_forense_mvp/data/repositories/injury_type_repository.dart';
import 'package:croqui_forense_mvp/presentation/widgets/croqui/achado_detail_modal.dart';
import 'package:croqui_forense_mvp/presentation/pages/pdf_preview_page.dart';

import 'package:croqui_forense_mvp/data/repositories/caso_repository.dart';
import 'package:croqui_forense_mvp/data/repositories/atn_repository.dart';
import 'package:croqui_forense_mvp/presentation/widgets/croqui/case_info_tab.dart';
import 'package:croqui_forense_mvp/presentation/widgets/croqui/tabs/balistica_tab.dart';
import 'package:croqui_forense_mvp/presentation/widgets/croqui/exames_tab.dart';
import 'package:croqui_forense_mvp/presentation/pages/controllers/croqui_controller.dart';
import 'package:croqui_forense_mvp/presentation/pages/controllers/croqui_controller_result.dart';
import 'package:croqui_forense_mvp/presentation/widgets/croqui/croqui_finalization_flow.dart';
import 'package:croqui_forense_mvp/presentation/widgets/croqui/croqui_details_widgets.dart';
import 'package:croqui_forense_mvp/presentation/widgets/croqui/croqui_viewer.dart';
import 'package:croqui_forense_mvp/core/constants/front_body_data.dart'
    show BodyPartDefinition;
import 'package:croqui_forense_mvp/domain/services/active_case_lock_service.dart';
import 'package:croqui_forense_mvp/domain/services/pdf_report_engine.dart';
import 'package:croqui_forense_mvp/domain/services/case_lifecycle_service.dart';
import 'package:croqui_forense_mvp/presentation/widgets/croqui/tabs/body_parts_tabs.dart';

class CroquiPage extends StatelessWidget {
  final Caso caso;
  final bool? isReadOnly;

  const CroquiPage({super.key, required this.caso, this.isReadOnly});

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider(
      create: (ctx) => CroquiController(
        caso,
        ctx.read<AchadoService>(),
        ctx.read<CaseService>(),
        ctx.read<InjuryTypeRepository>(),
        ctx.read<AchadoRepository>(),
        ctx.read<CasoRepository>(),
        ctx.read<AtnRepository>(),
        activeCaseLockService: ctx.read<IActiveCaseLockService>(),
        pdfEngine: ctx.read<IPdfReportEngine>(),
        lifecycleService: ctx.read<ICaseLifecycleService>(),
        isReadOnly: isReadOnly,
      ),
      child: const _CroquiView(),
    );
  }
}

class _CroquiView extends StatefulWidget {
  const _CroquiView();

  @override
  State<_CroquiView> createState() => _CroquiViewState();
}

class _CroquiViewState extends State<_CroquiView> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive ||
        state == AppLifecycleState.detached) {
      if (mounted) {
        final controller = context.read<CroquiController>();
        debugPrint(
          '[AppLifecycleObserver] App minimizado/inativo — forçando flush de rascunho...',
        );
        controller.flushAutoSave();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = context.read<CroquiController>();
    const double sidebarWidth = 320.0;

    return DefaultTabController(
      length: 8,
      child: Scaffold(
        appBar: AppBar(
          title: Consumer<CroquiController>(
            builder: (context, c, _) {
              final pic = c.casoAtual.numeroPic.trim();
              final cd = (c.casoAtual.numeroLaudoExterno ?? '').trim();
              final req = c.casoAtual.numeroRequisicao.trim();

              final String tituloExame = pic.isNotEmpty
                  ? 'Exame Corporal - PIC $pic'
                  : (cd.isEmpty && req.isEmpty
                        ? 'Exame Corporal - Novo Caso'
                        : 'Exame Corporal');

              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(tituloExame, style: const TextStyle(fontSize: 16)),
                      if (c.isReadOnly)
                        Container(
                          margin: const EdgeInsets.only(left: 8),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.green,
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: const Text(
                            "CONCLUÍDO",
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        )
                      else if (c.casoAtual.status == StatusCaso.laudoPendente)
                        Container(
                          margin: const EdgeInsets.only(left: 8),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.orange[800],
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: const Text(
                            "LAUDO PENDENTE",
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                    ],
                  ),
                  Text(
                    cd.isNotEmpty
                        ? "CD: ${formatarRequisicao(cd)}"
                        : (req.isNotEmpty
                              ? "Req: ${formatarRequisicao(req)}"
                              : "Laudo: Pendente"),
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w300,
                    ),
                  ),
                ],
              );
            },
          ),
          backgroundColor: controller.isReadOnly
              ? Colors.blueGrey[800]
              : Colors.indigo,
          foregroundColor: Colors.white,
          actions: [
            IconButton(
              icon: const Icon(Icons.picture_as_pdf),
              tooltip: 'Visualizar PDF',
              onPressed: () {
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (context) =>
                        PdfPreviewPage(caso: controller.casoAtual),
                  ),
                );
              },
            ),
            IconButton(
              icon: const Icon(Icons.description),
              tooltip: 'Exportar Word (DOCX)',
              onPressed: controller.isProcessing
                  ? null
                  : () => _exportarCasoDocx(context, controller),
            ),
            if (!controller.isReadOnly)
              Builder(
                builder: (innerContext) => TextButton.icon(
                  style: TextButton.styleFrom(
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                  ),
                  icon: Icon(
                    controller.casoAtual.status == StatusCaso.laudoPendente
                        ? Icons.check_circle_outline
                        : Icons.assignment_turned_in,
                    size: 20,
                  ),
                  label: Text(
                    controller.casoAtual.status == StatusCaso.laudoPendente
                        ? "CONCLUIR LAUDO"
                        : "FINALIZAR EXAME",
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 13,
                    ),
                  ),
                  onPressed: controller.isProcessing
                      ? null
                      : () =>
                            handleCroquiFinalization(innerContext, controller),
                ),
              ),
            PopupMenuButton<String>(
              icon: const Icon(Icons.more_vert),
              tooltip: 'Mais opções',
              onSelected: (value) {
                if (value == 'edit') {
                  _reabrirCaso(context, controller);
                }
                if (value == 'export') {
                  _exportarCaso(context, controller);
                }
                if (value == 'export_docx') {
                  _exportarCasoDocx(context, controller);
                }
              },
              itemBuilder: (BuildContext context) => <PopupMenuEntry<String>>[
                if (controller.isReadOnly &&
                    controller.casoAtual.status != StatusCaso.sincronizado)
                  const PopupMenuItem<String>(
                    value: 'edit',
                    child: ListTile(
                      leading: Icon(Icons.edit, color: Colors.indigo),
                      title: Text('Editar Caso'),
                      contentPadding: EdgeInsets.zero,
                    ),
                  ),
                const PopupMenuItem<String>(
                  value: 'export',
                  child: ListTile(
                    leading: Icon(Icons.picture_as_pdf, color: Colors.indigo),
                    title: Text('Exportar PDF'),
                    contentPadding: EdgeInsets.zero,
                  ),
                ),
                const PopupMenuItem<String>(
                  value: 'export_docx',
                  child: ListTile(
                    leading: Icon(Icons.description, color: Colors.indigo),
                    title: Text('Exportar Word (DOCX)'),
                    contentPadding: EdgeInsets.zero,
                  ),
                ),
              ],
            ),
          ],
          bottom: PreferredSize(
            preferredSize: const Size.fromHeight(50),
            child: Builder(
              builder: (tabContext) {
                final tabController = DefaultTabController.of(tabContext);
                return AnimatedBuilder(
                  animation: tabController,
                  builder: (context, _) {
                    final idx = tabController.index;
                    return TabBar(
                      isScrollable: true,
                      labelColor: Colors.indigo.shade900,
                      unselectedLabelColor: Colors.white,
                      indicatorColor: idx >= 5
                          ? Colors.amber.shade400
                          : Colors.white,
                      indicatorWeight: 3.0,
                      labelPadding: const EdgeInsets.symmetric(horizontal: 4),
                      tabs: [
                        _buildStyledTab(
                          icon: Icons.accessibility_new,
                          label: 'Frontal / Dorsal',
                          isSelected: idx == 0,
                          isDadosGroup: false,
                        ),
                        _buildStyledTab(
                          icon: Icons.swap_horiz,
                          label: 'Lateral Dir. / Esq.',
                          isSelected: idx == 1,
                          isDadosGroup: false,
                        ),
                        _buildStyledTab(
                          icon: Icons.person_outline,
                          label: 'Tronco Dir. / Esq.',
                          isSelected: idx == 2,
                          isDadosGroup: false,
                        ),
                        _buildStyledTab(
                          icon: Icons.wc,
                          label: 'Períneo',
                          isSelected: idx == 3,
                          isDadosGroup: false,
                        ),
                        _buildStyledTab(
                          icon: Icons.face_retouching_natural,
                          label: 'Face Dir. / Esq.',
                          isSelected: idx == 4,
                          isDadosGroup: false,
                        ),
                        _buildStyledTab(
                          icon: Icons.science,
                          label: 'Exames',
                          isSelected: idx == 5,
                          isDadosGroup: true,
                        ),
                        _buildStyledTab(
                          icon: Icons.gps_fixed,
                          label: 'Balística',
                          isSelected: idx == 6,
                          isDadosGroup: true,
                        ),
                        _buildStyledTab(
                          icon: Icons.description,
                          label: 'Dados',
                          isSelected: idx == 7,
                          isDadosGroup: true,
                        ),
                      ],
                    );
                  },
                );
              },
            ),
          ),
        ),
        body: SafeArea(
          bottom: true,
          child: Column(
            children: [
              Expanded(
                child: Row(
                  children: [
                    Expanded(
                      child: Container(
                        color: Colors.grey[100],
                        child: TabBarView(
                          physics: const NeverScrollableScrollPhysics(),
                          children: [
                            FrenteCostasTabContent(
                              controller: controller,
                              buildCroquiTab: _buildCroquiTab,
                            ),
                            LateraisTabContent(
                              controller: controller,
                              buildCroquiTab: _buildCroquiTab,
                            ),
                            TroncoTabContent(
                              controller: controller,
                              buildCroquiTab: _buildCroquiTab,
                            ),
                            PerineoTabContent(
                              controller: controller,
                              buildCroquiTab: _buildCroquiTab,
                            ),
                            RostosTabContent(
                              controller: controller,
                              buildCroquiTab: _buildCroquiTab,
                            ),
                            const ExamesTab(),
                            BalisticaTab(
                              readOnly: controller.isReadOnly,
                              onEdit: (achado) => _showEditOrDetail(
                                context,
                                controller,
                                achado,
                              ),
                            ),
                            const CaseInfoTab(),
                          ],
                        ),
                      ),
                    ),
                    const VerticalDivider(width: 1),
                    SizedBox(
                      width: sidebarWidth,
                      child: Consumer<CroquiController>(
                        builder: (context, c, _) => AchadosSidebar(
                          achados: c.achados,
                          evidencias: c.casoAtual.evidenciasMultimidia,
                          isReadOnly: c.isReadOnly,
                          quickNotes: c.casoAtual.quickNotes,
                          onQuickNotesChanged: (texto) =>
                              c.atualizarAnotacoesRapidas(texto),
                          onEdit: (achado) =>
                              _showEditOrDetail(context, c, achado),
                          onDelete: (uuid) async {
                            await c.deleteAchado(context, uuid);
                          },
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildCroquiTab(
    BuildContext context,
    CroquiController controller,
    String view,
    String svg,
    String mask,
    Map<int, String> colors,
    Map<String, BodyPartDefinition> defs,
  ) {
    return Consumer<CroquiController>(
      builder: (context, c, _) => CroquiViewer(
        svgPath: svg,
        maskPath: mask,
        colorToIdMap: colors,
        idToDefMap: defs,
        markers: c.getMarkersForView(view),
        onPartTap: (id, name, x, y) =>
            _adicionarAchado(context, c, view, id, x, y),
      ),
    );
  }

  Future<void> _adicionarAchado(
    BuildContext context,
    CroquiController controller,
    String view,
    String partId,
    double x,
    double y,
  ) async {
    if (controller.isReadOnly) {
      _showOperationResult(
        context,
        const CroquiOperationResult(
          status: CroquiOperationStatus.readOnly,
          message: 'Caso finalizado. Edição bloqueada.',
        ),
      );
      return;
    }

    await controller.addAchado(context, view, partId, x, y);
  }

  Future<void> _reabrirCaso(
    BuildContext context,
    CroquiController controller,
  ) async {
    await controller.reabrirCaso(context);
  }

  Future<void> _exportarCaso(
    BuildContext context,
    CroquiController controller,
  ) async {
    await controller.exportarCaso(context);
  }

  Future<void> _exportarCasoDocx(
    BuildContext context,
    CroquiController controller,
  ) async {
    await controller.exportarCasoDocx(context);
  }

  /// Constrói um item de aba institucional diferenciando Diagramas (Croquis) de Formulários (Dados/Laudo).
  Tab _buildStyledTab({
    required IconData icon,
    required String label,
    required bool isSelected,
    required bool isDadosGroup,
  }) {
    final Color bgColor = isSelected
        ? Colors.white
        : (isDadosGroup ? const Color(0xFF283593) : Colors.indigo.shade700);
    final Color borderColor = isSelected
        ? (isDadosGroup ? Colors.amber.shade600 : Colors.white)
        : (isDadosGroup ? Colors.amber.shade300 : Colors.indigo.shade400);
    final Color textColor = isSelected ? Colors.indigo.shade900 : Colors.white;
    final Color iconColor = isSelected
        ? (isDadosGroup ? Colors.amber.shade800 : Colors.indigo.shade900)
        : (isDadosGroup ? Colors.amber.shade200 : Colors.white);

    return Tab(
      height: 46,
      child: Container(
        height: 40,
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 6),
        decoration: BoxDecoration(
          color: bgColor,
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: borderColor, width: isSelected ? 1.5 : 1.0),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 17, color: iconColor),
            const SizedBox(width: 7),
            Text(
              label,
              style: TextStyle(
                fontSize: 13.5,
                color: textColor,
                fontWeight: isSelected ? FontWeight.bold : FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _showOperationResult(
    BuildContext context,
    CroquiOperationResult result,
  ) {
    if (result.message == null) return;
    final color = switch (result.status) {
      CroquiOperationStatus.success => Colors.green,
      CroquiOperationStatus.readOnly => Colors.orange,
      CroquiOperationStatus.error => Colors.red,
    };
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text(result.message!), backgroundColor: color),
      );
  }
}

Future<void> _showEditOrDetail(
  BuildContext context,
  CroquiController controller,
  Achado achado,
) async {
  await showDialog<void>(
    context: context,
    builder: (dialogContext) => AchadoDetailModal(
      achado: achado,
      evidencias: controller.casoAtual.evidenciasMultimidia,
      onEdit: controller.isReadOnly
          ? null
          : () async {
              Navigator.pop(dialogContext);
              await controller.editAchado(context, achado);
            },
    ),
  );
}
