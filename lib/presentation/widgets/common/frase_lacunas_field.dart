import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Campo de frase pré-pronta com trechos de texto imutáveis intercalados por lacunas (`_____`)
/// editáveis e botão `"Editar resposta"` para alternar para edição em texto corrido.
class FraseLacunasField extends StatelessWidget {
  /// Rótulo exibido no cabeçalho do campo.
  final String label;

  /// Controlador com o texto completo consolidado (usado também no modo de texto corrido).
  final TextEditingController textoCompletoController;

  /// Indica se o campo está em modo de edição livre (texto corrido).
  final bool modoTextoCorrido;

  /// Callback disparado ao clicar em `"Editar resposta"` / `"Voltar ao modelo"`.
  final ValueChanged<bool> onAlternarModo;

  /// Callback opcional notificado a cada alteração no modo de texto corrido.
  final ValueChanged<String>? onTextoCorridoChanged;

  /// Segmentos inline (textos fixos [FraseTrechoFixo] e inputs [FraseLacunaInput]) exibidos no modo guiado.
  final List<Widget> segmentos;

  /// Quando `true`, exibe apenas o texto consolidado em modo somente leitura.
  final bool readOnly;

  /// Cria um campo de frase com lacunas inline e opção de edição em texto corrido.
  const FraseLacunasField({
    super.key,
    required this.label,
    required this.textoCompletoController,
    required this.modoTextoCorrido,
    required this.onAlternarModo,
    required this.segmentos,
    this.onTextoCorridoChanged,
    this.readOnly = false,
  });

  @override
  Widget build(BuildContext context) {
    if (readOnly) {
      return Container(
        width: double.infinity,
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: Colors.grey.withAlpha(20),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              label.toUpperCase(),
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.bold,
                color: Colors.indigo.withAlpha(178),
                letterSpacing: 0.5,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              textoCompletoController.text.isEmpty
                  ? '-'
                  : textoCompletoController.text,
              style: const TextStyle(
                fontSize: 15,
                color: Colors.black87,
                height: 1.3,
              ),
            ),
          ],
        ),
      );
    }

    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border.all(color: Colors.grey.shade400),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Text(
                  label,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: Colors.grey.shade800,
                  ),
                ),
              ),
              TextButton.icon(
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                ),
                onPressed: () async {
                  if (modoTextoCorrido) {
                    final confirmar = await showDialog<bool>(
                      context: context,
                      builder: (ctx) => AlertDialog(
                        title: const Text('Voltar ao modelo padrão?'),
                        content: const Text(
                          'O texto editado livremente será perdido e substituído pelo modelo de lacunas. Deseja continuar?',
                        ),
                        actions: [
                          TextButton(
                            onPressed: () => Navigator.pop(ctx, false),
                            child: const Text('Cancelar'),
                          ),
                          ElevatedButton(
                            onPressed: () => Navigator.pop(ctx, true),
                            child: const Text('Confirmar'),
                          ),
                        ],
                      ),
                    );
                    if (confirmar == true) {
                      onAlternarModo(false);
                    }
                  } else {
                    onAlternarModo(true);
                  }
                },
                icon: Icon(
                  modoTextoCorrido ? Icons.auto_fix_high : Icons.edit_outlined,
                  size: 16,
                ),
                label: Text(
                  modoTextoCorrido ? 'Voltar ao modelo' : 'Editar resposta',
                  style: const TextStyle(fontSize: 12.5),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (modoTextoCorrido)
            TextFormField(
              controller: textoCompletoController,
              maxLines: null,
              minLines: 2,
              keyboardType: TextInputType.multiline,
              textCapitalization: TextCapitalization.sentences,
              onChanged: onTextoCorridoChanged,
              decoration: const InputDecoration(
                isDense: true,
                border: OutlineInputBorder(),
                contentPadding: EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 12,
                ),
              ),
            )
          else
            Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              runSpacing: 8,
              children: segmentos,
            ),
        ],
      ),
    );
  }
}

/// Trecho de texto fixo (imutável) dentro de um [FraseLacunasField].
class FraseTrechoFixo extends StatelessWidget {
  /// Conteúdo literal imutável da frase.
  final String texto;

  /// Destaca o trecho em negrito (ex.: número do B.O. herdado).
  final bool negrito;

  /// Cria um segmento textual imutável para composição inline.
  const FraseTrechoFixo(this.texto, {super.key, this.negrito = false});

  @override
  Widget build(BuildContext context) {
    return Text(
      texto,
      style: TextStyle(
        fontSize: 15,
        height: 1.5,
        color: Colors.black87,
        fontWeight: negrito ? FontWeight.w600 : FontWeight.normal,
      ),
    );
  }
}

/// Lacuna inline sublinhada (`_____`) para preenchimento direto dentro da frase pré-pronta.
class FraseLacunaInput extends StatelessWidget {
  /// Controlador da lacuna específica.
  final TextEditingController controller;

  /// Texto de placeholder exibido sobre a linha sublinhada quando vazia.
  final String hint;

  /// Largura da lacuna inline.
  final double width;

  /// Tipo de teclado opcional.
  final TextInputType keyboardType;

  /// Formatadores de entrada opcionais.
  final List<TextInputFormatter>? inputFormatters;

  /// Callback notificado quando o usuário altera o valor da lacuna.
  final ValueChanged<String>? onChanged;

