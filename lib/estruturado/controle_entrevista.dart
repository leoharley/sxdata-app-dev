import 'package:flutter/foundation.dart';

import 'envio.dart';
import 'expressao.dart';
import 'modelos.dart';
import 'motor.dart';

/// Estado de uma entrevista em andamento: posição (etapa, morador/repetição,
/// questão), respostas e avaliação do motor, recalculada a cada mudança.
///
/// Cada mudança chama [aoMudar] (o provider grava o rascunho com debounce).
class ControleEntrevista extends ChangeNotifier {
  final FormularioEstruturado f;
  final Entrevista e;
  final void Function(Entrevista e) aoMudar;
  late final EstruturaMotor motor;
  late Avaliacao av;
  late final List<Map<String, dynamic>> etapas;

  /// Etapa atual; null em [escopo] = domicílio ou a lista (moradores/grupo).
  int etapa = 0;
  String? escopo;
  String? codigo;

  /// Na tela de resumo (pendências e finalização).
  bool noResumo = false;

  /// Erros da questão atual só aparecem depois de tentar avançar.
  bool mostrarErros = false;

  ControleEntrevista(this.f, this.e, {required this.aoMudar}) {
    motor = EstruturaMotor(f.definicao);
    etapas = f.etapas;
    av = Envio.avaliar(f, e, motor);
    etapa = e.etapaAtual.clamp(0, etapas.isEmpty ? 0 : etapas.length - 1);
    escopo = e.escopoAtual;
    codigo = e.questaoAtual;
    if (escopo != null && !_escopoExiste(etapa, escopo!)) escopo = null;
    if (codigo == null && tipoEtapa(etapa) == 'domicilio') codigo = _primeira(etapa, null);
  }

  // ------------------------------------------------------------------
  // Estrutura
  // ------------------------------------------------------------------

  /// domicilio, moradores, morador ou grupo.
  String tipoEtapa(int i) {
    final et = etapas[i];
    if (et['tipo'] == 'moradores') return 'moradores';
    final n = et['nivel'];
    if (n == 'morador') return 'morador';
    if (n == 'grupo') return 'grupo';
    return 'domicilio';
  }

  String? grupoDa(int i) => tipoEtapa(i) == 'grupo' ? etapas[i]['grupo']?.toString() : null;

  String tituloEtapa(int i) {
    final et = etapas[i];
    if (et['tipo'] == 'moradores') return '${et['numero'] ?? ''} ${et['rotulo'] ?? 'Moradores'}'.trim();
    return (et['titulo'] ?? 'Etapa ${i + 1}').toString();
  }

  List<Map<String, dynamic>> perguntasDa(int i) =>
      [for (final p in (etapas[i]['perguntas'] as List? ?? const [])) Map<String, dynamic>.from(p as Map)];

  bool _escopoExiste(int i, String cid) {
    final g = grupoDa(i);
    if (g != null) return (e.grupos[g] ?? const []).any((r) => r.clientId == cid);
    return e.morador(cid) != null;
  }

  Map<String, bool> _visiveis(int i, String? cid) {
    final t = tipoEtapa(i);
    if (t == 'grupo') return av.visiveis(morador: cid, grupo: grupoDa(i));
    if (t == 'morador') return av.visiveis(morador: cid);
    return av.visiveis();
  }

  /// Questões exibidas (visíveis e não ocultas) da etapa no escopo.
  List<String> paginas(int i, String? cid) {
    final vis = _visiveis(i, cid);
    return [
      for (final p in perguntasDa(i))
        if (p['oculta'] != true && vis[p['codigo']] == true) p['codigo'].toString()
    ];
  }

  String? _primeira(int i, String? cid) {
    final ps = paginas(i, cid);
    return ps.isEmpty ? null : ps.first;
  }

  /// Condição da etapa ("se"), avaliada no domicílio. Sem condição, aberta.
  bool _condicaoDaEtapa(int i) {
    final se = etapas[i]['se']?.toString();
    return se == null ||
        se.isEmpty ||
        motor.condicaoDomicilio(se, e.respostas,
            moradores: [for (final m in e.moradores) m.paraMotor()], contexto: e.contexto);
  }

