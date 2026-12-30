import 'package:flutter/material.dart';
import 'package:croqui_forense_mvp/domain/services/laudo_parser_service.dart';

/// Controlador reutilizável de estado para as frases pré-prontas com lacunas inline
/// (Histórico do Caso e Características de Identificação) e alternância para texto corrido.
///
/// Escuta [boCtrl] e [sexoCtrl] fornecidos pelo formulário pai sem assumir posse de seu
/// ciclo de vida (apenas remove listeners no [dispose], sem descartá-los).
class LaudoLacunasController {
  final TextEditingController _boCtrl;
  final TextEditingController _sexoCtrl;

  /// Controlador com o texto completo consolidado do histórico do caso.
  late final TextEditingController historicoCtrl;

  /// Controlador da lacuna de horário do fato no histórico.
  late final TextEditingController histHoraCtrl;

  /// Controlador da lacuna de data do fato no histórico.
  late final TextEditingController histDataCtrl;

  /// Controlador da lacuna de localidade do fato no histórico.
  late final TextEditingController histLocalidadeCtrl;

  /// Indica se o histórico está em modo de texto corrido (`true`) ou lacunas (`false`).
  bool historicoModoLivre = false;

  /// Controlador com o texto completo consolidado das características de identificação.
  late final TextEditingController caracteristicasCtrl;

  /// Controlador da lacuna de raça/cor nas características.
  late final TextEditingController caracRacaCtrl;

  /// Controlador da lacuna de estado nutricional nas características.
  late final TextEditingController caracNutricionalCtrl;

  /// Controlador da lacuna de idade aparente (em anos) nas características.
  late final TextEditingController caracIdadeCtrl;

  /// Indica se as características estão em modo de texto corrido (`true`) ou lacunas (`false`).
  bool caracteristicasModoLivre = false;

  /// Inicializa os controladores de lacunas a partir dos textos iniciais e dos controladores externos [boCtrl] e [sexoCtrl].
  LaudoLacunasController({
    required TextEditingController boCtrl,
    required TextEditingController sexoCtrl,
    String historicoInicial = '',
    String caracteristicasInicial = '',
    String? sexoCasoFallback,
    String? sexoIdentificacaoFallback,
  }) : _boCtrl = boCtrl,
       _sexoCtrl = sexoCtrl {
    final parsedCarac = LaudoParserService.extrairCaracteristicas(
      caracteristicasInicial,
      sexoCaso: sexoCasoFallback ?? sexoCtrl.text,
      sexoIdentificacao: sexoIdentificacaoFallback,
    );
    if (parsedCarac.sexo.isNotEmpty && _sexoCtrl.text.trim().isEmpty) {
      _sexoCtrl.text = parsedCarac.sexo;
    }

    final parsedHist = LaudoParserService.extrairHistorico(historicoInicial);
    historicoModoLivre = !parsedHist.ehFormatoPadrao;
    histHoraCtrl = TextEditingController(text: parsedHist.hora);
    histDataCtrl = TextEditingController(text: parsedHist.data);
    histLocalidadeCtrl = TextEditingController(text: parsedHist.localidade);
    historicoCtrl = TextEditingController(text: historicoInicial.trim());
    if (!historicoModoLivre) {
      atualizarFraseHistorico();
    }

    caracteristicasModoLivre = !parsedCarac.ehFormatoPadrao;
    caracRacaCtrl = TextEditingController(text: parsedCarac.raca);
    caracNutricionalCtrl = TextEditingController(
      text: parsedCarac.estadoNutricional,
    );
    caracIdadeCtrl = TextEditingController(text: parsedCarac.idadeAparente);
    caracteristicasCtrl = TextEditingController(
      text: caracteristicasInicial.trim(),
    );
    if (!caracteristicasModoLivre) {
      atualizarFraseCaracteristicas();
    }

    histHoraCtrl.addListener(atualizarFraseHistorico);
    histDataCtrl.addListener(atualizarFraseHistorico);
    histLocalidadeCtrl.addListener(atualizarFraseHistorico);
    _boCtrl.addListener(atualizarFraseHistorico);

    caracRacaCtrl.addListener(atualizarFraseCaracteristicas);
    caracNutricionalCtrl.addListener(atualizarFraseCaracteristicas);
    caracIdadeCtrl.addListener(atualizarFraseCaracteristicas);
    _sexoCtrl.addListener(atualizarFraseCaracteristicas);
  }

  /// Reconstrói automaticamente a frase oficial do histórico a partir das lacunas preenchidas.
  void atualizarFraseHistorico() {
    if (historicoModoLivre) return;
    final novaFrase = LaudoParserService.comporHistorico(
      numeroBo: _boCtrl.text,
      hora: histHoraCtrl.text,
      data: histDataCtrl.text,
      localidade: histLocalidadeCtrl.text,
    );
    if (historicoCtrl.text != novaFrase) {
      historicoCtrl.text = novaFrase;
    }
  }

  /// Alterna entre o modelo de lacunas (`false`) e a edição em texto corrido (`true`) do histórico.
  void setHistoricoModoLivre(bool livre) {
    if (livre) {
      atualizarFraseHistorico();
      historicoModoLivre = true;
    } else {
      final extraido = LaudoParserService.extrairHistorico(historicoCtrl.text);
      if (extraido.ehFormatoPadrao) {
        histHoraCtrl.text = extraido.hora;
        histDataCtrl.text = extraido.data;
        histLocalidadeCtrl.text = extraido.localidade;
      }
      historicoModoLivre = false;
      atualizarFraseHistorico();
    }
  }

  /// Reconstrói automaticamente a frase oficial de características de identificação a partir das lacunas.
  void atualizarFraseCaracteristicas() {
    if (caracteristicasModoLivre) return;
    final novaFrase = LaudoParserService.comporCaracteristicas(
      sexo: _sexoCtrl.text,
      raca: caracRacaCtrl.text,
      estadoNutricional: caracNutricionalCtrl.text,
      idadeAparente: caracIdadeCtrl.text,
    );
    if (caracteristicasCtrl.text != novaFrase) {
      caracteristicasCtrl.text = novaFrase;
    }
  }

  /// Alterna entre o modelo de lacunas (`false`) e a edição em texto corrido (`true`) das características.
  void setCaracteristicasModoLivre(bool livre) {
    if (livre) {
      atualizarFraseCaracteristicas();
      caracteristicasModoLivre = true;
    } else {
      final extraido = LaudoParserService.extrairCaracteristicas(
        caracteristicasCtrl.text,
        sexoCaso: _sexoCtrl.text,
      );
      if (extraido.ehFormatoPadrao) {
        if (extraido.sexo.isNotEmpty) {
          _sexoCtrl.text = extraido.sexo;
        }
        caracRacaCtrl.text = extraido.raca;
        caracNutricionalCtrl.text = extraido.estadoNutricional;
        caracIdadeCtrl.text = extraido.idadeAparente;
      }
      caracteristicasModoLivre = false;
      atualizarFraseCaracteristicas();
    }
  }

  /// Remove listeners dos controladores externos e descarta apenas os controladores internos.
  void dispose() {
    _boCtrl.removeListener(atualizarFraseHistorico);
    _sexoCtrl.removeListener(atualizarFraseCaracteristicas);

    historicoCtrl.dispose();
    histHoraCtrl.dispose();
    histDataCtrl.dispose();
    histLocalidadeCtrl.dispose();
    caracteristicasCtrl.dispose();
    caracRacaCtrl.dispose();
    caracNutricionalCtrl.dispose();
    caracIdadeCtrl.dispose();
  }
}
