import 'package:croqui_forense_mvp/core/enums/sexo_biologico.dart';
import 'package:croqui_forense_mvp/core/utils/json_utils.dart';
import 'package:croqui_forense_mvp/core/utils/protocol_formatter.dart';
import 'package:croqui_forense_mvp/data/models/caso_model.dart';

/// Estrutura imutável com as lacunas extraídas da frase oficial de características de identificação.
class ParsedCaracteristicas {
  /// Sexo biológico canônico (`'Masculino'`, `'Feminino'`, `'Indeterminado'` ou `''`).
  final String sexo;

  /// Raça ou cor informada (vazia quando ausente ou placeholder `XXX`).
  final String raca;

  /// Estado nutricional informado (vazio quando ausente ou placeholder `XXX`).
  final String estadoNutricional;

  /// Idade aparente em anos (vazia quando ausente ou placeholder `XX`).
  final String idadeAparente;

  /// Indica se o texto original seguia o modelo padrão de lacunas (ou estava vazio).
  final bool ehFormatoPadrao;

  /// Cria o resultado estruturado da extração de características.
  const ParsedCaracteristicas({
    required this.sexo,
    required this.raca,
    required this.estadoNutricional,
    required this.idadeAparente,
    required this.ehFormatoPadrao,
  });
}

/// Estrutura imutável com as lacunas extraídas da frase oficial do histórico do caso.
class ParsedHistorico {
  /// Horário do fato (vazio quando ausente ou placeholder `XX`).
  final String hora;

  /// Data do fato por extenso ou formatada (vazia quando ausente ou placeholder `XX de XXX`).
  final String data;

  /// Localidade ou endereço do fato (preserva pontos internos como `Av. Brasil`).
  final String localidade;

  /// Indica se o texto original seguia o modelo padrão de lacunas (ou estava vazio).
  final bool ehFormatoPadrao;

  /// Cria o resultado estruturado da extração do histórico.
  const ParsedHistorico({
    required this.hora,
    required this.data,
    required this.localidade,
    required this.ehFormatoPadrao,
  });
}

/// Módulo profundo de domínio para composição, extração de lacunas e higienização
/// de textos oficiais do laudo pericial cadavérico.
///
/// Centraliza os modelos textuais de histórico, características físicas e campos
/// descritivos para garantir consistência entre formulários, PDF e `LaudoPacote`
/// sem vazamento de placeholders (`XXX` / `XX`).
class LaudoParserService {
  static const List<String> _mesesExtenso = [
    'janeiro',
    'fevereiro',
    'março',
    'abril',
    'maio',
    'junho',
    'julho',
    'agosto',
    'setembro',
    'outubro',
    'novembro',
    'dezembro',
  ];

  static final RegExp _regexCaracteristicas = RegExp(
    r'^Cad[áa]ver do sexo\s+(.+?),\s*ra[çc]a\s+(.+?),\s*estado nutricional\s+(.+?),?\s*e\s+idade aparente\s+(?:de\s+(.+?)\s+anos|n[ãa]o estimada)\.?\s*$',
    caseSensitive: false,
    dotAll: true,
  );

  static final RegExp _regexHistoricoNovo = RegExp(
    r'^Consta em Boletim de Ocorr[êe]ncia.*?que,\s*(?:[àa]s\s+(.+?)\s+horas|em hor[áa]rio n[ãa]o informado),\s*(?:no dia\s+(.+?)|em data n[ãa]o informada),\s*o fato descrito teria ocorrido\s+(?:na localidade conhecida como\s+(.+?)|em localidade n[ãa]o informada)\.?\s*$',
    caseSensitive: false,
    dotAll: true,
  );

  static final RegExp _regexHistoricoLegado = RegExp(
    r'^Consta em Boletim de Ocorr[êe]ncia.*?que\s+[àa]s\s+(.+?)\s+horas\s+do dia\s+(.+?)\.\s*O fato descrito teria ocorrido na localidade conhecida como\s+(.+?)\.?\s*$',
    caseSensitive: false,
    dotAll: true,
  );