  bool etapaAberta(int i) {
    switch (tipoEtapa(i)) {
      case 'moradores':
        // Ex.: recusa na abordagem fecha a lista de moradores.
        return _condicaoDaEtapa(i);
      case 'domicilio':
        return paginas(i, null).isNotEmpty;
      case 'morador':
        if (!_condicaoDaEtapa(i)) return false;
        return e.moradores.isEmpty || e.moradores.any((m) => paginas(i, m.clientId).isNotEmpty);
      default:
        return _condicaoDaEtapa(i);
    }
  }

  Map<String, dynamic>? get perguntaAtual => codigo == null ? null : motor.pergunta(codigo!);

  String? get grupoAtual => grupoDa(etapa);

  String? get morador => tipoEtapa(etapa) == 'morador' ? escopo : null;

  /// Nome para [NOME]: o morador, o rótulo da repetição.
  String? nomeDoEscopo([String? cid, int? i]) {
    cid ??= escopo;
    i ??= etapa;
    if (cid == null) return null;
    final g = grupoDa(i);
    if (g != null) {
      final r = (e.grupos[g] ?? const <Repeticao>[]).where((x) => x.clientId == cid);
      return r.isEmpty ? null : EstruturaMotor.rotuloInstancia(etapas[i], r.first.indice);
    }
    return e.morador(cid)?.nome;
  }

  Map<String, Map<String, dynamic>> respostasDoEscopo([String? cid, int? i]) {
    cid ??= escopo;
    i ??= etapa;
    final t = tipoEtapa(i);
    if (t == 'grupo' && cid != null) {
      return (e.grupos[grupoDa(i)] ?? const <Repeticao>[]).firstWhere((r) => r.clientId == cid).respostas;
    }
    if (t == 'morador' && cid != null) return e.morador(cid)!.respostas;
    return e.respostas;
  }

  List<String> errosDaQuestao(String cod, [String? cid]) {
    cid ??= escopo;
    final g = grupoAtual;
    final m = tipoEtapa(etapa) == 'domicilio' ? null : cid;
    return [
      for (final x in av.erros)
        if (x.codigo == cod && x.morador == m && x.grupo == g) x.mensagem
    ];
  }

  List<String> alertasDaQuestao(String cod, [String? cid]) {
    cid ??= escopo;
    final g = grupoAtual;
    final m = tipoEtapa(etapa) == 'domicilio' ? null : cid;
    return [
      for (final x in av.alertas)
        if (x.codigo == cod && x.morador == m && x.grupo == g) x.mensagem
    ];
  }

  List<Map<String, dynamic>> opcoesDe(String cod) {
    final p = motor.pergunta(cod)!;
    final filtradas = av.opcoes(cod, morador: tipoEtapa(etapa) == 'domicilio' ? null : escopo, grupo: grupoAtual);
    return filtradas ?? [for (final o in (p['opcoes'] as List? ?? const [])) Map<String, dynamic>.from(o as Map)];
  }

  Resultado? calculado(String cod) =>
      av.calculados(morador: tipoEtapa(etapa) == 'domicilio' ? null : escopo, grupo: grupoAtual)[cod];

  // ------------------------------------------------------------------
  // Respostas
  // ------------------------------------------------------------------

  void responder(String cod, Map<String, dynamic>? resp) {
    final alvo = respostasDoEscopo();
    if (resp == null || (resp['nsnr'] != true && !EstruturaMotor.respondida(resp) && (resp['complemento'] ?? '') == '')) {
      alvo.remove(cod);
    } else {
      alvo[cod] = resp;
    }
    final p = motor.pergunta(cod);
    if (p?['tipo'] == 'coordenadas' && resp?['valor'] is Map) {
      e.latitude ??= (resp!['valor']['lat'] as num?)?.toDouble();
      e.longitude ??= (resp!['valor']['lng'] as num?)?.toDouble();
    }
    if (escopo != null) {
      if (tipoEtapa(etapa) == 'morador') e.morador(escopo!)?.iniciadas.add(etapa);
    }
    _mudou();
  }

