# Changelog — Croqui Forense MVP

Registro cronológico das correções e melhorias aplicadas na branch `fix/cd` para facilitar a retomada de contexto técnico entre sessões.

---

## [Unreleased] — `fix/cd` (Sincronização de Mídias, Persistência Local e Contratos)

### Diagnóstico Base
- Auditoria ponta a ponta entre o App Flutter (`croqui_forense_mvp`), Backend FastAPI (`cadeiaDeCustodia-IML-back`) e Web Centurion (`cadeiaDeCustodia-IML-front`) documentada em [`docs/CONTEXT/pesquisa_sincronizacao_midias.md`](docs/CONTEXT/pesquisa_sincronizacao_midias.md).

### Corrigido (App Flutter)
- **Fila de Sync de Mídias em Casos Concluídos (`M-01`)** — `lib/data/repositories/caso_repository.dart`:
  - `getCasosPendentesSync` agora seleciona casos que possuam evidências com `foto_sincronizada = 0` mesmo após o Pull ter atualizado o status local do caso para `'SINCRONIZADO'`.
- **Proteção OCC por `versao` e Cursor de Pull (`M-02`)** — `lib/data/repositories/caso_repository.dart`, `lib/domain/services/sync_service.dart`:
  - `upsertCasoTransaction` rejeita sobrescrita do caso local quando `localVersao > casoBackend.versao` (ou quando `is_draft_synced == 0` e a versão local é igual ou mais recente), evitando rebaixamento de versão e `ForeignKeyViolation` ao subir fotos de novos achados.
  - `_pullCasosInternal` grava o **maior** (`max`) `atualizado_em` em `last_sync_timestamp`, corrigindo o bug em listas ordenadas `DESC`.
- **Concorrência e Hidratação em `pushCasoRascunho` (`M-03`, `M-07`)** — `lib/domain/services/case_service.dart`, `lib/domain/services/sync_service.dart`, `lib/data/repositories/caso_repository.dart`:
  - `CaseService.createNewCase` agora hidrata `evidenciasMultimidia` no `Caso` retornado para que fotos gerais da criação sejam incluídas no push inicial e no `laudo_pacote`.
  - `pushCasoRascunho` respeita `_isSyncing`, recarrega as evidências do SQLite sem `catch` silencioso, ignora fotos de achados criados concorrentemente após o snapshot do Passo 1, extrai o fluxo comum `_processarUploadEvidencia` e passa `expectedVersao` para `marcarRascunhoComoSincronizado` (`WHERE uuid = ? AND versao = ?`).
- **Integridade de Fotos em `AchadoRepository` e `CroquiController` (`M-04`)** — `lib/data/repositories/achado_repository.dart`, `lib/presentation/widgets/forms/injury_form_modal.dart`, `lib/presentation/pages/controllers/croqui_controller.dart`:
  - Edições textuais em achados vindos de Pull não apagam mais evidências remotas (`_photoRemovedByUser` controla remoção explícita).
  - Troca de foto sempre marca o registro anterior como `removido = 1` + `substituida_por = newUuid` + `versao + 1` e insere novo registro limpo (`chave_storage = null`, `url_storage = null`, `hash_arquivo = null`).
  - `_loadAchados()` trata reentrância via `_reloadPending`.
  - Extraído `_comprimirFotoSeNecessario` em `CroquiController` para evitar dupla compressão JPEG de arquivos já salvos em `/evidencias/`.
- **Legendas (`descricao`), Tombstones (`removido = 1`) e Hash (`M-08`)** — `lib/domain/repositories/remote_data_source.dart`, `lib/data/datasources/remote_data_source_impl.dart`, `lib/data/repositories/caso_repository.dart`:
  - `uploadEvidencia` envia `descricao` no `FormData` multipart e `getEvidenciasPendentesPorCaso` seleciona `e.descricao`.
  - `marcarEvidenciaComoSincronizada` persiste `chave_storage`, `url_storage` e `hash_arquivo`.
  - `deleteEvidenciaGeral` e `salvarDescricaoFotoGeral` incrementam `versao` e atualizam `atualizado_em` em UTC; métodos de sync carregam `getEvidenciasPorCaso(..., incluirRemovidas: true)` para propagar exclusões.
