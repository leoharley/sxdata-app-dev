// Envio da entrevista estruturada (POST api/estruturado/enviar): montagem do
// corpo, interpretação da resposta (prova de gravação) e a fila.

import 'package:flutter/foundation.dart';

import 'expressao.dart';
import 'modelos.dart';
import 'motor.dart';
import 'repositorio.dart';

class RespostaHttp {
  final int status;
  final Map<String, dynamic>? corpo;
  const RespostaHttp(this.status, this.corpo);
}

enum DesfechoEnvio { confirmado, pendente, erroPermanente }

class ResultadoEnvio {
  final DesfechoEnvio desfecho;
  final int? serverId;
  final String? mensagem;
  final List<String> midiasFaltando;
  final bool duplicada;
  const ResultadoEnvio(this.desfecho, {this.serverId, this.mensagem, this.midiasFaltando = const [], this.duplicada = false});
}

/// Data e hora com fuso (2026-11-26T09:10:00-03:00).
String isoComFuso(DateTime d) {
  final l = d.toLocal();
  final o = l.timeZoneOffset;
  String dois(int n) => n.abs().toString().padLeft(2, '0');
  final sinal = o.isNegative ? '-' : '+';
  return '${l.year.toString().padLeft(4, '0')}-${dois(l.month)}-${dois(l.day)}'
      'T${dois(l.hour)}:${dois(l.minute)}:${dois(l.second)}'
      '$sinal${dois(o.inHours)}:${dois(o.inMinutes % 60)}';
}

class Envio {
  /// Resposta no formato da API: só valor, NS/NR ou complementos das
  /// opções marcadas.
  static Map<String, dynamic> _item(String codigo, Map<String, dynamic> resp) {
    if (resp['nsnr'] == true) return {'codigo': codigo, 'nsnr': true};
    final v = resp['valor'];
    final item = <String, dynamic>{'codigo': codigo, 'valor': v};
    final comps = resp['complementos'];
    if (comps is Map && comps.isNotEmpty) {
      final marcadas = v is List ? v : [v];
      final c = {
        for (final e in comps.entries)
          if (marcadas.contains(e.key) && e.value != null && e.value.toString().trim().isNotEmpty)
            e.key.toString(): e.value.toString()
      };
      if (c.isNotEmpty) item['complementos'] = c;
    }
    final comp = resp['complemento'];
    if (comp != null && comp.toString().trim().isNotEmpty) item['complemento'] = comp.toString();
    return item;
  }

  /// Só as perguntas visíveis e respondidas (a oculta fica no rascunho, mas
  /// não vai). Calculados vão à parte.
  static List<Map<String, dynamic>> _respostas(
      EstruturaMotor motor, Map<String, Map<String, dynamic>> respostas, Map<String, bool> visiveis) {
    final out = <Map<String, dynamic>>[];
    respostas.forEach((codigo, resp) {
      final p = motor.pergunta(codigo);
      if (p == null || visiveis[codigo] != true || p['tipo'] == 'calculado') return;
      if (!EstruturaMotor.respondida(resp)) return;
      out.add(_item(codigo, resp));
    });
    return out;
  }

  static Map<String, Map<String, dynamic>> _calc(Map<String, Resultado> c) =>
      {for (final e in c.entries) e.key: e.value.toJson()};

  static List<int> etapasMorador(FormularioEstruturado f) => [
        for (var i = 0; i < f.etapas.length; i++)
          if (f.etapas[i]['tipo'] == 'perguntas' && f.etapas[i]['nivel'] == 'morador') i
      ];

  static Avaliacao avaliar(FormularioEstruturado f, Entrevista e, [EstruturaMotor? motor]) {
    motor ??= EstruturaMotor(f.definicao);
    return motor.avaliar(
      e.respostas,
      moradores: [for (final m in e.moradores) m.paraMotor()],
      grupos: {for (final g in e.grupos.entries) g.key: [for (final r in g.value) r.paraMotor()]},
      contexto: e.contexto,
    );
  }