  void _mudou() {
    av = Envio.avaliar(f, e, motor);
    e.etapaAtual = etapa;
    e.escopoAtual = escopo;
    e.questaoAtual = codigo;
    aoMudar(e);
    notifyListeners();
  }

  /// auto=data e auto=hora ao iniciar (editáveis).
  void preencherAutomaticos() {
    final agora = DateTime.now();
    String dois(int n) => n.toString().padLeft(2, '0');
    final data = '${agora.year}-${dois(agora.month)}-${dois(agora.day)}';
    final hora = '${dois(agora.hour)}:${dois(agora.minute)}';
    var mudou = false;
    for (var i = 0; i < etapas.length; i++) {
      if (tipoEtapa(i) != 'domicilio') continue;
      for (final p in perguntasDa(i)) {
        final cod = p['codigo'].toString();
        if (e.respostas.containsKey(cod)) continue;
        if (p['auto'] == 'data') {
          e.respostas[cod] = {'valor': data};
          mudou = true;
        } else if (p['auto'] == 'hora') {
          e.respostas[cod] = {'valor': hora};
          mudou = true;
        }
      }
      // preencher: ent_nome (sugestão do cadastro do entrevistado)
      for (final p in perguntasDa(i)) {
        final cod = p['codigo'].toString();
        final ref = p['preencher']?.toString();
        if (ref == null || e.respostas.containsKey(cod)) continue;
        final ctx = e.contexto['entrevistado'];
        final v = ctx is Map && ref.startsWith('ent_') ? ctx[ref.substring(4)] : null;
        if (v != null && v.toString().isNotEmpty) {
          e.respostas[cod] = {'valor': v};
          mudou = true;
        }
      }
    }
    if (mudou) _mudou();
  }

  // ------------------------------------------------------------------
  // Navegação
  // ------------------------------------------------------------------

  void irParaEtapa(int i) {
    noResumo = false;
    mostrarErros = false;
    etapa = i;
    escopo = null;
    codigo = tipoEtapa(i) == 'domicilio' ? _primeira(i, null) : null;
    e.etapasVisitadas.add(i);
    _mudou();
  }

  void irParaQuestao(int i, String? cid, String cod) {
    noResumo = false;
    mostrarErros = true;
    etapa = i;
    escopo = cid;
    codigo = cod;
    e.etapasVisitadas.add(i);
    _mudou();
  }

  void abrirEscopo(String cid) {
    mostrarErros = false;
    escopo = cid;
    codigo = _primeira(etapa, cid);
    if (tipoEtapa(etapa) == 'morador') e.morador(cid)?.iniciadas.add(etapa);
    final g = grupoAtual;
    if (g != null) {
      for (final r in e.grupos[g] ?? const <Repeticao>[]) {
        if (r.clientId == cid) r.iniciada = true;
      }
    }
    if (codigo == null) _concluirEscopo();
    _mudou();
  }

  void voltarParaLista() {
    mostrarErros = false;
    escopo = null;
    codigo = null;
    _mudou();
  }

  void _concluirEscopo() {
    final cid = escopo;
    if (cid == null) return;
    if (tipoEtapa(etapa) == 'morador') {
      e.morador(cid)?.concluidas.add(etapa);
    } else if (grupoAtual != null) {
      for (final r in e.grupos[grupoAtual] ?? const <Repeticao>[]) {
        if (r.clientId == cid) r.concluida = true;
      }
    }
    escopo = null;
    codigo = null;
  }

  int? _proximaEtapa(int de) {
    for (var i = de + 1; i < etapas.length; i++) {
      if (etapaAberta(i)) return i;
    }
    return null;
  }

  int? _etapaAnterior(int de) {
    for (var i = de - 1; i >= 0; i--) {
      if (etapaAberta(i)) return i;
    }
    return null;
  }

  /// Próxima questão visível depois de [cod] na ordem da etapa.
  String? _depois(String? cod) {
    final todas = [for (final p in perguntasDa(etapa)) p['codigo'].toString()];
    final ps = paginas(etapa, escopo).toSet();
    final pos = cod == null ? -1 : todas.indexOf(cod);
    for (var i = pos + 1; i < todas.length; i++) {
      if (ps.contains(todas[i])) return todas[i];
    }
    return null;
  }