- **Validação Estrita de UUID e Sanitização Multi-SO (`M-09`, `M-10`)** — `lib/core/utils/uuid_helper.dart`, `lib/data/models/evidencia_multimidia_model.dart`, `lib/core/utils/storage_path_helper.dart`, `lib/data/models/achado_model.dart`:
  - Adicionados `isValidUuid` e `extractValidUuidOrGenerate` para impedir que nomes não-UUID (ex.: `IMG_...`) causem HTTP 422 no backend.
  - `StoragePathHelper.isRemoteKeyOrUrl` agora reconhece caminhos locais de qualquer SO (Android, iOS, Windows, Linux) independentemente da plataforma em execução.
  - `Achado.toSyncMap()` remove `photo_path` local e flags internas (`_photo_removed`) do payload enviado ao servidor.
- **Resolução, Download e Hidratação no PDF (`M-11`)** — `lib/presentation/widgets/croqui/case_info_tab.dart`, `lib/presentation/utils/image_resolver.dart`, `lib/domain/services/media_storage_service.dart`, `lib/domain/services/pdf_report_engine.dart`:
  - `CaseInfoTab` e `ImageResolver.buildImage` priorizam URL HTTP explícita (`urlStorage`) antes do fallback `/media/{uuid}.jpg`.
  - `MediaStorageService._downloadArquivoRemoto` usa `Dio()` sem `AuthInterceptor` para URLs externas pré-assinadas (Supabase/S3), evitando erro 400/403 por header `Authorization`.
  - `PdfReportEngine.generatePdfBytes` filtra `e.tipo == 'GERAL' && !e.removido` no fallback e repassa `fallbackUrl: ev.urlStorage`.

### Alinhamento Confirmado com o Backend (`cadeiaDeCustodia-IML-back`)
- **M-05:** `CasoRepository.get_evidencia_existente` busca por `uuid == evidencia_uuid` quando informado (evitando falso positivo de idempotência por `hash_arquivo`).
- **M-06:** `CasoRepository._bulk_upsert_laudo_pacotes` aceita chaves curtas (`documento`, `fotografias`, `croquis`, `perito`) enviadas por `LaudoPacote.toJson()`.
- **M-08:** `EvidenciaMultimidiaSyncDTO` declara `versao` e `removido`; `CasoRepository.salvar_evidencia` preserva `descricao` existente quando o multipart chega com `None`.

### Testes Adicionados
- `test/domain/services/media_sync_fixes_test.dart`: testes unitários cobrindo `M-02` (cursor `last_sync_timestamp`), `M-03` (guarda `expectedVersao` e achado concorrente), `M-07`, `M-08`, `M-09`, `M-10` e `M-11` (`PdfReportEngine`).

---

## Commits Anteriores Relevantes na Branch `fix/cd`

- **`50945de`** (`fix(sync): corrigir upload de evidencias, persistencia de papeis e compatibilidade de confirmacao ATN`):
  - Correção do erro `FOREIGN KEY constraint failed: usuario.papel_id` no login (`Usuario.toMap()`, `UsuarioRepository.createUsuario`, `DatabaseHelper._ensureColumns` com `DatabaseSeeder.seedAll()`).
  - Salvaguarda `_garantirUsuarioCriadorExiste` em `CasoRepository` para evitar `FOREIGN KEY constraint failed` ao criar caso.
  - Envio de `uuid`, `evidencia_uuid` e `exame_id` no upload multipart de evidências e captura de `url_storage`.
- **`8a62d7f` / `9fa604d`**:
  - Correções de confirmação ATN em exames solicitados e balística, reconciliação de balística e exibição de fotos.
- **`1030569` / `92e7e3f`**:
  - Separação do campo `numero_requisicao` do CD e suporte a `quick_notes` offline.