  /// Formata uma instância de [DateTime] por extenso em português (ex.: `'10 de dezembro de 2026'`).
  static String formatarDataExtenso(DateTime data) {
    final dia = data.day.toString().padLeft(2, '0');
    final mes = _mesesExtenso[data.month - 1];
    return '$dia de $mes de ${data.year}';
  }

  /// Converte datas `DD/MM/AAAA` ou ISO-8601 para formato por extenso em português.
  static String converterDataParaExtenso(String? raw) {
    if (raw == null || raw.trim().isEmpty) return '';
    final texto = raw.trim();
    final brMatch = RegExp(r'^(\d{2})/(\d{2})/(\d{4})$').firstMatch(texto);
    if (brMatch != null) {
      final d = int.tryParse(brMatch.group(1)!);
      final m = int.tryParse(brMatch.group(2)!);
      final y = int.tryParse(brMatch.group(3)!);
      if (d != null && m != null && y != null && m >= 1 && m <= 12) {
        return '${d.toString().padLeft(2, '0')} de ${_mesesExtenso[m - 1]} de $y';
      }
    }
    final parsed = DateTime.tryParse(texto);
    if (parsed != null) return formatarDataExtenso(parsed);
    return texto;
  }

  static final RegExp _placeholderRegex = RegExp(r'^[xX.\s]+$');

  /// Remove placeholders legados (`XXX`, `XX`, `XX de XXX` ou marcadores de ausência) retornando `''`.
  static String limparPlaceholder(String? raw) {
    if (raw == null) return '';
    final t = raw.trim();
    if (t.isEmpty) return '';
    if (_placeholderRegex.hasMatch(t)) return '';
    if (RegExp(
      r'^xx+\s+de\s+xx+(?:\s+do corrente ano)?$',
      caseSensitive: false,
    ).hasMatch(t)) {
      return '';
    }
    final lower = t.toLowerCase();
    if (lower == 'não informado' ||
        lower == 'nao informado' ||
        lower == 'não informada' ||
        lower == 'nao informada' ||
        lower == 'não estimada' ||
        lower == 'nao estimada') {
      return '';
    }
    return t;
  }

  /// Normaliza uma string de sexo para o rótulo canônico de [SexoBiologico] ou `''`.
  static String normalizarSexo(String? raw) {
    return SexoBiologico.fromString(raw)?.label ?? '';
  }

  /// Extrai as lacunas (`sexo`, `raca`, `estadoNutricional`, `idadeAparente`) da frase de características,
  /// preservando o sexo de casos legados mesmo quando `sexoCaso` estiver vazio.
  static ParsedCaracteristicas extrairCaracteristicas(
    String raw, {
    String? sexoCaso,
    String? sexoIdentificacao,
  }) {
    final texto = raw.trim();
    String sexoResolvido = normalizarSexo(sexoCaso);
    if (sexoResolvido.isEmpty) {
      sexoResolvido = normalizarSexo(sexoIdentificacao);
    }

    if (texto.isEmpty || _placeholderRegex.hasMatch(texto)) {
      return ParsedCaracteristicas(
        sexo: sexoResolvido,
        raca: '',
        estadoNutricional: '',
        idadeAparente: '',
        ehFormatoPadrao: true,
      );
    }

    final match = _regexCaracteristicas.firstMatch(texto);
    if (match == null) {
      return ParsedCaracteristicas(
        sexo: sexoResolvido,
        raca: '',
        estadoNutricional: '',
        idadeAparente: '',
        ehFormatoPadrao: false,
      );
    }

    if (sexoResolvido.isEmpty) {
      sexoResolvido = normalizarSexo(match.group(1));
    }

    return ParsedCaracteristicas(
      sexo: sexoResolvido,
      raca: limparPlaceholder(match.group(2)),
      estadoNutricional: limparPlaceholder(match.group(3)),
      idadeAparente: limparPlaceholder(match.group(4)),
      ehFormatoPadrao: true,
    );
  }

