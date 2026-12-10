import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';
import 'package:croqui_forense_mvp/data/local/database_helper.dart';
import 'package:croqui_forense_mvp/data/models/achado_model.dart';
import 'package:croqui_forense_mvp/core/utils/storage_path_helper.dart';
import 'package:croqui_forense_mvp/core/utils/uuid_helper.dart';

/// Repositório especializado na persistência relacional de lesões corporais e achados periciais ([Achado]) no SQLite criptografado (SQLCipher).
///
/// Gerencia o ciclo de vida das marcações do croqui digital, garantindo que cada achado
/// esteja estritamente vinculado ao laudo ([Caso]) via chave estrangeira UUID (`caso_uuid`).
/// Coordena a criação e atualização de registros na tabela `evidencias_multimidia` e assegura
/// que qualquer modificação marque o laudo pai como pendente de sincronização (`is_draft_synced = 0`).
class AchadoRepository {
  final DatabaseHelper _dbHelper;

  AchadoRepository(this._dbHelper);

  Future<Database> get _db async => _dbHelper.database;

  /// Insere ou atualiza um [Achado] no banco local de forma transacional.
  ///
  /// Executa três operações atômicas:
  /// 1. Upsert do registro na tabela `achados`.
  /// 2. Sincronização da fotografia da lesão na tabela `evidencias_multimidia` via [_garantirEvidencia].
  /// 3. Atualização do laudo pai ([Caso]) com `is_draft_synced = 0` para agendamento de push.
  ///
  /// Throws [Exception] em caso de falha de persistência no SQLite.
  Future<void> insertAchado(Achado achado) async {
    final db = await _db;
    try {
      await db.transaction((txn) async {
        final rowsAffected = await txn.update(
          'achados',
          achado.toMap(),
          where: 'uuid = ?',
          whereArgs: [achado.uuid],
        );
        if (rowsAffected == 0) {
          await txn.insert(
            'achados',
            achado.toMap(),
            conflictAlgorithm: ConflictAlgorithm.ignore,
          );
        }
        await _garantirEvidencia(txn, achado);
        await _marcarCasoPendenteSync(txn, achado.casoUuid);
      });
    } catch (e) {
      throw Exception('Erro de persistência ao inserir achado: $e');
    }
  }

  /// Verifica se o laudo pai ([casoUuid]) possui status `FINALIZADO` no SQLite.
  ///
  /// Utilizado como trava de segurança jurídica para impedir alterações retroativas
  /// em laudos já concluídos formalmente pelo perito.
  Future<bool> isCasoFinalizado(String casoUuid) async {
    final db = await _db;
    final res = await db.query(
      'casos',
      columns: ['status'],
      where: 'uuid = ? AND removido = 0',
      whereArgs: [casoUuid],
      limit: 1,
    );
    if (res.isEmpty) return false;
    final statusStr = res.first['status']?.toString().toUpperCase() ?? '';
    return statusStr == 'FINALIZADO';
  }

  /// Recupera um [Achado] específico pelo seu [uuid], hidratando seus atributos balísticos vinculados.
  Future<Achado?> getAchadoByUuid(String uuid) async {
    final db = await _db;
    final res = await db.query(
      'achados',
      where: 'uuid = ? AND removido = 0',
      whereArgs: [uuid],
      limit: 1,
    );
    if (res.isEmpty) return null;
    var achado = Achado.fromMap(res.first);

    final hasBalistica =
        (achado.tipoFerimento != null && achado.tipoFerimento!.isNotEmpty) ||
        (achado.tipoObjeto != null && achado.tipoObjeto!.isNotEmpty) ||
        (achado.numeroLacre != null && achado.numeroLacre!.isNotEmpty) ||
        (achado.comentarioAdicional != null &&
            achado.comentarioAdicional!.isNotEmpty);

    if (!hasBalistica) {
      final detId = deterministicUuidV5(achado.uuid, 'balistica').toLowerCase();
      final legacyDetId = deterministicUuidV4(
        achado.uuid,
        'balistica',
      ).toLowerCase();
      final achadoUuidLower = achado.uuid.trim().toLowerCase();

      final balisticasRows = await db.rawQuery(
        '''
        SELECT * FROM balisticas 
        WHERE LOWER(TRIM(id)) = ? 
           OR LOWER(TRIM(id)) = ? 
           OR LOWER(TRIM(id)) = ? 
           OR LOWER(TRIM(exame_id)) = ?
        LIMIT 1
        ''',
        [detId, legacyDetId, achadoUuidLower, achadoUuidLower],
      );

      if (balisticasRows.isNotEmpty) {
        final bRow = balisticasRows.first;
        achado = achado.copyWith(
          tipoFerimento:
              bRow['tipo_ferimento']?.toString() ?? achado.tipoFerimento,
          tipoObjeto: bRow['tipo_objeto']?.toString() ?? achado.tipoObjeto,
          numeroLacre: bRow['numero_lacre']?.toString() ?? achado.numeroLacre,
          comentarioAdicional:
              bRow['comentario_adicional']?.toString() ??
              achado.comentarioAdicional,
        );
      }
    }

    return achado;
  }

