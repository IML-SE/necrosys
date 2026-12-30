import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:croqui_forense_mvp/core/enums/estado_nutricional.dart';
import 'package:croqui_forense_mvp/core/enums/raca_cor.dart';
import 'package:croqui_forense_mvp/core/enums/sexo_biologico.dart';
import 'package:croqui_forense_mvp/core/utils/date_time_input_formatters.dart';
import 'package:croqui_forense_mvp/presentation/widgets/common/frase_lacunas_field.dart';

/// Builders específicos do domínio do laudo cadavérico para os segmentos inline de [FraseLacunasField].
class LaudoLacunasBuilders {
  static final List<TextInputFormatter> _horaFormatters = [
    FilteringTextInputFormatter.digitsOnly,
    const HoraInputFormatter(),
  ];

  static final List<TextInputFormatter> _dataFormatters = [
    FilteringTextInputFormatter.digitsOnly,
    const DataCurtaInputFormatter(),
  ];

  /// Constrói a lista padronizada de segmentos inline para a frase oficial do Histórico do Caso.
  ///
  /// O número do B.O. é apenas espelhado em modo somente leitura a partir de [boController].
  static List<Widget> buildSegmentosHistorico({
    required TextEditingController boController,
    required TextEditingController horaController,
    required TextEditingController dataController,
    required TextEditingController localidadeController,
    ValueChanged<String>? onLacunaChanged,
  }) {
    return [
      const FraseTrechoFixo('Consta em Boletim de Ocorrência '),
      ValueListenableBuilder<TextEditingValue>(
        valueListenable: boController,
        builder: (context, value, _) {
          final bo = value.text.trim();
          if (bo.isEmpty) {
            return const FraseTrechoFixo('não informado', negrito: true);
          }
          return Text.rich(
            TextSpan(
              style: const TextStyle(
                fontSize: 15,
                height: 1.5,
                color: Colors.black87,
                fontWeight: FontWeight.normal,
              ),
              children: [
                const TextSpan(text: 'de '),
                TextSpan(
                  text: 'número $bo',
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
              ],
            ),
          );
        },
      ),
      const FraseTrechoFixo(' que, às '),
      FraseLacunaInput(
        controller: horaController,
        hint: 'HH:mm',
        width: 78,
        keyboardType: TextInputType.number,
        inputFormatters: _horaFormatters,
        onChanged: onLacunaChanged,
      ),
      const FraseTrechoFixo(' horas, no dia '),
      FraseLacunaInput(
        controller: dataController,
        hint: 'dd/MM/aa',
        width: 112,
        keyboardType: TextInputType.number,
        inputFormatters: _dataFormatters,
        onChanged: onLacunaChanged,
      ),
      const FraseTrechoFixo(
        ', o fato descrito teria ocorrido na localidade conhecida como ',
      ),
      FraseLacunaInput(
        controller: localidadeController,
        hint: 'localidade / endereço',
        width: 230,
        onChanged: onLacunaChanged,
      ),
      const FraseTrechoFixo('.'),
    ];
  }

  /// Constrói a lista padronizada de segmentos inline para a frase oficial de Características de Identificação.
  static List<Widget> buildSegmentosCaracteristicas({
    required String? sexoSelecionado,
    required ValueChanged<String> onSexoChanged,
    required TextEditingController racaController,
    required TextEditingController nutricionalController,
    required TextEditingController idadeController,
    ValueChanged<String>? onLacunaChanged,
  }) {
    final sexoNormalizado = SexoBiologico.fromString(sexoSelecionado)?.label;
    return [
      const FraseTrechoFixo('Cadáver do sexo '),
      FraseLacunaDropdown(
        value: sexoNormalizado,
        opcoes: SexoBiologico.opcoesLabels,
        hint: 'sexo',
        onChanged: onSexoChanged,
      ),
      const FraseTrechoFixo(', raça '),
      ValueListenableBuilder<TextEditingValue>(
        valueListenable: racaController,
        builder: (context, value, _) {
          final racaNormalizada = RacaCor.fromString(value.text)?.label;
          return FraseLacunaDropdown(
            value: racaNormalizada,
            opcoes: RacaCor.opcoesLabels,
            hint: 'raça',
            onChanged: (novaRaca) {
              racaController.text = novaRaca;
              onLacunaChanged?.call(novaRaca);
            },
          );
        },
      ),
      const FraseTrechoFixo(', estado nutricional '),
      ValueListenableBuilder<TextEditingValue>(
        valueListenable: nutricionalController,
        builder: (context, value, _) {
          final nutricionalNormalizado = EstadoNutricional.fromString(
            value.text,
          )?.label;
          return FraseLacunaDropdown(
            value: nutricionalNormalizado,
            opcoes: EstadoNutricional.opcoesLabels,
            hint: 'estado nutricional',
            onChanged: (novoEstado) {
              nutricionalController.text = novoEstado;
              onLacunaChanged?.call(novoEstado);
            },
          );
        },
      ),
      const FraseTrechoFixo(', e idade aparente de '),
      FraseLacunaIdadeHibrida(
        controller: idadeController,
        hint: 'idade',
        onChanged: onLacunaChanged,
      ),
      const FraseTrechoFixo(' anos.'),
    ];
  }
}
