import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

final RegExp _canonicalUuidRegex = RegExp(
  r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
);

/// Verifica se [value] é um UUID canônico válido (36 caracteres hexadecimais com hifens).
bool isValidUuid(String? value) {
  if (value == null || value.trim().isEmpty) return false;
  return _canonicalUuidRegex.hasMatch(value.trim());
}

/// Extrai o nome base sem extensão de [filePath] caso seja um UUID canônico válido;
/// caso contrário, gera um novo UUID v4.
String extractValidUuidOrGenerate(String? filePath) {
  if (filePath != null &&
      filePath.trim().isNotEmpty &&
      !filePath.trim().startsWith('http://') &&
      !filePath.trim().startsWith('https://')) {
    final candidate = p.basenameWithoutExtension(filePath.trim());
    if (isValidUuid(candidate)) {
      return candidate.toLowerCase();
    }
  }
  return const Uuid().v4();
}

/// Gera um UUID determinístico com a mesma representação V4 usada pelo app.
String deterministicUuidV4(String namespace, String name) {
  final cleanNs = namespace.trim().toLowerCase();
  final cleanName = name.trim();
  if (cleanNs.isEmpty || cleanName.isEmpty) return '';

  try {
    final uuidV5 = const Uuid().v5(cleanNs, cleanName);
    return '${uuidV5.substring(0, 14)}4${uuidV5.substring(15, 19)}a${uuidV5.substring(20)}';
  } catch (_) {
    return '';
  }
}

/// Gera um UUIDv5 determinístico puro usando Namespace.url.
String deterministicUuidV5(String sourceUuid, String namespaceName) {
  const uuid = Uuid();
  try {
    return uuid.v5(
      Namespace.url.value,
      '${sourceUuid.trim().toLowerCase()}-${namespaceName.trim().toLowerCase()}',
    );
  } catch (e) {
    return uuid.v4(); // Fallback seguro
  }
}
