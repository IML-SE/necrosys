import 'package:flutter/services.dart';

/// Formatador de entrada para horários no formato `HH:mm` (24 horas).
///
/// Aceita apenas dígitos e valida horas (`00`–`23`) e minutos (`00`–`59`).
class HoraInputFormatter extends TextInputFormatter {
  /// Cria uma instância constante de [HoraInputFormatter].
  const HoraInputFormatter();

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final digits = newValue.text.replaceAll(RegExp(r'\D'), '');
    if (digits.isEmpty) {
      return const TextEditingValue(
        text: '',
        selection: TextSelection.collapsed(offset: 0),
      );
    }

    final limited = digits.length > 4 ? digits.substring(0, 4) : digits;

    if (limited.isNotEmpty) {
      final h1 = int.parse(limited[0]);
      if (h1 > 2) return oldValue;
    }
    if (limited.length >= 2) {
      final hour = int.parse(limited.substring(0, 2));
      if (hour > 23) return oldValue;
    }
    if (limited.length >= 3) {
      final m1 = int.parse(limited[2]);
      if (m1 > 5) return oldValue;
    }
    if (limited.length == 4) {
      final minute = int.parse(limited.substring(2, 4));
      if (minute > 59) return oldValue;
    }

    final formatted = limited.length > 2
        ? '${limited.substring(0, 2)}:${limited.substring(2)}'
        : limited;

    return TextEditingValue(
      text: formatted,
      selection: TextSelection.collapsed(offset: formatted.length),
    );
  }
}

/// Formatador de entrada para datas curtas no formato `dd/MM/aa`.
///
/// Aceita apenas dígitos e insere automaticamente as barras separadoras.
class DataCurtaInputFormatter extends TextInputFormatter {
  /// Cria uma instância constante de [DataCurtaInputFormatter].
  const DataCurtaInputFormatter();

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final digits = newValue.text.replaceAll(RegExp(r'\D'), '');
    if (digits.isEmpty) {
      return const TextEditingValue(
        text: '',
        selection: TextSelection.collapsed(offset: 0),
      );
    }

    final limited = digits.length > 6 ? digits.substring(0, 6) : digits;

    if (limited.isNotEmpty && int.parse(limited[0]) > 3) return oldValue;
    if (limited.length >= 2) {
      final day = int.parse(limited.substring(0, 2));
      if (day < 1 || day > 31) return oldValue;
    }
    if (limited.length >= 3 && int.parse(limited[2]) > 1) return oldValue;
    if (limited.length >= 4) {
      final month = int.parse(limited.substring(2, 4));
      if (month < 1 || month > 12) return oldValue;
    }

    final buffer = StringBuffer();
    for (int i = 0; i < limited.length; i++) {
      if (i == 2 || i == 4) buffer.write('/');
      buffer.write(limited[i]);
    }
    final formatted = buffer.toString();

    return TextEditingValue(
      text: formatted,
      selection: TextSelection.collapsed(offset: formatted.length),
    );
  }
}
