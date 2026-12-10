import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';
import 'package:croqui_forense_mvp/core/constants/database_constants.dart';
import 'package:croqui_forense_mvp/core/network/api_client.dart';
import 'package:croqui_forense_mvp/core/security/key_storage_interface.dart';
import 'package:croqui_forense_mvp/core/utils/uuid_helper.dart';
import 'package:croqui_forense_mvp/data/local/database_helper.dart';
import 'package:croqui_forense_mvp/data/models/achado_model.dart';
import 'package:croqui_forense_mvp/data/models/caso_model.dart';
import 'package:croqui_forense_mvp/data/models/dados_laudo_model.dart';
import 'package:croqui_forense_mvp/data/models/evidencia_multimidia_model.dart';
import 'package:croqui_forense_mvp/data/models/parsed_sync_payload.dart';
import 'package:croqui_forense_mvp/data/models/usuario_model.dart';
import 'package:croqui_forense_mvp/data/repositories/achado_repository.dart';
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
import 'package:croqui_forense_mvp/presentation/utils/image_resolver.dart';

class MockCasoRepository extends Mock implements CasoRepository {}

class MockUsuarioRepository extends Mock implements UsuarioRepository {}

class MockRemoteDataSource extends Mock implements IRemoteDataSource {}

class MockSyncRepository extends Mock implements ISyncRepository {}

class MockAuthService extends Mock implements AuthService {}

class MockKeyStorage extends Mock implements KeyStorageInterface {}

class MockPdfService extends Mock implements PdfService {}

class MockMediaStorageService extends Mock implements IMediaStorageService {}

class MockDatabaseHelper extends Mock implements DatabaseHelper {}

class MockDatabase extends Mock implements Database {}

class MockTransaction extends Mock implements Transaction {}

class MockBatch extends Mock implements Batch {}

class MockApiClient extends Mock implements ApiClient {}

