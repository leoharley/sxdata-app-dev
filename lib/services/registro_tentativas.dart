import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// Tentativas de envio e último erro de cada coleta simples (as
/// estruturadas guardam isso na própria entrevista). Só para a tela de
/// envios pendentes e o suporte; não interfere na fila.
class RegistroTentativas {
  RegistroTentativas._();
  static const _chave = 'sxdata_tentativas_envio';

  static Future<Map<String, dynamic>> _ler() async {
    try {
      final txt = (await SharedPreferences.getInstance()).getString(_chave);
      return txt == null ? {} : Map<String, dynamic>.from(jsonDecode(txt) as Map);
    } catch (_) {
      return {};
    }
  }

  static Future<void> _gravar(Map<String, dynamic> m) async {
    try {
      await (await SharedPreferences.getInstance()).setString(_chave, jsonEncode(m));
    } catch (_) {}
  }

  static Future<void> tentativa(int formId) async {
    final m = await _ler();
    final x = Map<String, dynamic>.from(m['$formId'] as Map? ?? const {});
    x['n'] = ((x['n'] as num?) ?? 0).toInt() + 1;
    x['em'] = DateTime.now().toIso8601String();
    m['$formId'] = x;
    await _gravar(m);
  }

  static Future<void> erro(int formId, String mensagem) async {
    final m = await _ler();
    final x = Map<String, dynamic>.from(m['$formId'] as Map? ?? const {});
    x['erro'] = mensagem.length > 300 ? mensagem.substring(0, 300) : mensagem;
    m['$formId'] = x;
    await _gravar(m);
  }

  static Future<void> limpar(int formId) async {
    final m = await _ler();
    if (m.remove('$formId') != null) await _gravar(m);
  }

  /// {n: tentativas, erro: último erro, em: última tentativa}
  static Future<Map<String, dynamic>> de(int formId) async =>
      Map<String, dynamic>.from((await _ler())['$formId'] as Map? ?? const {});
}