  static Map<String, dynamic> montarCorpo(FormularioEstruturado f, Entrevista e) {
    final motor = EstruturaMotor(f.definicao);
    final av = avaliar(f, e, motor);
    final etapasM = etapasMorador(f);

    String? foto;
    // Coordenadas da questão (o imóvel) valem mais que a do início da entrevista
    double? lat, lng;
    for (final entry in e.respostas.entries) {
      final p = motor.pergunta(entry.key);
      if (p == null || av.visiveisDomicilio[entry.key] != true || entry.value['nsnr'] == true) continue;
      final v = entry.value['valor'];
      if ((p['destino'] == 'foto' || (p['tipo'] == 'foto' && foto == null)) && v is String && v.isNotEmpty) {
        foto = v;
      }
      if (p['tipo'] == 'coordenadas' && v is Map && v['lat'] is num && v['lng'] is num) {
        lat ??= (v['lat'] as num).toDouble();
        lng ??= (v['lng'] as num).toDouble();
      }
    }
    if (lat == null || lng == null) {
      lat = e.latitude;
      lng = e.longitude;
    }

    final corpo = <String, dynamic>{
      'client_id': e.clientId,
      'questionnaire_id': e.questionnaireId,
      'versao': e.versao,
      'started_at': isoComFuso(e.iniciadaEm),
      'completed_at': e.finalizadaEm != null ? isoComFuso(e.finalizadaEm!) : null,
      'edited_at': e.editadaEm != null ? isoComFuso(e.editadaEm!) : null,
      'latitude': lat,
      'longitude': lng,
      'location_name': e.locationName,
      'photo_path': foto,
      'photo_path_2': null,
      'audio_path': e.audios.isNotEmpty ? e.audios.first : null,
      'consent_given': true,
      if (e.entrevistadoId != null) 'entrevistado_id': e.entrevistadoId,
      'respostas': _respostas(motor, e.respostas, av.visiveisDomicilio),
      'moradores': [
        for (final m in ([...e.moradores]..sort((a, b) => a.ordem.compareTo(b.ordem))))
          {
            'client_id': m.clientId,
            'ordem': m.ordem,
            'nome': m.nome.trim(),
            'status': m.status(etapasM),
            'respostas': _respostas(motor, m.respostas, av.visiveisMoradores[m.clientId] ?? const {}),
          }
      ],
      'calculados': {
        'domicilio': _calc(av.calculadosDomicilio),
        'moradores': {for (final c in av.calculadosMoradores.entries) c.key: _calc(c.value)},
      },
    };
    if (e.grupos.values.any((l) => l.isNotEmpty)) {
      corpo['grupos'] = {
        for (final g in e.grupos.entries)
          g.key: [
            for (final r in g.value)
              {
                'client_id': r.clientId,
                'indice': r.indice,
                'respostas': _respostas(motor, r.respostas, av.visiveisGrupos[g.key]?[r.clientId] ?? const {}),
              }
          ]
      };
    }
    return corpo;
  }

  /// Nomes das mídias que a entrevista cita (fotos das respostas e áudios).
  static Set<String> midias(FormularioEstruturado? f, Entrevista e) {
    final out = <String>{...e.audios};
    final motor = f != null ? EstruturaMotor(f.definicao) : null;
    void ver(Map<String, Map<String, dynamic>> rs) {
      rs.forEach((codigo, resp) {
        final v = resp['valor'];
        final tipo = motor?.pergunta(codigo)?['tipo'];
        if (v is String && v.isNotEmpty && (tipo == 'foto' || (tipo == null && RegExp(r'\.(jpe?g|png|webp|heic)$', caseSensitive: false).hasMatch(v)))) {
          out.add(v);
        }
      });
    }

    ver(e.respostas);
    for (final m in e.moradores) {
      ver(m.respostas);
    }
    for (final l in e.grupos.values) {
      for (final r in l) {
        ver(r.respostas);
      }
    }
    return out;
  }

  /// Prova de gravação: só o id do servidor, com partes.moradores (e
  /// partes.repeticoes) iguais ao que foi enviado, libera a entrevista.
  static ResultadoEnvio interpretar(RespostaHttp r, {required int moradores, int repeticoes = 0}) {
    final b = r.corpo;
    final msg = b?['message']?.toString();
    if (r.status == 200 && b != null && b['success'] == true) {
      final idBruto = b['id'] ?? (b['data'] is Map ? b['data']['id'] : null) ?? b['form_response_id'];
      final id = idBruto is num ? idBruto.toInt() : int.tryParse('${idBruto ?? ''}');
      if (id == null || id <= 0) {
        return const ResultadoEnvio(DesfechoEnvio.pendente,
            mensagem: 'O servidor respondeu sem confirmar o registro. A entrevista continua no aparelho.');
      }
      final partes = b['partes'];
      final pm = partes is Map ? partes['moradores'] : null;
      if ((pm is num ? pm.toInt() : -1) != moradores && (moradores > 0 || partes is Map)) {
        return ResultadoEnvio(DesfechoEnvio.pendente,
            serverId: id,
            mensagem: 'O servidor confirmou ${pm ?? '?'} de $moradores morador(es). A entrevista será reenviada.');
      }
      if (repeticoes > 0) {
        final pr = partes is Map ? partes['repeticoes'] : null;
        if ((pr is num ? pr.toInt() : -1) != repeticoes) {
          return ResultadoEnvio(DesfechoEnvio.pendente,
              serverId: id,
              mensagem: 'O servidor confirmou ${pr ?? '?'} de $repeticoes item(ns) repetido(s). A entrevista será reenviada.');
        }
      }
      final faltando = [for (final m in (b['missing_media'] as List? ?? const [])) m.toString()];
      if (faltando.isNotEmpty) {
        return ResultadoEnvio(DesfechoEnvio.pendente,
            serverId: id, midiasFaltando: faltando, mensagem: 'Fotos ou áudio ainda não chegaram ao painel; serão reenviados.');
      }
      return ResultadoEnvio(DesfechoEnvio.confirmado, serverId: id, duplicada: b['duplicated'] == true, mensagem: msg);
    }
    if (r.status == 413 || b?['limit_exceeded'] == true) {
      return ResultadoEnvio(DesfechoEnvio.pendente,
          mensagem: 'A entrevista é grande demais para o servidor aceitar. Avise o suporte; ela continua no aparelho. ${msg ?? ''}'.trim());
    }
    if ((r.status == 400 && b?['json_error'] != null) || r.status == 404 || r.status == 422) {
      return ResultadoEnvio(DesfechoEnvio.erroPermanente,
          mensagem: 'O servidor recusou a entrevista (HTTP ${r.status}): ${msg ?? 'sem detalhe'}. Ela continua no aparelho; avise o suporte.');
    }
    return ResultadoEnvio(DesfechoEnvio.pendente, mensagem: 'HTTP ${r.status}: ${msg ?? 'resposta inesperada do servidor'}');
  }
}

