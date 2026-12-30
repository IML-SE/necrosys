/// Classificação oficial de raça/cor segundo o padrão IBGE para uso interno no app.
///
/// Serializado para o backend e PDF como [label] em texto simples.
enum RacaCor {
  /// Raça/cor Branca.
  branca('Branca'),

  /// Raça/cor Preta.
  preta('Preta'),

  /// Raça/cor Parda.
  parda('Parda'),

  /// Raça/cor Amarela.
  amarela('Amarela'),

  /// Raça/cor Indígena.
  indigena('Indígena'),

  /// Raça/cor não informada ou ignorada.
  naoInformada('Não informada');

  /// Rótulo textual persistido e exibido no laudo.
  final String label;

  const RacaCor(this.label);

  /// Lista ordenada de rótulos oficiais para seletores de UI.
  static List<String> get opcoesLabels =>
      values.map((e) => e.label).toList(growable: false);

  /// Converte um texto livre ou persistido para o [RacaCor] correspondente.
  static RacaCor? fromString(String? raw) {
    final normalized = raw?.trim().toLowerCase() ?? '';
    if (normalized.isEmpty) return null;
    if (normalized.startsWith('branc')) return RacaCor.branca;
    if (normalized.startsWith('pret') || normalized.startsWith('negr')) {
      return RacaCor.preta;
    }
    if (normalized.startsWith('pard')) return RacaCor.parda;
    if (normalized.startsWith('amarel')) return RacaCor.amarela;
    if (normalized.startsWith('indig') || normalized.startsWith('indíg')) {
      return RacaCor.indigena;
    }
    if (normalized.contains('nao inform') ||
        normalized.contains('não inform') ||
        normalized.contains('ignorad')) {
      return RacaCor.naoInformada;
    }
    return null;
  }
}

