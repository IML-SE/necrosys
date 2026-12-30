/// Representa o sexo biológico estimado/identificado do examinado no laudo pericial.
enum SexoBiologico {
  /// Sexo biológico masculino.
  masculino('Masculino'),

  /// Sexo biológico feminino.
  feminino('Feminino'),

  /// Sexo biológico indeterminado.
  indeterminado('Indeterminado');

  /// Rótulo canônico persistido em SQLite/JSON e exibido na interface.
  final String label;

  const SexoBiologico(this.label);

  /// Lista imutável de rótulos canônicos para dropdowns e validações.
  static const List<String> opcoesLabels = [
    'Masculino',
    'Feminino',
    'Indeterminado',
  ];

  /// Converte uma string (incluindo abreviações legadas `'M'`/`'F'` e case-insensitive) para [SexoBiologico].
  ///
  /// Retorna `null` para valores vazios, nulos, desconhecidos ou placeholders (`XXX`).
  static SexoBiologico? fromString(String? raw) {
    if (raw == null) return null;
    final t = raw.trim().toLowerCase();
    if (t.isEmpty || RegExp(r'^[x.\s]+$').hasMatch(t)) return null;
    if (t == 'masculino' || t == 'm') return SexoBiologico.masculino;
    if (t == 'feminino' || t == 'f') return SexoBiologico.feminino;
    if (t == 'indeterminado') return SexoBiologico.indeterminado;
    return null;
  }
}
