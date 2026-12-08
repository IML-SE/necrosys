import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:croqui_forense_mvp/core/security/key_storage_interface.dart';
import 'package:croqui_forense_mvp/core/utils/uuid_helper.dart';
import 'package:croqui_forense_mvp/data/models/achado_model.dart';
import 'package:croqui_forense_mvp/data/models/caso_model.dart';
import 'package:croqui_forense_mvp/data/models/dados_laudo_model.dart';
import 'package:croqui_forense_mvp/data/models/evidencia_multimidia_model.dart';
import 'package:croqui_forense_mvp/data/models/parsed_sync_payload.dart';
import 'package:croqui_forense_mvp/data/models/usuario_model.dart';
import 'package:croqui_forense_mvp/data/repositories/caso_repository.dart';
import 'package:croqui_forense_mvp/data/repositories/usuario_repository.dart';
import 'package:croqui_forense_mvp/domain/repositories/remote_data_source.dart';
import 'package:croqui_forense_mvp/domain/services/auth_service.dart';
import 'package:croqui_forense_mvp/domain/services/case_service.dart';
import 'package:croqui_forense_mvp/domain/services/device_info_service.dart';
import 'package:croqui_forense_mvp/domain/services/media_storage_service.dart';
import 'package:croqui_forense_mvp/domain/services/pdf_report_engine.dart';
import 'package:croqui_forense_mvp/domain/services/pdf_service.dart';
import 'package:croqui_forense_mvp/domain/services/sync_service.dart';

class MockCasoRepository extends Mock implements CasoRepository {}

class MockUsuarioRepository extends Mock implements UsuarioRepository {}

class MockRemoteDataSource extends Mock implements IRemoteDataSource {}

class MockSyncRepository extends Mock implements ISyncRepository {}

class MockAuthService extends Mock implements AuthService {}

class MockKeyStorage extends Mock implements KeyStorageInterface {}

class MockPdfService extends Mock implements PdfService {}

class MockMediaStorageService extends Mock implements IMediaStorageService {}

class FakeCaso extends Fake implements Caso {}

class FakeUsuario extends Fake implements Usuario {}

