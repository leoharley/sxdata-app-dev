import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import 'api_service.dart';
import 'situacao_aparelho.dart';

/// Erros do app para o painel (POST api/system/erro, Controle > Erros do
/// sistema). Nunca manda respostas, nomes, CPF, telefone ou token: a
/// mensagem e a pilha passam por [limpar]. No máximo 20 por execução; sem
/// rede, guarda os 20 últimos e manda depois.
class RelatorioErros {
  RelatorioErros._();
  static const _chave = 'sxdata_erros_pendentes';
  static const maxPorExecucao = 20;
  static const maxGuardados = 20;
  static int _registradosNestaExecucao = 0;
  static bool _enviando = false;

  /// Testes: substitui a chamada de rede.
  @visibleForTesting
  static Future<bool> Function(Map<String, dynamic> corpo)? enviador;

  @visibleForTesting
  static void reiniciarParaTeste() {
    _registradosNestaExecucao = 0;
    _enviando = false;
  }

  /// Tira do texto o que pode identificar alguém: e-mails, CPF/CNPJ,
  /// telefones e outras sequências longas de dígitos, tokens e textos entre
  /// aspas (podem ser respostas ou nomes).
  static String limpar(String texto, [int max = 2000]) {
    var t = texto;
    t = t.replaceAll(RegExp(r'[\w.+-]+@[\w-]+\.[\w.]+'), '[email]');
    t = t.replaceAll(RegExp(r'Bearer\s+[A-Za-z0-9._\-]+', caseSensitive: false), 'Bearer [token]');
    t = t.replaceAll(RegExp(r'\b[A-Fa-f0-9]{32,}\b'), '[token]');
    t = t.replaceAll(RegExp(r'\d{3}\.?\d{3}\.?\d{3}-?\d{2}'), '[cpf]');
    t = t.replaceAll(RegExp(r'\(?\d{2}\)?\s?9?\d{4}-?\d{4}'), '[telefone]');
    t = t.replaceAll(RegExp(r'\d{8,}'), '[numero]');
    t = t.replaceAll(RegExp(r'"[^"\n]{0,200}"'), '"[texto]"');
    t = t.replaceAll(RegExp(r"'[^'\n]{0,200}'"), "'[texto]'");
    return t.length > max ? t.substring(0, max) : t;
  }

  /// Registra um erro (não espera a rede).
  static Future<void> registrar(Object erro, {StackTrace? pilha, String nivel = 'erro', String? tela, String? detalhes}) async {
    if (_registradosNestaExecucao >= maxPorExecucao) return;
    _registradosNestaExecucao++;
    try {
      final item = {
        'id': const Uuid().v4(),
        'mensagem': limpar(erro.toString(), 500),
        'nivel': const ['erro', 'aviso', 'fatal'].contains(nivel) ? nivel : 'erro',
        if (tela != null) 'tela': tela,
        if (detalhes != null) 'detalhes': limpar(detalhes, 1000),
        if (pilha != null) 'pilha': limpar(pilha.toString(), 3000),
        'app_versao': await Aparelho.versao(),
        'plataforma': Aparelho.plataforma,
        'device_id': await Aparelho.id(),
        'quando': DateTime.now().toIso8601String(),
      };
      final fila = await pendentes();
      fila.add(item);
      while (fila.length > maxGuardados) {
        fila.removeAt(0);
      }
      await _gravar(fila);
    } catch (_) {
      // Relatar erro nunca pode gerar outro erro
    }
    unawaited(enviarPendentes());
  }

  static Future<List<Map<String, dynamic>>> pendentes() async {
    try {
      final txt = (await SharedPreferences.getInstance()).getString(_chave);
      if (txt == null) return [];
      return [for (final x in jsonDecode(txt) as List) Map<String, dynamic>.from(x as Map)];
    } catch (_) {
      return [];
    }
  }

  static Future<void> _gravar(List<Map<String, dynamic>> fila) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_chave, jsonEncode(fila));
  }

  /// Manda o que estiver guardado; o que falhar fica para a próxima.
  static Future<void> enviarPendentes() async {
    if (_enviando) return;
    _enviando = true;
    try {
      final fila = await pendentes();
      final enviados = <String>{};
      for (final item in fila) {
        bool ok;
        try {
          final f = enviador;
          if (f != null) {
            ok = await f(item);
          } else {
            final r = await http
                .post(Uri.parse('${ApiService.baseUrl}/system/erro'),
                    headers: await ApiService.headers(), body: jsonEncode(item))
                .timeout(const Duration(seconds: 20));
            ok = r.statusCode == 200 || r.statusCode == 400;
          }
        } catch (_) {
          ok = false;
        }
        if (ok) enviados.add('${item['id']}');
      }
      // Relê antes de gravar: erros registrados durante o envio ficam
      if (enviados.isNotEmpty) {
        final atual = await pendentes();
        atual.removeWhere((x) => enviados.contains('${x['id']}'));
        await _gravar(atual);
      }
    } catch (_) {
    } finally {
      _enviando = false;
    }
  }

  /// Captura os erros não tratados do Flutter e da plataforma.
  static void instalar() {
    final anterior = FlutterError.onError;
    FlutterError.onError = (details) {
      anterior?.call(details);
      registrar(details.exception, pilha: details.stack, nivel: 'erro', tela: details.context?.toString());
    };
    PlatformDispatcher.instance.onError = (erro, pilha) {
      registrar(erro, pilha: pilha, nivel: 'fatal');
      return true;
    };
  }
}