  /// Atualiza os dados de um [Achado] existente no banco local.
  ///
  /// Garante que a alteração seja rejeitada caso o laudo vinculado já esteja com status `FINALIZADO`.
  /// Sincroniza a evidência fotográfica e marca o caso pai como pendente de sincronização.
  ///
  /// Throws [Exception] caso o achado não seja encontrado ou o laudo esteja finalizado.
  Future<void> updateAchado(Achado achado) async {
    final db = await _db;
    try {
      await db.transaction((txn) async {
        final rowsAffected = await txn.update(
          'achados',
          achado.toMap(),
          where:
              "uuid = ? AND caso_uuid IN (SELECT uuid FROM casos WHERE UPPER(status) != 'FINALIZADO')",
          whereArgs: [achado.uuid],
        );
        debugPrint(
          '[AchadoRepository] updateAchado ${achado.uuid}: $rowsAffected row(s) affected',
        );
        if (rowsAffected == 0) {
          throw Exception(
            'Achado ${achado.uuid} não encontrado no banco ou laudo finalizado.',
          );
        }
        await _garantirEvidencia(txn, achado);
        await _marcarCasoPendenteSync(txn, achado.casoUuid);
      });
    } catch (e) {
      throw Exception('Erro de persistência ao atualizar achado: $e');
    }
  }