  /// Cria uma lacuna sublinhada inline para [FraseLacunasField].
  const FraseLacunaInput({
    super.key,
    required this.controller,
    required this.hint,
    this.width = 130,
    this.keyboardType = TextInputType.text,
    this.inputFormatters,
    this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: SizedBox(
        width: width,
        child: TextField(
          controller: controller,
          keyboardType: keyboardType,
          inputFormatters: inputFormatters,
          onChanged: onChanged,
          textAlign: TextAlign.center,
          style: const TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w600,
            color: Colors.indigo,
          ),
          decoration: InputDecoration(
            hintText: hint,
            hintStyle: TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.normal,
              color: Colors.grey.shade400,
            ),
            isDense: true,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 4,
              vertical: 4,
            ),
            enabledBorder: UnderlineInputBorder(
              borderSide: BorderSide(color: Colors.indigo.shade300, width: 1.5),
            ),
            focusedBorder: const UnderlineInputBorder(
              borderSide: BorderSide(color: Colors.indigo, width: 2),
            ),
          ),
        ),
      ),
    );
  }
}

/// Lacuna inline sublinhada com seletor dropdown (ex.: sexo biológico dentro da frase).
class FraseLacunaDropdown extends StatelessWidget {
  /// Valor selecionado atualmente (ou nulo/vazio quando não selecionado).
  final String? value;

  /// Opções permitidas na lacuna.
  final List<String> opcoes;

  /// Placeholder exibido quando nenhum valor está selecionado.
  final String hint;

  /// Callback disparado ao selecionar uma opção.
  final ValueChanged<String> onChanged;

  /// Cria uma lacuna de seleção inline sublinhada.
  const FraseLacunaDropdown({
    super.key,
    required this.value,
    required this.opcoes,
    required this.hint,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final valorValido = (value != null && opcoes.contains(value))
        ? value
        : null;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: IntrinsicWidth(
        child: DropdownButtonHideUnderline(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            decoration: BoxDecoration(
              border: Border(
                bottom: BorderSide(color: Colors.indigo.shade300, width: 1.5),
              ),
            ),
            child: DropdownButton<String>(
              isDense: true,
              value: valorValido,
              hint: Text(
                hint,
                style: TextStyle(fontSize: 13.5, color: Colors.grey.shade400),
              ),
              style: const TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w600,
                color: Colors.indigo,
              ),
              items: opcoes
                  .map(
                    (op) => DropdownMenuItem<String>(
                      value: op,
                      child: Text(op.toLowerCase()),
                    ),
                  )
                  .toList(),
              onChanged: (novo) {
                if (novo != null) onChanged(novo);
              },
            ),
          ),
        ),
      ),
    );
  }
}

/// Lacuna inline híbrida para idade aparente: permite digitar livremente (apenas dígitos)
/// ou selecionar rapidamente um valor de uma lista pré-definida.
class FraseLacunaIdadeHibrida extends StatelessWidget {
  /// Controlador da idade em texto numérico.
  final TextEditingController controller;

  /// Texto de placeholder quando vazio.
  final String hint;

  /// Largura total do controle híbrido.
  final double width;

  /// Opções numéricas rápidas oferecidas no menu acoplado.
  final List<String> opcoesRapidas;

  /// Callback notificado quando o valor muda (digitação ou seleção rápida).
  final ValueChanged<String>? onChanged;

  static final List<TextInputFormatter> _idadeFormatters = [
    FilteringTextInputFormatter.digitsOnly,
    LengthLimitingTextInputFormatter(3),
  ];

  /// Opções padrão de idade para seleção rápida em exames necroscópicos.
  static const List<String> opcoesPadrao = [
    '1',
    '5',
    '10',
    '15',
    '18',
    '20',
    '25',
    '30',
    '35',
    '40',
    '45',
    '50',
    '55',
    '60',
    '65',
    '70',
    '75',
    '80',
    '85',
    '90',
  ];

  /// Cria uma lacuna híbrida de idade com campo numérico e menu suspenso acoplado.
  const FraseLacunaIdadeHibrida({
    super.key,
    required this.controller,
    this.hint = 'idade',
    this.width = 96,
    this.opcoesRapidas = opcoesPadrao,
    this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: SizedBox(
        width: width,
        child: DecoratedBox(
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(color: Colors.indigo.shade300, width: 1.5),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Expanded(
                child: TextField(
                  controller: controller,
                  keyboardType: TextInputType.number,
                  inputFormatters: _idadeFormatters,
                  onChanged: onChanged,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: Colors.indigo,
                  ),
                  decoration: InputDecoration(
                    hintText: hint,
                    hintStyle: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.normal,
                      color: Colors.grey.shade400,
                    ),
                    isDense: true,
                    border: InputBorder.none,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 2,
                      vertical: 4,
                    ),
                  ),
                ),
              ),
              PopupMenuButton<String>(
                tooltip: 'Selecionar idade',
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(
                  minWidth: 28,
                  minHeight: 28,
                  maxHeight: 260,
                ),
                icon: Icon(
                  Icons.arrow_drop_down,
                  size: 20,
                  color: Colors.indigo.shade400,
                ),
                onSelected: (valor) {
                  controller.text = valor;
                  controller.selection = TextSelection.collapsed(
                    offset: valor.length,
                  );
                  onChanged?.call(valor);
                },
                itemBuilder: (_) => opcoesRapidas
                    .map(
                      (idade) => PopupMenuItem<String>(
                        value: idade,
                        height: 36,
                        child: Text('$idade anos'),
                      ),
                    )
                    .toList(growable: false),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
