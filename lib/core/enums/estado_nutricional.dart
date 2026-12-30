/// Classificação tipada de estado nutricional para uso interno no app.
///
/// Serializado para o backend e PDF como [label] em texto simples.
enum EstadoNutricional {
  /// Estado nutricional eutrófico (adequado).
  eutrofico('Eutrófico'),

  /// Estado nutricional desnutrido / emagrecido.
  desnutrido('Desnutrido'),

  /// Estado nutricional em sobrepeso.
  sobrepeso('Sobrepeso'),

  /// Estado nutricional obeso.
  obeso('Obeso'),

  /// Estado nutricional não informado.
  naoInformado('Não informado');

  /// Rótulo textual persistido e exibido no laudo.
  final String label;

  const EstadoNutricional(this.label);

  /// Lista ordenada de rótulos para seletores de UI.
  static List<String> get opcoesLabels =>
      values.map((e) => e.label).toList(growable: false);

  /// Converte um texto livre ou persistido para o [EstadoNutricional] correspondente.
  static EstadoNutricional? fromString(String? raw) {
    final normalized = raw?.trim().toLowerCase() ?? '';
    if (normalized.isEmpty) return null;
    if (normalized.startsWith('eutr') ||
        normalized.startsWith('regular') ||
        normalized.startsWith('bom') ||
        normalized.startsWith('normal')) {
      return EstadoNutricional.eutrofico;
    }
    if (normalized.startsWith('desnutr') ||
        normalized.startsWith('emagrec') ||
        normalized.startsWith('caqu')) {
      return EstadoNutricional.desnutrido;
    }
    if (normalized.startsWith('sobrepes')) return EstadoNutricional.sobrepeso;
    if (normalized.startsWith('obes')) return EstadoNutricional.obeso;
    if (normalized.contains('nao inform') ||
        normalized.contains('não inform') ||
        normalized.contains('ignorad')) {
      return EstadoNutricional.naoInformado;
    }
    return null;
  }
}