  /// Sincroniza a fotografia associada ao [achado] na tabela `evidencias_multimidia`.
  ///
  /// - Se a foto for removida do achado, marca o registro correspondente como `removido = 1`.
  /// - Se for uma foto inédita, insere o registro com `foto_sincronizada = 0`.
  /// - Se o caminho físico foi alterado por um novo arquivo local, gera novo UUID e redefine a sincronização pendente.
  Future<void> _garantirEvidencia(DatabaseExecutor db, Achado achado) async {
    final photo = achado.photoPath?.trim();
    final bool explicitlyRemoved =
        achado.dadosPreenchidos['_photo_removed'] == true;
    final nowIso = DateTime.now().toUtc().toIso8601String();

    final List<Map<String, dynamic>> rows = await db.query(
      'evidencias_multimidia',
      where: 'achado_uuid = ?',
      whereArgs: [achado.uuid],
      orderBy: 'removido ASC, criado_em DESC',
    );

    if (photo == null || photo.isEmpty) {
      if (rows.isEmpty) return;
      final existing = rows.first;
      final existingLocalPath = existing['caminho_arquivo_encriptado']
          ?.toString();
      final bool isRemoteOnlySynced =
          (existingLocalPath == null || existingLocalPath.trim().isEmpty) &&
          existing['foto_sincronizada'] == 1 &&
          (existing['chave_storage'] != null ||
              existing['url_storage'] != null);

      if (isRemoteOnlySynced && !explicitlyRemoved) {
        return;
      }

      await db.rawUpdate(
        '''
        UPDATE evidencias_multimidia
           SET removido = 1,
               versao = COALESCE(versao, 1) + 1,
               atualizado_em = ?
         WHERE achado_uuid = ?
           AND removido = 0
        ''',
        [nowIso, achado.uuid],
      );
      await _marcarCasoPendenteSync(db, achado.casoUuid);
      return;
    }

    final bool isRemoteOrForeignPath =
        StoragePathHelper.isRemoteKeyOrUrl(photo) || !File(photo).existsSync();

    if (rows.isEmpty) {
      final derivedUuid = extractValidUuidOrGenerate(photo);
      await db.insert('evidencias_multimidia', {
        'uuid': derivedUuid,
        'caso_uuid': achado.casoUuid,
        'achado_uuid': achado.uuid,
        'tipo': 'ACHADO',
        'caminho_arquivo_encriptado': photo,
        'foto_sincronizada': 0,
        'removido': 0,
        'versao': 1,
        'criado_em': nowIso,
        'atualizado_em': nowIso,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
      await _marcarCasoPendenteSync(db, achado.casoUuid);
    } else {
      final existing = rows.first;
      final existingUuid = existing['uuid']?.toString() ?? '';
      final existingPath = existing['caminho_arquivo_encriptado']?.toString();
      final wasRemoved = existing['removido'] == 1;
      final wasSynced = existing['foto_sincronizada'] == 1;
      final int existingVersao = (existing['versao'] as int?) ?? 1;

      if (wasSynced && !wasRemoved && isRemoteOrForeignPath) {
        return;
      }

      if (existingPath != photo || wasRemoved) {
        final newUuid = extractValidUuidOrGenerate(photo);

        if (existingPath != photo &&
            existingUuid.isNotEmpty &&
            existingUuid != newUuid) {
          // Insere primeiro o novo registro para satisfazer a FK
          // `FOREIGN KEY (substituida_por) REFERENCES evidencias_multimidia(uuid)`.
          await db.insert('evidencias_multimidia', {
            'uuid': newUuid,
            'caso_uuid': achado.casoUuid,
            'achado_uuid': achado.uuid,
            'tipo': 'ACHADO',
            'caminho_arquivo_encriptado': photo,
            'chave_storage': null,
            'url_storage': null,
            'hash_arquivo': null,
            'foto_sincronizada': 0,
            'removido': 0,
            'versao': 1,
            'criado_em': nowIso,
            'atualizado_em': nowIso,
          }, conflictAlgorithm: ConflictAlgorithm.replace);
          await db.update(
            'evidencias_multimidia',
            {
              'removido': 1,
              'substituida_por': newUuid,
              'versao': existingVersao + 1,
              'atualizado_em': nowIso,
            },
            where: 'uuid = ?',
            whereArgs: [existingUuid],
          );
        } else {
          await db.update(
            'evidencias_multimidia',
            {
              'uuid': existingPath == photo && existingUuid.isNotEmpty
                  ? existingUuid
                  : newUuid,
              'caminho_arquivo_encriptado': photo,
              if (existingPath != photo) 'chave_storage': null,
              if (existingPath != photo) 'url_storage': null,
              if (existingPath != photo) 'hash_arquivo': null,
              'removido': 0,
              'foto_sincronizada': existingPath == photo
                  ? existing['foto_sincronizada']
                  : 0,
              'versao': existingVersao + 1,
              'atualizado_em': nowIso,
            },
            where: existingUuid.isNotEmpty ? 'uuid = ?' : 'achado_uuid = ?',
            whereArgs: [existingUuid.isNotEmpty ? existingUuid : achado.uuid],
          );
        }
        await _marcarCasoPendenteSync(db, achado.casoUuid);
      }
    }
  }

  /// Executa a exclusão lógica (`removido = 1`) de um [Achado] no SQLite e remarca o laudo como pendente de sync.
  ///
  /// Throws [Exception] caso o laudo vinculado esteja finalizado ou ocorra falha no banco.
  Future<void> deleteAchado(String uuid) async {
    final achado = await getAchadoByUuid(uuid);
    final db = await _db;
    try {
      await db.transaction((txn) async {
        await txn.rawUpdate(
          "UPDATE achados SET removido = 1 WHERE uuid = ? AND caso_uuid IN (SELECT uuid FROM casos WHERE UPPER(status) != 'FINALIZADO')",
          [uuid],
        );
        await txn.update(
          'evidencias_multimidia',
          {
            'removido': 1,
            'atualizado_em': DateTime.now().toUtc().toIso8601String(),
          },
          where: 'achado_uuid = ?',
          whereArgs: [uuid],
        );
        final detBalisticaIdV5 = deterministicUuidV5(
          uuid,
          'balistica',
        ).toLowerCase();
        final detBalisticaIdV4 = deterministicUuidV4(
          uuid,
          'balistica',
        ).toLowerCase();
        final cleanAchadoUuid = uuid.trim().toLowerCase();
        await txn.delete(
          'balisticas',
          where: 'LOWER(id) = ? OR LOWER(id) = ? OR LOWER(achado_uuid) = ?',
          whereArgs: [detBalisticaIdV5, detBalisticaIdV4, cleanAchadoUuid],
        );
        if (achado != null) {
          await _marcarCasoPendenteSync(txn, achado.casoUuid);
        }
      });
    } catch (e) {
      throw Exception('Erro de persistência ao remover achado: $e');
    }
  }

  /// Auxiliar que redefine `is_draft_synced = 0` no laudo pai identificado por [casoUuid].
  Future<void> _marcarCasoPendenteSync(
    DatabaseExecutor db,
    String casoUuid,
  ) async {
    await db.rawUpdate(
      '''
      UPDATE casos
         SET is_draft_synced = 0,
             atualizado_em   = ?
       WHERE uuid     = ?
         AND removido = 0
      ''',
      [DateTime.now().toUtc().toIso8601String(), casoUuid],
    );
  }

  /// Retorna a lista de todos os achados ativos (`removido = 0`) vinculados a um laudo ([casoUuid]), hidratando balísticas.
  Future<List<Achado>> getAchadosPorCaso(String casoUuid) async {
    final db = await _db;
    final result = await db.query(
      'achados',
      where: 'caso_uuid = ? AND removido = 0',
      whereArgs: [casoUuid],
      orderBy: 'criado_em DESC',
    );
    final achados = result.map((m) => Achado.fromMap(m)).toList();

    final balisticasRows = await db.rawQuery(
      '''
      SELECT * FROM balisticas 
      WHERE exame_id = ? 
         OR exame_id IN (SELECT uuid FROM achados WHERE caso_uuid = ?)
      ''',
      [casoUuid, casoUuid],
    );

    if (balisticasRows.isEmpty) {
      return achados;
    }

    final Map<String, Map<String, dynamic>> balisticaById = {
      for (final r in balisticasRows)
        if (r['id'] != null) r['id'].toString().trim().toLowerCase(): r,
    };

    return achados.map((achado) {
      final hasBalistica =
          (achado.tipoFerimento != null && achado.tipoFerimento!.isNotEmpty) ||
          (achado.tipoObjeto != null && achado.tipoObjeto!.isNotEmpty) ||
          (achado.numeroLacre != null && achado.numeroLacre!.isNotEmpty) ||
          (achado.comentarioAdicional != null &&
              achado.comentarioAdicional!.isNotEmpty);

      if (hasBalistica) return achado;

      final detId = deterministicUuidV5(achado.uuid, 'balistica').toLowerCase();
      final legacyDetId = deterministicUuidV4(
        achado.uuid,
        'balistica',
      ).toLowerCase();
      final achadoUuidLower = achado.uuid.trim().toLowerCase();
      final bRow =
          (detId.isNotEmpty ? balisticaById[detId] : null) ??
          (legacyDetId.isNotEmpty ? balisticaById[legacyDetId] : null) ??
          balisticaById[achadoUuidLower] ??
          balisticasRows
              .where(
                (r) =>
                    r['exame_id']?.toString().trim().toLowerCase() ==
                    achadoUuidLower,
              )
              .firstOrNull;

      if (bRow != null) {
        return achado.copyWith(
          tipoFerimento:
              bRow['tipo_ferimento']?.toString() ?? achado.tipoFerimento,
          tipoObjeto: bRow['tipo_objeto']?.toString() ?? achado.tipoObjeto,
          numeroLacre: bRow['numero_lacre']?.toString() ?? achado.numeroLacre,
          comentarioAdicional:
              bRow['comentario_adicional']?.toString() ??
              achado.comentarioAdicional,
        );
      }
      return achado;
    }).toList();
  }

  /// Recupera especificamente os orifícios de entrada de FAF cadastrados no laudo para correlação de trajetória balística.
  Future<List<Achado>> getAchadosDeEntradaPorCaso(String casoUuid) async {
    final db = await _db;
    final result = await db.query(
      'achados',
      where:
          r"caso_uuid = ? AND removido = 0 AND ("
          r"json_extract(dados_preenchidos_json, '$.dados_dinamicos_json.tipo_orificio') = 'Entrada' "
          r"OR json_extract(dados_preenchidos_json, '$.dados_dinamicos_json.tipo_ferimento') = 'Entrada' "
          r"OR json_extract(dados_preenchidos_json, '$.tipo_orificio') = 'Entrada' "
          r"OR json_extract(dados_preenchidos_json, '$.dynamicFields.tipo_orificio') = 'Entrada' "
          r"OR tipo_ferimento = 'Entrada' "
          r"OR tipo_ferimento = 'entrada' "
          r"OR dados_preenchidos_json LIKE '%tipo_orificio%Entrada%' "
          r"OR dados_preenchidos_json LIKE '%tipo_ferimento%Entrada%' "
          r")",
      whereArgs: [casoUuid],
      orderBy: 'numero_sequencial ASC',
    );
    return result.map((m) => Achado.fromMap(m)).toList();
  }
}