  String? _antes(String? cod) {
    final todas = [for (final p in perguntasDa(etapa)) p['codigo'].toString()];
    final ps = paginas(etapa, escopo).toSet();
    final pos = cod == null ? todas.length : todas.indexOf(cod);
    for (var i = pos - 1; i >= 0; i--) {
      if (ps.contains(todas[i])) return todas[i];
    }
    return null;
  }

  /// Avança. Devolve false se a questão atual tem erro (e passa a mostrá-lo).
  bool proxima() {
    if (codigo != null && errosDaQuestao(codigo!).isNotEmpty) {
      mostrarErros = true;
      notifyListeners();
      return false;
    }
    mostrarErros = false;
    final t = tipoEtapa(etapa);
    if (t == 'domicilio' || escopo != null) {
      final prox = _depois(codigo);
      if (prox != null) {
        codigo = prox;
        _mudou();
        return true;
      }
      if (escopo != null) {
        _concluirEscopo();
        _mudou();
        return true;
      }
    }
    final i = _proximaEtapa(etapa);
    if (i == null) {
      noResumo = true;
      _mudou();
    } else {
      irParaEtapa(i);
    }
    return true;
  }

  void anterior() {
    mostrarErros = false;
    final t = tipoEtapa(etapa);
    if (t == 'domicilio' || escopo != null) {
      final ant = _antes(codigo);
      if (ant != null) {
        codigo = ant;
        _mudou();
        return;
      }
      if (escopo != null) {
        voltarParaLista();
        return;
      }
    }
    final i = _etapaAnterior(etapa);
    if (i == null) return;
    etapa = i;
    escopo = null;
    codigo = tipoEtapa(i) == 'domicilio' ? _antes(null) : null;
    _mudou();
  }

  void abrirResumo() {
    noResumo = true;
    _mudou();
  }

  void fecharResumo() {
    noResumo = false;
    notifyListeners();
  }

  // ------------------------------------------------------------------
  // Moradores
  // ------------------------------------------------------------------

  /// Sugestão para o 1º morador: o nome do respondente (questão respondente).
  String? get nomeRespondente {
    final em = motor.etapaMoradores;
    final cod = em?['respondente']?.toString();
    if (cod == null) return null;
    final v = e.respostas[cod]?['valor'];
    return v is String && v.trim().isNotEmpty ? v.trim() : null;
  }

  void adicionarMorador(String nome) {
    e.moradores.add(Morador(ordem: e.moradores.length + 1, nome: nome.trim()));
    _mudou();
  }

  void renomearMorador(String cid, String nome) {
    e.morador(cid)?.nome = nome.trim();
    _mudou();
  }

  void removerMorador(String cid) {
    e.moradores.removeWhere((m) => m.clientId == cid);
    _reordenar();
    _mudou();
  }

  void moverMorador(int de, int para) {
    if (para > de) para--;
    final m = e.moradores.removeAt(de);
    e.moradores.insert(para, m);
    _reordenar();
    _mudou();
  }

  void _reordenar() {
    for (var i = 0; i < e.moradores.length; i++) {
      e.moradores[i].ordem = i + 1;
    }
  }

  /// Status do morador na etapa por morador: concluído também quando nada
  /// se aplica a ele nessa etapa.
  String statusMorador(int i, Morador m) {
    if (paginas(i, m.clientId).isEmpty) return 'concluido';
    return m.statusNaEtapa(i);
  }

  // ------------------------------------------------------------------
  // Repetições (@repetir)
  // ------------------------------------------------------------------

  List<Repeticao> repeticoes([int? i]) => e.grupos[grupoDa(i ?? etapa)] ?? const [];

  void adicionarRepeticao() {
    final g = grupoAtual;
    if (g == null) return;
    final lista = e.grupos.putIfAbsent(g, () => []);
    lista.add(Repeticao(indice: lista.length + 1));
    _mudou();
  }

