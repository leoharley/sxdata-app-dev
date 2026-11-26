import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import '../estruturado/modelos.dart';
import '../estruturado/repositorio.dart';
import 'api_service.dart';
import 'local_storage_service.dart';
import 'photo_storage_service.dart';
import 'platform_caps.dart';
import 'web_media_store/web_media_store.dart';

/// Identificação do aparelho e versão do app, usadas no heartbeat e nos
/// erros. O device_id é um UUID gerado na primeira execução (nada de IMEI
/// ou dado pessoal).
class Aparelho {
  Aparelho._();
  static const _chave = 'sxdata_device_id';
  static String? _id;
  static String? _versao;

  static Future<String> id() async {
    if (_id != null) return _id!;
    final prefs = await SharedPreferences.getInstance();
    var v = prefs.getString(_chave);
    if (v == null || v.isEmpty) {
      v = const Uuid().v4();
      await prefs.setString(_chave, v);
    }
    return _id = v;
  }

  static Future<String> versao() async {
    if (_versao != null) return _versao!;
    try {
      final i = await PackageInfo.fromPlatform();
      _versao = '${i.version}+${i.buildNumber}';
    } catch (_) {
      _versao = 'desconhecida';
    }
    return _versao!;
  }

  static String get plataforma {
    if (kIsWeb) return 'web';
    return defaultTargetPlatform.name;
  }

  @visibleForTesting
  static void reiniciarParaTeste() {
    _id = null;
    _versao = 'teste';
  }
}

/// POST api/system/dispositivo: o que o aparelho ainda tem para enviar.
/// Vai ao abrir o app, ao fim de cada sincronização e, com o app aberto, no
/// máximo a cada 15 minutos. Falha aqui nunca bloqueia nada.
class SituacaoAparelho {
  SituacaoAparelho._();
  static const _chaveUltimoEnvio = 'sxdata_ultimo_envio_em';
  static const intervalo = Duration(minutes: 15);
  static DateTime? _ultimoHeartbeat;

  /// Testes: substitui a chamada de rede.
  @visibleForTesting
  static Future<bool> Function(Map<String, dynamic> corpo)? enviador;

  @visibleForTesting
  static void reiniciarParaTeste() => _ultimoHeartbeat = null;

  /// Chamado quando alguma coleta foi confirmada pelo painel.
  static Future<void> registrarEnvio() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_chaveUltimoEnvio, DateTime.now().toIso8601String());
    } catch (_) {}
  }

  static Future<Map<String, dynamic>> montar() async {
    var pendentes = 0;
    var midias = 0;
    var rascunhos = 0;
    try {
      final c = await LocalStorageService.getFormCountsByStatus();
      pendentes += (c['pending'] ?? 0) + (c['error'] ?? 0);
    } catch (_) {}
    try {
      for (final e in await RepositorioEstruturado().entrevistas()) {
        if (e.status == Entrevista.rascunho) rascunhos++;
        if (e.status == Entrevista.pendente || e.status == Entrevista.erro) pendentes++;
      }
    } catch (_) {}
    try {
      if (PlatformCaps.hasFileSystem) {
        midias += (await PhotoStorageService.pendingFilenames()).length;
      } else {
        midias += await WebMediaStore.pendingCount('photo') + await WebMediaStore.pendingCount('audio');
      }
    } catch (_) {}
    String? ultimo;
    try {
      ultimo = (await SharedPreferences.getInstance()).getString(_chaveUltimoEnvio);
    } catch (_) {}
    return {
      'device_id': await Aparelho.id(),
      'app_versao': await Aparelho.versao(),
      'plataforma': Aparelho.plataforma,
      'pendentes': pendentes,
      'pendentes_midias': midias,
      'rascunhos': rascunhos,
      'ultimo_envio_em': ultimo,
    };
  }

  /// Envia a situação. [forcar] ignora o intervalo de 15 minutos.
  /// Nunca lança exceção: devolve false se não foi.
  static Future<bool> enviar({bool forcar = false}) async {
    final agora = DateTime.now();
    if (!forcar && _ultimoHeartbeat != null && agora.difference(_ultimoHeartbeat!) < intervalo) {
      return false;
    }
    try {
      final corpo = await montar();
      _ultimoHeartbeat = agora;
      final f = enviador;
      if (f != null) return await f(corpo);
      final r = await http
          .post(Uri.parse('${ApiService.baseUrl}/system/dispositivo'),
              headers: await ApiService.headers(), body: jsonEncode(corpo))
          .timeout(const Duration(seconds: 20));
      return r.statusCode == 200;
    } catch (e) {
      print('⚠️ Situação do aparelho não enviada: $e');
      return false;
    }
  }
}