class FakeParsedSyncPayload extends Fake implements ParsedSyncPayload {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    registerFallbackValue(FakeCaso());
    registerFallbackValue(FakeUsuario());
    registerFallbackValue(FakeParsedSyncPayload());
    registerFallbackValue(<EvidenciaMultimidia>[]);
    registerFallbackValue(<Achado>[]);
  });

  group('M-09: Validacao de UUID em EvidenciaMultimidia', () {
    test(
      'extractValidUuidOrGenerate preserva UUID canonico e gera novo UUIDv4 quando nome nao for UUID',
      () {
        const validUuid = 'b334e75c-9e90-4f38-921c-80e3f4f4df83';
        expect(isValidUuid(validUuid), isTrue);
        expect(
          extractValidUuidOrGenerate(
            '/data/user/0/app/evidencias/$validUuid.jpg',
          ),
          validUuid,
        );

        final generatedFromCamera = extractValidUuidOrGenerate(
          '/storage/emulated/0/DCIM/Camera/IMG_20261116_123456.jpg',
        );
        expect(isValidUuid(generatedFromCamera), isTrue);
        expect(generatedFromCamera, isNot('IMG_20261116_123456'));

        final ev = EvidenciaMultimidia.novo(
          casoUuid: 'ce5f2cc1-5965-44ef-86c4-12285b7ed8fe',
          tipo: 'GERAL',
          caminhoArquivoEncriptado: '/tmp/scaled_foto_externa.jpg',
        );
        expect(isValidUuid(ev.uuid), isTrue);
      },
    );
  });

  group('M-10: Sanitizacao de photo_path local em Achado.toSyncMap', () {
    test('remove photo_path local de Android/Windows no payload de sync', () {
      final achadoLocal = Achado(
        uuid: 'a1351e90-d738-47eb-a987-d5ff0a04b3e5',
        casoUuid: 'ce5f2cc1-5965-44ef-86c4-12285b7ed8fe',
        diagramaCasoUuid: '11111111-1111-4111-8111-111111111111',
        diagramaNome: 'FRENTE',
        tipoAchadoId: 'ferimento',
        numeroSequencial: 1,
        posX: 0.5,
        posY: 0.5,
        isInterno: false,
        dadosPreenchidos: {
          'photo_path':
              '/data/user/0/com.mvplabs.croquiforense/app_flutter/evidencias/b334e75c-9e90-4f38-921c-80e3f4f4df83.jpg',
          '_photo_removed': false,
          'size': '2.0',
        },
        observacoesTexto: 'Obs',
        removido: false,
        versao: 1,
        criadoEm: DateTime.utc(2026, 11, 16),
        tamanho: '2.0',
        vistaAnatomica: 'FRENTE',
        localAnatomico: 'Tórax',
      );

      final syncMap = achadoLocal.toSyncMap();
      final dados = syncMap['dados_preenchidos_json'] as Map<String, dynamic>;
      expect(dados.containsKey('photo_path'), isFalse);
      expect(dados.containsKey('_photo_removed'), isFalse);
      expect(dados['size'], '2.0');
    });
  });

  group('M-07: CaseService.createNewCase hidrata evidenciasMultimidia', () {
    test(
      'retorna Caso com evidenciasMultimidia preenchida para push inicial',
      () async {
        final mockRepo = MockCasoRepository();
        final caseService = CaseService(mockRepo, MockUsuarioRepository());
        final criador = Usuario(
          id: 'perito-001',
          matriculaFuncional: '123456',
          nomeCompleto: 'Dr. Perito',
          roles: const ['PERITO'],
          ativo: true,
          hashPinOffline: 'h',
          salt: 's',
          criadoEm: DateTime.utc(2026, 11, 16),
        );
        final ev = EvidenciaMultimidia.novo(
          casoUuid: 'ce5f2cc1-5965-44ef-86c4-12285b7ed8fe',
          tipo: 'GERAL',
          caminhoArquivoEncriptado:
              '/tmp/b334e75c-9e90-4f38-921c-80e3f4f4df83.jpg',
          descricao: 'Foto geral inicial',
        );

        when(() => mockRepo.getCaseByUuid(any())).thenAnswer((_) async => null);
        when(
          () => mockRepo.insertCaseComEvidenciasLote(any(), any()),
        ).thenAnswer((_) async {});

        final caso = await caseService.createNewCase(
          uuid: 'ce5f2cc1-5965-44ef-86c4-12285b7ed8fe',
          criador: criador,
          numeroLaudo: 'LAUDO-001',
          dadosIniciais: DadosLaudoModel.novo().toMap(),
          evidencias: [ev],
        );

        expect(caso.evidenciasMultimidia, hasLength(1));
        expect(caso.evidenciasMultimidia.first.uuid, ev.uuid);
        expect(caso.evidenciasMultimidia.first.descricao, 'Foto geral inicial');
      },
    );
  });

  group(
    'M-02 / M-03 / M-08: SyncService Pull cursor e Push de evidencia com descricao e hash',
    () {
      late MockRemoteDataSource mockRemote;
      late MockSyncRepository mockRepo;
      late MockAuthService mockAuth;
      late MockKeyStorage mockStorage;
      late SyncService syncService;

      setUp(() {
        DeviceInfoService.setMockDeviceId('device-test');
        mockRemote = MockRemoteDataSource();
        mockRepo = MockSyncRepository();
        mockAuth = MockAuthService();
        mockStorage = MockKeyStorage();
        syncService = SyncService(
          remoteDataSource: mockRemote,
          repository: mockRepo,
          authService: mockAuth,
          keyStorage: mockStorage,
        );

        when(
          () => mockStorage.read(key: any(named: 'key')),
        ).thenAnswer((_) async => null);
        when(
          () => mockStorage.save(
            key: any(named: 'key'),
            value: any(named: 'value'),
          ),
        ).thenAnswer((_) async {});
      });

      test(
        'M-02: pullCasos grava o MAIOR atualizado_em como last_sync_timestamp mesmo em lista DESC',
        () async {
          when(
            () => mockRemote.pullCasos(
              lastSyncTimestamp: any(named: 'lastSyncTimestamp'),
            ),
          ).thenAnswer(
            (_) async => [
              {
                'uuid': 'caso-novo',
                'id_usuario_criador': 'perito-1',
                'status': 'EM_ANDAMENTO',
                'versao': 2,
                'removido': false,
                'criado_em_dispositivo': '2026-11-16T10:00:00Z',
                'atualizado_em': '2026-11-16T15:30:00Z',
                'dados_laudo_json': <String, dynamic>{},
              },
              {
                'uuid': 'caso-antigo',
                'id_usuario_criador': 'perito-1',
                'status': 'EM_ANDAMENTO',
                'versao': 1,
                'removido': false,
                'criado_em_dispositivo': '2026-11-10T10:00:00Z',
                'atualizado_em': '2026-11-10T12:00:00Z',
                'dados_laudo_json': <String, dynamic>{},
              },
            ],
          );
          when(
            () => mockRepo.upsertCasoTransaction(any()),
          ).thenAnswer((_) async {});

          await syncService.pullCasos();

          verify(
            () => mockStorage.save(
              key: 'last_sync_timestamp',
              value: '2026-11-16T15:30:00Z',
            ),
          ).called(1);
        },
      );

      test(
        'M-08: pushCasoRascunho envia descricao no uploadEvidencia e persiste chaveStorage e hashArquivo',
        () async {
          final tempDir = await Directory.systemTemp.createTemp(
            'sync_media_test',
          );
          addTearDown(() => tempDir.delete(recursive: true));

          const evUuid = 'b334e75c-9e90-4f38-921c-80e3f4f4df83';
          const casoUuid = 'ce5f2cc1-5965-44ef-86c4-12285b7ed8fe';
          final tempFile = File('${tempDir.path}/$evUuid.jpg');
          await tempFile.writeAsBytes([0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10]);

          final caso = Caso.novo(uuid: casoUuid, idUsuarioCriador: 'perito-1');

          when(
            () => mockRepo.getAchadosPorCaso(casoUuid),
          ).thenAnswer((_) async => []);
          when(
            () =>
                mockRepo.getEvidenciasPorCaso(casoUuid, incluirRemovidas: true),
          ).thenAnswer((_) async => []);
          when(() => mockRemote.pushTextual(any())).thenAnswer(
            (_) async => {
              'casos_salvos': [casoUuid],
              'conflitos': <String>[],
            },
          );
          var pendingCalls = 0;
          when(
            () => mockRepo.getEvidenciasPendentesPorCaso(casoUuid),
          ).thenAnswer((_) async {
            pendingCalls++;
            if (pendingCalls == 1) {
              return [
                {
                  'evidencia_uuid': evUuid,
                  'caso_uuid': casoUuid,
                  'caminho_arquivo_encriptado': tempFile.path,
                  'hash_arquivo': '',
                  'achado_uuid': null,
                  'descricao': 'Vista frontal do corpo',
                },
              ];
            }
            return [];
          });
          when(
            () => mockRemote.uploadEvidencia(
              casoUuid: casoUuid,
              achadoUuid: null,
              evidenciaUuid: evUuid,
              hash: any(named: 'hash'),
              filePath: tempFile.path,
              descricao: 'Vista frontal do corpo',
            ),
          ).thenAnswer(
            (_) async =>
                'evidencias_multimidia/casos/$casoUuid/foto_geral/$evUuid.jpg',
          );
          when(
            () => mockRepo.marcarEvidenciaComoSincronizada(
              evUuid,
              chaveStorage: any(named: 'chaveStorage'),
              hashArquivo: any(named: 'hashArquivo'),
            ),
          ).thenAnswer((_) async {});
          when(
            () => mockRepo.marcarRascunhoComoSincronizado(
              casoUuid,
              expectedVersao: caso.versao,
            ),
          ).thenAnswer((_) async {});

          await syncService.pushCasoRascunho(caso);

          verify(
            () => mockRemote.uploadEvidencia(
              casoUuid: casoUuid,
              achadoUuid: null,
              evidenciaUuid: evUuid,
              hash: any(named: 'hash', that: isNotEmpty),
              filePath: tempFile.path,
              descricao: 'Vista frontal do corpo',
            ),
          ).called(1);

          verify(
            () => mockRepo.marcarEvidenciaComoSincronizada(
              evUuid,
              chaveStorage:
                  'evidencias_multimidia/casos/$casoUuid/foto_geral/$evUuid.jpg',
              hashArquivo: any(named: 'hashArquivo', that: isNotEmpty),
            ),
          ).called(1);

          verify(
            () => mockRepo.marcarRascunhoComoSincronizado(
              casoUuid,
              expectedVersao: caso.versao,
            ),
          ).called(1);
        },
      );

      test(
        'M-03: pushCasoRascunho ignora foto de achado criado apos o snapshot do Passo 1 e nao marca caso como sincronizado',
        () async {
          const casoUuid = 'ce5f2cc1-5965-44ef-86c4-12285b7ed8fe';
          const achadoConcorrenteUuid = 'a1351e90-d738-47eb-a987-d5ff0a04b3e5';
          const evUuid = 'b334e75c-9e90-4f38-921c-80e3f4f4df83';
          final caso = Caso.novo(uuid: casoUuid, idUsuarioCriador: 'perito-1');

          when(
            () => mockRepo.getAchadosPorCaso(casoUuid),
          ).thenAnswer((_) async => []);
          when(
            () =>
                mockRepo.getEvidenciasPorCaso(casoUuid, incluirRemovidas: true),
          ).thenAnswer((_) async => []);
          when(() => mockRemote.pushTextual(any())).thenAnswer(
            (_) async => {
              'casos_salvos': [casoUuid],
              'conflitos': <String>[],
            },
          );
          when(
            () => mockRepo.getEvidenciasPendentesPorCaso(casoUuid),
          ).thenAnswer(
            (_) async => [
              {
                'evidencia_uuid': evUuid,
                'caso_uuid': casoUuid,
                'caminho_arquivo_encriptado': '/tmp/$evUuid.jpg',
                'hash_arquivo': '',
                'achado_uuid': achadoConcorrenteUuid,
                'descricao': null,
              },
            ],
          );

          await syncService.pushCasoRascunho(caso);

          verifyNever(
            () => mockRemote.uploadEvidencia(
              casoUuid: any(named: 'casoUuid'),
              achadoUuid: any(named: 'achadoUuid'),
              evidenciaUuid: any(named: 'evidenciaUuid'),
              hash: any(named: 'hash'),
              filePath: any(named: 'filePath'),
              descricao: any(named: 'descricao'),
            ),
          );
          verifyNever(
            () => mockRepo.marcarRascunhoComoSincronizado(
              any(),
              expectedVersao: any(named: 'expectedVersao'),
            ),
          );
        },
      );
    },
  );

  group(
    'M-11: PdfReportEngine fallback filtra GERAL e repassa fallbackUrl',
    () {
      test(
        'ignora evidencias de achado/removidas no fallback e passa urlStorage',
        () async {
          final mockPdfService = MockPdfService();
          final mockMediaStorage = MockMediaStorageService();
          final engine = PdfReportEngine(
            pdfService: mockPdfService,
            mediaStorageService: mockMediaStorage,
          );

          final evGeral = EvidenciaMultimidia(
            uuid: '11111111-1111-4111-8111-111111111111',
            casoUuid: 'ce5f2cc1-5965-44ef-86c4-12285b7ed8fe',
            tipo: 'GERAL',
            urlStorage: 'https://supabase.co/signed/geral.jpg',
            fotoSincronizada: true,
            removido: false,
            versao: 1,
            criadoEm: DateTime.utc(2026, 11, 16),
          );
          final evAchado = EvidenciaMultimidia(
            uuid: '22222222-2222-4222-8222-222222222222',
            casoUuid: 'ce5f2cc1-5965-44ef-86c4-12285b7ed8fe',
            achadoUuid: 'a1351e90-d738-47eb-a987-d5ff0a04b3e5',
            tipo: 'ACHADO',
            urlStorage: 'https://supabase.co/signed/achado.jpg',
            fotoSincronizada: true,
            removido: false,
            versao: 1,
            criadoEm: DateTime.utc(2026, 11, 16),
          );
          final caso = Caso.novo(
            uuid: 'ce5f2cc1-5965-44ef-86c4-12285b7ed8fe',
            idUsuarioCriador: 'perito-1',
            evidenciasMultimidia: [evGeral, evAchado],
          );

          when(
            () => mockMediaStorage.getLocalMediaFile(
              localPath: any(named: 'localPath'),
              evidenciaUuid: any(named: 'evidenciaUuid'),
              fallbackUrl: any(named: 'fallbackUrl'),
            ),
          ).thenAnswer((_) async => null);

          when(
            () => mockPdfService.gerarLaudoPdf(
              caso: any(named: 'caso'),
              achados: any(named: 'achados'),
              perito: any(named: 'perito'),
              schemas: any(named: 'schemas'),
              exames: any(named: 'exames'),
              examesModel: any(named: 'examesModel'),
              evidenciasGerais: any(named: 'evidenciasGerais'),
            ),
          ).thenAnswer((_) async => Uint8List.fromList([1, 2, 3]));

          await engine.generatePdfBytes(caso);

          verify(
            () => mockMediaStorage.getLocalMediaFile(
              localPath: null,
              evidenciaUuid: evGeral.uuid,
              fallbackUrl: 'https://supabase.co/signed/geral.jpg',
            ),
          ).called(1);

          verifyNever(
            () => mockMediaStorage.getLocalMediaFile(
              localPath: any(named: 'localPath'),
              evidenciaUuid: evAchado.uuid,
              fallbackUrl: any(named: 'fallbackUrl'),
            ),
          );
        },
      );
    },
  );
}