  /// Compõe a frase oficial de características de identificação sem placeholders `XXX`.
  static String comporCaracteristicas({
    required String sexo,
    required String raca,
    required String estadoNutricional,
    required String idadeAparente,
  }) {
    final sexoLimpo = normalizarSexo(sexo);
    final sexoTexto = sexoLimpo.isNotEmpty
        ? sexoLimpo.toLowerCase()
        : 'não informado';

    final racaLimpa = limparPlaceholder(raca);
    final racaTexto = racaLimpa.isNotEmpty ? racaLimpa : 'não informada';

    final nutLimpo = limparPlaceholder(estadoNutricional);
    final nutTexto = nutLimpo.isNotEmpty ? nutLimpo : 'não informado';

    final idadeLimpa = limparPlaceholder(
      idadeAparente,
    ).replaceAll(RegExp(r'\s*anos?\.?$', caseSensitive: false), '').trim();
    final idadeTexto = idadeLimpa.isNotEmpty
        ? 'idade aparente de $idadeLimpa anos'
        : 'idade aparente não estimada';

    return 'Cadáver do sexo $sexoTexto, raça $racaTexto, estado nutricional $nutTexto, e $idadeTexto.';
  }

  /// Extrai as lacunas (`hora`, `data`, `localidade`) da frase do histórico sem truncar abreviações com ponto.
  static ParsedHistorico extrairHistorico(String raw) {
    final texto = raw.trim();
    final matchNovo = _regexHistoricoNovo.firstMatch(texto);
    final matchLegado = matchNovo == null
        ? _regexHistoricoLegado.firstMatch(texto)
        : null;

    if (texto.isNotEmpty &&
        !_placeholderRegex.hasMatch(texto) &&
        matchNovo == null &&
        matchLegado == null) {
      return const ParsedHistorico(
        hora: '',
        data: '',
        localidade: '',
        ehFormatoPadrao: false,
      );
    }

    final m = matchNovo ?? matchLegado;
    final String hora = m != null ? limparPlaceholder(m.group(1)) : '';
    final String data = m != null ? limparPlaceholder(m.group(2)) : '';
    final String local = m != null ? limparPlaceholder(m.group(3)) : '';

    return ParsedHistorico(
      hora: hora,
      data: data,
      localidade: local,
      ehFormatoPadrao: true,
    );
  }

  /// Compõe a frase oficial do histórico do caso com pontuação íntegra e sem placeholders `XX`/`XXX`.
  static String comporHistorico({
    required String numeroBo,
    required String hora,
    required String data,
    required String localidade,
  }) {
    final boLimpo = limparPlaceholder(numeroBo);
    final boTrecho = boLimpo.isNotEmpty
        ? 'de número $boLimpo'
        : 'não informado';

    final horaLimpa = limparPlaceholder(
      hora,
    ).replaceAll(RegExp(r'\s*horas?\.?$', caseSensitive: false), '').trim();
    final horaTrecho = horaLimpa.isNotEmpty
        ? 'às $horaLimpa horas'
        : 'em horário não informado';

    final dataLimpa = limparPlaceholder(data);
    final dataTrecho = dataLimpa.isNotEmpty
        ? 'no dia $dataLimpa'
        : 'em data não informada';

    final localLimpo = limparPlaceholder(
      localidade,
    ).replaceAll(RegExp(r'\.+$'), '').trim();
    final localTrecho = localLimpo.isNotEmpty
        ? 'na localidade conhecida como $localLimpo'
        : 'em localidade não informada';

    return 'Consta em Boletim de Ocorrência $boTrecho que, $horaTrecho, $dataTrecho, o fato descrito teria ocorrido $localTrecho.';
  }

  /// Resolve o número oficial do laudo (CD ou fallback de Requisição) formatado e sem placeholders `XXX`.
  static String resolverNumeroLaudoCd(Caso caso) {
    if (caso.numeroLaudoExterno != null &&
        limparPlaceholder(caso.numeroLaudoExterno).isNotEmpty) {
      return formatarRequisicao(caso.numeroLaudoExterno);
    }
    if (limparPlaceholder(caso.numeroRequisicao).isNotEmpty) {
      return formatarRequisicao(caso.numeroRequisicao);
    }
    return 'Não informado';
  }

  /// Higieniza qualquer campo textual do laudo, substituindo vazio ou `XXX` pelo [padrao] informado.
  static String resolverTextoLaudo(
    String? raw, {
    String padrao = 'Não informado',
  }) {
    final limpo = limparPlaceholder(raw);
    return limpo.isNotEmpty ? limpo : padrao;
  }