class MockDio extends Mock implements Dio {}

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

  group('M-11: PdfReportEngine fallback filtra GERAL e repassa fallbackUrl', () {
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

    test(
      'MediaStorageService baixa URL externa pré-assinada via externalDio sem usar ApiClient',
      () async {
        final tempDir = await Directory.systemTemp.createTemp('m11_media_');
        addTearDown(() async {
          if (tempDir.existsSync()) {
            await tempDir.delete(recursive: true);
          }
        });

        final mockApiClient = MockApiClient();
        final mockApiDio = MockDio();
        final mockExternalDio = MockDio();

        when(() => mockApiClient.dio).thenReturn(mockApiDio);
        when(
          () => mockApiDio.options,
        ).thenReturn(BaseOptions(baseUrl: 'https://api.iml.test/api/v1/'));
        when(
          () => mockApiDio.get<List<int>>(
            'https://api.iml.test/media/b334e75c-9e90-4f38-921c-80e3f4f4df83.jpg',
            options: any(named: 'options'),
          ),
        ).thenAnswer(
          (_) async => Response<List<int>>(
            requestOptions: RequestOptions(path: ''),
            statusCode: 404,
          ),
        );
        when(
          () => mockExternalDio.get<List<int>>(
            'https://supabase.co/storage/v1/object/sign/evidencia.jpg?token=abc',
            options: any(named: 'options'),
          ),
        ).thenAnswer(
          (_) async => Response<List<int>>(
            requestOptions: RequestOptions(path: ''),
            statusCode: 200,
            data: [0xFF, 0xD8, 0xFF, 0xE0],
          ),
        );

        final service = MediaStorageService(
          apiClient: mockApiClient,
          baseDirectoryOverride: tempDir,
          externalDio: mockExternalDio,
        );

        final file = await service.getLocalMediaFile(
          evidenciaUuid: 'b334e75c-9e90-4f38-921c-80e3f4f4df83',
          fallbackUrl:
              'https://supabase.co/storage/v1/object/sign/evidencia.jpg?token=abc',
        );

        expect(file, isNotNull);
        expect(file!.existsSync(), isTrue);
        verify(
          () => mockExternalDio.get<List<int>>(
            'https://supabase.co/storage/v1/object/sign/evidencia.jpg?token=abc',
            options: any(named: 'options'),
          ),
        ).called(1);
        verifyNever(
          () => mockApiDio.get<List<int>>(
            'https://supabase.co/storage/v1/object/sign/evidencia.jpg?token=abc',
            options: any(named: 'options'),
          ),
        );
      },
    );

    test(
      'ImageResolver.buildImage prioriza URL HTTP explícita antes do fallback /media/{uuid}.jpg',
      () {
        const explicitUrl =
            'https://supabase.co/storage/v1/object/sign/foto.jpg?token=xyz';
        final widget = ImageResolver.buildImage(
          explicitUrl,
          evidenciaUuid: 'b334e75c-9e90-4f38-921c-80e3f4f4df83',
        );

        expect(widget, isA<Image>());
        final imageWidget = widget as Image;
        final provider = imageWidget.image is ResizeImage
            ? (imageWidget.image as ResizeImage).imageProvider
            : imageWidget.image;
        expect(provider, isA<NetworkImage>());
        final networkImage = provider as NetworkImage;
        expect(networkImage.url, explicitUrl);
      },
    );
  });

  group('M-01 / M-02 (OCC) em CasoRepository', () {
    test(
      'M-01: getCasosPendentesSync inclui filtro EXISTS para evidências com foto_sincronizada = 0',
      () async {
        final mockDbHelper = MockDatabaseHelper();
        final mockDb = MockDatabase();
        when(() => mockDbHelper.database).thenAnswer((_) async => mockDb);

        String? capturedWhere;
        when(
          () => mockDb.query(
            tableCasos,
            where: any(named: 'where'),
            whereArgs: any(named: 'whereArgs'),
            orderBy: any(named: 'orderBy'),
          ),
        ).thenAnswer((inv) async {
          capturedWhere = inv.namedArguments[#where] as String?;
          return [];
        });

        final repo = CasoRepository(mockDbHelper);
        final res = await repo.getCasosPendentesSync('perito-1');

        expect(res, isEmpty);
        expect(capturedWhere, isNotNull);
        expect(capturedWhere, contains('OR EXISTS'));
        expect(capturedWhere, contains('e.foto_sincronizada = 0'));
      },
    );

    test(
      'M-02: upsertCasoTransaction rejeita sobrescrita quando localVersao > casoBackend.versao',
      () async {
        final mockDbHelper = MockDatabaseHelper();
        final mockDb = MockDatabase();
        final mockTxn = MockTransaction();
        final mockBatch = MockBatch();
        when(() => mockDbHelper.database).thenAnswer((_) async => mockDb);
        when(() => mockDb.transaction<Null>(any())).thenAnswer((inv) async {
          final cb =
              inv.positionalArguments[0] as Future<Null> Function(Transaction);
          return cb(mockTxn);
        });
        when(() => mockTxn.batch()).thenReturn(mockBatch);
        when(
          () => mockBatch.commit(noResult: any(named: 'noResult')),
        ).thenAnswer((_) async => []);

        const casoUuid = 'ce5f2cc1-5965-44ef-86c4-12285b7ed8fe';

        when(
          () => mockTxn.query(
            any(),
            columns: any(named: 'columns'),
            where: any(named: 'where'),
            whereArgs: any(named: 'whereArgs'),
            limit: any(named: 'limit'),
          ),
        ).thenAnswer((inv) async {
          final table = inv.positionalArguments[0] as String;
          if (table == tableCasos) {
            return [
              {
                'uuid': casoUuid,
                'versao': 3,
                'is_draft_synced': 1,
                'atualizado_em': '2026-11-16T12:00:00Z',
              },
            ];
          }
          if (table == tableUsuarios || table == tablePapeis) {
            return [
              {'id': 'existing'},
            ];
          }
          return [];
        });

        when(
          () => mockTxn.query(
            any(),
            where: any(named: 'where'),
            whereArgs: any(named: 'whereArgs'),
          ),
        ).thenAnswer((_) async => []);

        when(
          () => mockTxn.delete(
            any(),
            where: any(named: 'where'),
            whereArgs: any(named: 'whereArgs'),
          ),
        ).thenAnswer((_) async => 0);

        when(() => mockTxn.rawUpdate(any(), any())).thenAnswer((_) async => 0);

        final casoBackend =
            Caso.novo(uuid: casoUuid, idUsuarioCriador: 'perito-1').copyWith(
              status: StatusCaso.emAndamento,
              versao: 2,
              atualizadoEm: DateTime.utc(2026, 11, 16, 10),
            );

        final payload = ParsedSyncPayload(
          caso: casoBackend,
          achados: const [],
          evidencias: const [],
          rawJson: const {},
        );

        final repo = CasoRepository(mockDbHelper);
        await repo.upsertCasoTransaction(payload);

        // Não deve atualizar nem substituir o caso local v3 pelo remoto v2
        verifyNever(
          () => mockTxn.update(
            tableCasos,
            any(),
            where: any(named: 'where'),
            whereArgs: any(named: 'whereArgs'),
          ),
        );
        verifyNever(
          () => mockTxn.insert(
            tableCasos,
            any(),
            conflictAlgorithm: any(named: 'conflictAlgorithm'),
          ),
        );
      },
    );
  });

  group('M-04: Integridade de Fotos em AchadoRepository', () {
    test(
      'edição textual sem photo_path não apaga evidência remota já sincronizada',
      () async {
        final mockDbHelper = MockDatabaseHelper();
        final mockDb = MockDatabase();
        final mockTxn = MockTransaction();
        final mockBatch = MockBatch();
        when(() => mockDbHelper.database).thenAnswer((_) async => mockDb);
        when(() => mockDb.transaction<Null>(any())).thenAnswer((inv) async {
          final cb =
              inv.positionalArguments[0] as Future<Null> Function(Transaction);
          return cb(mockTxn);
        });
        when(() => mockTxn.batch()).thenReturn(mockBatch);
        when(
          () => mockBatch.commit(noResult: any(named: 'noResult')),
        ).thenAnswer((_) async => []);

        when(
          () => mockTxn.update(
            any(),
            any(),
            where: any(named: 'where'),
            whereArgs: any(named: 'whereArgs'),
          ),
        ).thenAnswer((_) async => 1);
        when(() => mockTxn.rawUpdate(any(), any())).thenAnswer((_) async => 1);

        when(
          () => mockTxn.query(
            'evidencias_multimidia',
            where: any(named: 'where'),
            whereArgs: any(named: 'whereArgs'),
            orderBy: any(named: 'orderBy'),
          ),
        ).thenAnswer(
          (_) async => [
            {
              'uuid': 'b334e75c-9e90-4f38-921c-80e3f4f4df83',
              'caminho_arquivo_encriptado': null,
              'foto_sincronizada': 1,
              'removido': 0,
              'url_storage': 'https://supabase.co/signed/foto.jpg',
              'chave_storage': 'evidencias/foto.jpg',
              'versao': 1,
            },
          ],
        );

        final achado = Achado(
          uuid: 'a1351e90-d738-47eb-a987-d5ff0a04b3e5',
          casoUuid: 'ce5f2cc1-5965-44ef-86c4-12285b7ed8fe',
          diagramaCasoUuid: '11111111-1111-4111-8111-111111111111',
          diagramaNome: 'FRENTE',
          tipoAchadoId: 'ferimento',
          numeroSequencial: 1,
          posX: 0.5,
          posY: 0.5,
          isInterno: false,
          dadosPreenchidos: const {'size': '3.0'},
          observacoesTexto: 'Texto editado',
          removido: false,
          versao: 2,
          criadoEm: DateTime.utc(2026, 11, 16),
          tamanho: '3.0',
          vistaAnatomica: 'FRENTE',
          localAnatomico: 'Tórax',
        );

        final repo = AchadoRepository(mockDbHelper);
        await repo.insertAchado(achado);

        verifyNever(
          () => mockTxn.rawUpdate(
            any(that: contains('evidencias_multimidia')),
            any(),
          ),
        );
      },
    );

    test(
      'troca de foto cria tombstone com substituida_por e insere registro limpo',
      () async {
        final mockDbHelper = MockDatabaseHelper();
        final mockDb = MockDatabase();
        final mockTxn = MockTransaction();
        final mockBatch = MockBatch();
        when(() => mockDbHelper.database).thenAnswer((_) async => mockDb);
        when(() => mockDb.transaction<Null>(any())).thenAnswer((inv) async {
          final cb =
              inv.positionalArguments[0] as Future<Null> Function(Transaction);
          return cb(mockTxn);
        });
        when(() => mockTxn.batch()).thenReturn(mockBatch);
        when(
          () => mockBatch.commit(noResult: any(named: 'noResult')),
        ).thenAnswer((_) async => []);

        const oldEvUuid = 'b334e75c-9e90-4f38-921c-80e3f4f4df83';
        const newEvUuid = 'd999e75c-9e90-4f38-921c-80e3f4f4df99';
        final tempDir = await Directory.systemTemp.createTemp('m04_photo_');
        addTearDown(() async {
          if (tempDir.existsSync()) {
            await tempDir.delete(recursive: true);
          }
        });
        final newPhotoFile = File('${tempDir.path}/$newEvUuid.jpg');
        await newPhotoFile.writeAsBytes([0xFF, 0xD8, 0xFF, 0xE0], flush: true);
        final newPhotoPath = newPhotoFile.path;

        when(
          () => mockTxn.update(
            any(),
            any(),
            where: any(named: 'where'),
            whereArgs: any(named: 'whereArgs'),
          ),
        ).thenAnswer((_) async => 1);
        when(() => mockTxn.rawUpdate(any(), any())).thenAnswer((_) async => 1);

        when(
          () => mockTxn.insert(
            any(),
            any(),
            conflictAlgorithm: any(named: 'conflictAlgorithm'),
          ),
        ).thenAnswer((_) async => 1);

        when(() => mockTxn.rawUpdate(any(), any())).thenAnswer((_) async => 1);

        when(
          () => mockTxn.query(
            'evidencias_multimidia',
            where: any(named: 'where'),
            whereArgs: any(named: 'whereArgs'),
            orderBy: any(named: 'orderBy'),
          ),
        ).thenAnswer(
          (_) async => [
            {
              'uuid': oldEvUuid,
              'caminho_arquivo_encriptado':
                  '/data/user/0/app/evidencias/$oldEvUuid.jpg',
              'foto_sincronizada': 1,
              'removido': 0,
              'versao': 2,
            },
          ],
        );

        final achado = Achado(
          uuid: 'a1351e90-d738-47eb-a987-d5ff0a04b3e5',
          casoUuid: 'ce5f2cc1-5965-44ef-86c4-12285b7ed8fe',
          diagramaCasoUuid: '11111111-1111-4111-8111-111111111111',
          diagramaNome: 'FRENTE',
          tipoAchadoId: 'ferimento',
          numeroSequencial: 1,
          posX: 0.5,
          posY: 0.5,
          isInterno: false,
          dadosPreenchidos: {'photo_path': newPhotoPath},
          observacoesTexto: 'Obs',
          removido: false,
          versao: 2,
          criadoEm: DateTime.utc(2026, 11, 16),
          tamanho: '2.0',
          vistaAnatomica: 'FRENTE',
          localAnatomico: 'Tórax',
        );

        final repo = AchadoRepository(mockDbHelper);
        await repo.insertAchado(achado);

        verifyInOrder([
          () => mockTxn.insert(
            'evidencias_multimidia',
            any(
              that: allOf([
                containsPair('uuid', newEvUuid),
                containsPair('caminho_arquivo_encriptado', newPhotoPath),
                containsPair('chave_storage', null),
                containsPair('url_storage', null),
                containsPair('hash_arquivo', null),
                containsPair('foto_sincronizada', 0),
                containsPair('removido', 0),
                containsPair('versao', 1),
              ]),
            ),
            conflictAlgorithm: ConflictAlgorithm.replace,
          ),
          () => mockTxn.update(
            'evidencias_multimidia',
            any(
              that: allOf(
                containsPair('removido', 1),
                containsPair('substituida_por', newEvUuid),
                containsPair('versao', 3),
              ),
            ),
            where: 'uuid = ?',
            whereArgs: [oldEvUuid],
          ),
        ]);
      },
    );
  });
}