  void removerRepeticao(String cid) {
    final g = grupoAtual;
    if (g == null) return;
    final lista = e.grupos[g] ?? [];
    lista.removeWhere((r) => r.clientId == cid);
    for (var i = 0; i < lista.length; i++) {
      lista[i].indice = i + 1;
    }
    _mudou();
  }

  /// Texto "X de N informados" quando a quantidade vem de uma questão.
  String? quantidadeEsperada([int? i]) {
    final et = etapas[i ?? etapa];
    final rep = et['repetir'];
    final por = rep is Map ? rep['por']?.toString() : null;
    if (por == null) return null;
    final v = e.respostas[por]?['valor'];
    final n = v is num ? v.toInt() : int.tryParse('${v ?? ''}');
    return n == null ? null : '${repeticoes(i).length} de $n informados';
  }

  // ------------------------------------------------------------------
  // Finalização
  // ------------------------------------------------------------------

  /// Erros que impedem finalizar: os do motor e moradores/itens não concluídos.
  List<({String mensagem, int? etapa, String? escopo, String? codigo})> pendencias() {
    final out = <({String mensagem, int? etapa, String? escopo, String? codigo})>[];
    int? etapaDe(String? cod, {bool morador = false, String? grupo}) {
      if (cod == null) {
        if (grupo != null) {
          for (var i = 0; i < etapas.length; i++) {
            if (grupoDa(i) == grupo) return i;
          }
        }
        for (var i = 0; i < etapas.length; i++) {
          if (tipoEtapa(i) == 'moradores') return i;
        }
        return null;
      }
      for (var i = 0; i < etapas.length; i++) {
        if (perguntasDa(i).any((p) => p['codigo'] == cod)) return i;
      }
      return null;
    }

    for (final x in av.erros) {
      final nome = x.morador != null ? (x.grupo != null ? nomeDoEscopo(x.morador, etapaDe(x.codigo, grupo: x.grupo)) : e.morador(x.morador!)?.nome) : null;
      out.add((
        mensagem: nome != null && nome.isNotEmpty ? '$nome: ${x.mensagem}' : x.mensagem,
        etapa: etapaDe(x.codigo, grupo: x.grupo),
        escopo: x.morador,
        codigo: x.codigo,
      ));
    }
    for (var i = 0; i < etapas.length; i++) {
      final t = tipoEtapa(i);
      if (t == 'morador' && _condicaoDaEtapa(i)) {
        for (final m in e.moradores) {
          if (statusMorador(i, m) != 'concluido') {
            out.add((
              mensagem: '${m.nome.isEmpty ? 'Morador ${m.ordem}' : m.nome}: "${tituloEtapa(i)}" não foi concluída.',
              etapa: i,
              escopo: null,
              codigo: null,
            ));
          }
        }
      } else if (t == 'grupo' && etapaAberta(i)) {
        for (final r in repeticoes(i)) {
          if (!r.concluida && paginas(i, r.clientId).isNotEmpty) {
            out.add((
              mensagem: '${EstruturaMotor.rotuloInstancia(etapas[i], r.indice)} não foi concluído.',
              etapa: i,
              escopo: null,
              codigo: null,
            ));
          }
        }
      }
    }
    return out;
  }

  bool get podeFinalizar => pendencias().isEmpty;

  /// Preenche auto=hora_fim, confere e põe na fila. false se houver pendência.
  bool finalizar() {
    final agora = DateTime.now();
    String dois(int n) => n.toString().padLeft(2, '0');
    for (var i = 0; i < etapas.length; i++) {
      if (tipoEtapa(i) != 'domicilio') continue;
      for (final p in perguntasDa(i)) {
        if (p['auto'] == 'hora_fim') {
          e.respostas[p['codigo'].toString()] = {'valor': '${dois(agora.hour)}:${dois(agora.minute)}'};
        }
      }
    }
    av = Envio.avaliar(f, e, motor);
    if (!podeFinalizar) {
      notifyListeners();
      return false;
    }
    if (e.serverId != null || e.enviadaEm != null) e.editadaEm = agora;
    e.finalizadaEm ??= agora;
    e.status = Entrevista.pendente;
    e.tentativas = 0;
    e.ultimoErro = null;
    _mudou();
    return true;
  }
}