class ResumoSincronizacao {
  int enviadas = 0;
  int pendentes = 0;
  int comErro = 0;
  String? mensagem;
}

/// A fila das entrevistas estruturadas. As mídias sobem antes (pela fila de
/// sempre); aqui a entrevista só vai quando nenhuma mídia dela está pendente.
class SincronizadorEstruturado {
  final RepositorioEstruturado repo;
  final Future<RespostaHttp> Function(Map<String, dynamic> corpo) enviar;
  final Future<bool> Function(String nome) recolocarMidia;

  SincronizadorEstruturado({required this.repo, required this.enviar, required this.recolocarMidia});

  /// Avisa as telas que a lista mudou (enviadas, erro...).
  static final alterado = ValueNotifier<int>(0);

  static bool _emCurso = false;

  Future<ResumoSincronizacao> sincronizar({Set<String> midiasPendentes = const {}}) async {
    final resumo = ResumoSincronizacao();
    if (_emCurso) return resumo;
    _emCurso = true;
    try {
      for (final e in await repo.entrevistas()) {
        if (e.status != Entrevista.pendente) {
          if (e.status == Entrevista.erro) resumo.comErro++;
          continue;
        }
        final f = await repo.definicao(e.questionnaireId, e.versao);
        final retidas = Envio.midias(f, e).intersection(midiasPendentes);
        if (retidas.isNotEmpty) {
          e.ultimoErro = 'Aguardando o envio de ${retidas.length} foto(s)/áudio(s).';
          await repo.salvar(e);
          resumo.pendentes++;
          resumo.mensagem ??= 'Algumas fotos ou áudios não foram enviados. As entrevistas continuam no aparelho.';
          continue;
        }
        if (f == null) {
          e.ultimoErro = 'A definição do formulário (versão ${e.versao}) não está no aparelho. Atualize a lista com internet.';
          await repo.salvar(e);
          resumo.pendentes++;
          continue;
        }
        e.tentativas++;
        e.ultimaTentativa = DateTime.now();
        final corpo = Envio.montarCorpo(f, e);
        ResultadoEnvio res;
        try {
          final r = await enviar(corpo);
          res = Envio.interpretar(r,
              moradores: (corpo['moradores'] as List).length,
              repeticoes: ((corpo['grupos'] as Map?) ?? const {}).values.fold<int>(0, (s, l) => s + (l as List).length));
        } catch (err) {
          res = ResultadoEnvio(DesfechoEnvio.pendente, mensagem: 'Sem conexão com o servidor: $err');
        }
        switch (res.desfecho) {
          case DesfechoEnvio.confirmado:
            e.status = Entrevista.enviada;
            e.serverId = res.serverId;
            e.enviadaEm = DateTime.now();
            e.ultimoErro = null;
            resumo.enviadas++;
            break;
          case DesfechoEnvio.erroPermanente:
            e.status = Entrevista.erro;
            e.ultimoErro = res.mensagem;
            resumo.comErro++;
            resumo.mensagem = res.mensagem;
            break;
          case DesfechoEnvio.pendente:
            if (res.serverId != null) e.serverId = res.serverId;
            for (final m in res.midiasFaltando) {
              await recolocarMidia(m);
            }
            e.ultimoErro = res.mensagem;
            resumo.pendentes++;
            resumo.mensagem ??= res.mensagem;
            break;
        }
        await repo.salvar(e);
      }
    } finally {
      _emCurso = false;
      alterado.value++;
    }
    return resumo;
  }
}