  /// Resolve o texto final do histórico de um [Caso] para renderização em PDF ou `LaudoPacote`.
  static String resolverHistoricoCaso(Caso caso) {
    final raw = caso.dadosLaudo.identificacao.historico.trim();
    final extraido = extrairHistorico(raw);
    if (!extraido.ehFormatoPadrao) {
      return raw;
    }
    return comporHistorico(
      numeroBo: caso.numeroBo,
      hora: extraido.hora,
      data: extraido.data,
      localidade: extraido.localidade,
    );
  }

  /// Atualiza menções de sexo biológico em um texto livre de características físicas.
  static String atualizarSexoEmTextoLivre(String textoAtual, String novoSexo) {
    if (novoSexo == 'Feminino') {
      return textoAtual.replaceAll(
        RegExp(r'sexo masculino', caseSensitive: false),
        'sexo feminino',
      );
    }
    if (novoSexo == 'Masculino') {
      return textoAtual.replaceAll(
        RegExp(r'sexo feminino', caseSensitive: false),
        'sexo masculino',
      );
    }
    return textoAtual;
  }

  /// Resolve o texto final das características de identificação de um [Caso] para PDF ou `LaudoPacote`.
  static String resolverCaracteristicasCaso(Caso caso) {
    final raw = caso.dadosLaudo.caracteristicas.identificacao.trim();
    final extraido = extrairCaracteristicas(
      raw,
      sexoCaso: caso.sexoBiologicoEstimado,
      sexoIdentificacao: caso.dadosLaudo.identificacao.sexo,
    );
    if (!extraido.ehFormatoPadrao) {
      return raw;
    }
    return comporCaracteristicas(
      sexo: extraido.sexo,
      raca: extraido.raca,
      estadoNutricional: extraido.estadoNutricional,
      idadeAparente: extraido.idadeAparente,
    );
  }

  /// Altera o sexo biológico do examinado na estrutura bruta de dados do laudo pericial.
  Map<String, dynamic> alterarSexoExaminado({
    required Map<String, dynamic> dadosLaudo,
    required String novoSexo,
  }) {
    final novosDados = deepCopyMap(dadosLaudo);
    final identificacao = _mapOrEmpty(novosDados['identificacao']);
    identificacao['sexo'] = novoSexo;
    novosDados['identificacao'] = identificacao;

    final caracteristicas = _mapOrEmpty(novosDados['caracteristicas']);
    final atual = caracteristicas['identificacao']?.toString() ?? '';
    final extraido = extrairCaracteristicas(atual, sexoCaso: novoSexo);
    if (extraido.ehFormatoPadrao) {
      caracteristicas['identificacao'] = comporCaracteristicas(
        sexo: novoSexo,
        raca: extraido.raca,
        estadoNutricional: extraido.estadoNutricional,
        idadeAparente: extraido.idadeAparente,
      );
    }
    caracteristicas['sexo'] = novoSexo;
    novosDados['caracteristicas'] = caracteristicas;
    return novosDados;
  }

  /// Recupera o sexo biológico normalizado do examinado a partir da estrutura do laudo.
  String obterSexoExaminado(Map<String, dynamic> dadosLaudo) {
    final identificacao = _mapOrEmpty(dadosLaudo['identificacao']);
    final caracteristicas = _mapOrEmpty(dadosLaudo['caracteristicas']);
    final resolvido = normalizarSexo(identificacao['sexo']?.toString());
    if (resolvido.isNotEmpty) return resolvido;
    final estruturado = normalizarSexo(caracteristicas['sexo']?.toString());
    if (estruturado.isNotEmpty) return estruturado;
    final extraido = extrairCaracteristicas(
      caracteristicas['identificacao']?.toString() ?? '',
    );
    return extraido.sexo.isNotEmpty ? extraido.sexo : 'Indeterminado';
  }

  Map<String, dynamic> _mapOrEmpty(dynamic value) =>
      value is Map ? Map<String, dynamic>.from(value) : <String, dynamic>{};
}
