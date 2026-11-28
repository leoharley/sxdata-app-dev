// Motor dos formulários estruturados (domicílio, moradores e repetições): a
// partir da definição publicada e das respostas, decide o que é visível,
// recalcula os campos calculados, valida tipos e obrigatoriedade e levanta
// alertas.
//
// Porte fiel de application/libraries/Estrutura_motor.php (painel). O
// servidor confere cada envio com o motor dele; o que divergir vai para a
// fila de revisão.
//
// Respostas: {codigo: {'valor': ..., 'nsnr': bool, 'complementos': {opcao: txt}, 'complemento': txt}}
// Moradores: [{'client_id', 'ordem', 'nome', 'respostas'}]

import 'expressao.dart';

/// Erro ou alerta de uma questão (ou da entrevista, com codigo == null).
class Pendencia {
  final String? codigo;
  final String? morador;
  final String? grupo;
  final String mensagem;
  const Pendencia(this.codigo, this.morador, this.mensagem, [this.grupo]);

  Map<String, dynamic> toJson() => {
        'codigo': codigo,
        'morador': morador,
        if (grupo != null) 'grupo': grupo,
        'mensagem': mensagem,
      };

  @override
  String toString() => mensagem;
}

class Avaliacao {
  final Map<String, bool> visiveisDomicilio = {};
  final Map<String, Map<String, bool>> visiveisMoradores = {};
  final Map<String, Map<String, Map<String, bool>>> visiveisGrupos = {};
  final Map<String, Resultado> calculadosDomicilio = {};
  final Map<String, Map<String, Resultado>> calculadosMoradores = {};
  final Map<String, Map<String, Map<String, Resultado>>> calculadosGrupos = {};
  final Map<String, List<Map<String, dynamic>>> opcoesDomicilio = {};
  final Map<String, Map<String, List<Map<String, dynamic>>>> opcoesMoradores = {};
  final Map<String, Map<String, Map<String, List<Map<String, dynamic>>>>> opcoesGrupos = {};
  final List<Pendencia> erros = [];
  final List<Pendencia> alertas = [];
  final List<Map<String, String?>> descartadas = [];

  /// Visibilidade no escopo: domicílio (morador == null e grupo == null),
  /// um morador ou uma repetição de um grupo.
  Map<String, bool> visiveis({String? morador, String? grupo}) {
    if (grupo != null) return visiveisGrupos[grupo]?[morador] ?? const {};
    if (morador != null) return visiveisMoradores[morador] ?? const {};
    return visiveisDomicilio;
  }

  Map<String, Resultado> calculados({String? morador, String? grupo}) {
    if (grupo != null) return calculadosGrupos[grupo]?[morador] ?? const {};
    if (morador != null) return calculadosMoradores[morador] ?? const {};
    return calculadosDomicilio;
  }

  List<Map<String, dynamic>>? opcoes(String codigo, {String? morador, String? grupo}) {
    if (grupo != null) return opcoesGrupos[grupo]?[morador]?[codigo];
    if (morador != null) return opcoesMoradores[morador]?[codigo];
    return opcoesDomicilio[codigo];
  }

  List<Pendencia> errosDe({String? morador, String? grupo}) => erros
      .where((e) => e.morador == morador && e.grupo == grupo)
      .toList();
}

class _Indice {
  final Map<String, dynamic> p;
  final String nivel;
  final String? etapaSe;
  _Indice(this.p, this.nivel, this.etapaSe);
}

class EstruturaMotor {
  static const tipos = [
    'texto', 'texto_longo', 'inteiro', 'decimal', 'moeda', 'data', 'hora', 'telefone', 'cpf',
    'cnpj', 'unica', 'multipla', 'composto', 'lista', 'calculado', 'foto', 'coordenadas', 'mensagem'
  ];

  /// Tipos que o entrevistador não responde.
  static const semResposta = ['calculado', 'mensagem'];

  final Map<String, dynamic> definicao;
  final Map<String, _Indice> _idx = {};
  final Map<String, List<String>> _seq = {'domicilio': [], 'morador': []};
  Map<String, dynamic>? _etapaMoradores;
  final Map<String, Map<String, dynamic>> _grupos = {};

  EstruturaMotor(this.definicao) {
    for (final e in (definicao['etapas'] as List? ?? const [])) {
      final etapa = Map<String, dynamic>.from(e as Map);
      if (etapa['tipo'] == 'moradores') {
        _etapaMoradores = etapa;
        continue;
      }
      var nivel = (etapa['nivel'] ?? 'domicilio').toString();
      if (nivel == 'grupo') {
        nivel = 'grupo:${etapa['grupo']}';
        _grupos[etapa['grupo'].toString()] = etapa;
      } else if (nivel != 'morador') {
        nivel = 'domicilio';
      }
      _seq.putIfAbsent(nivel, () => []);
      for (final q in (etapa['perguntas'] as List? ?? const [])) {
        final p = Map<String, dynamic>.from(q as Map);
        final codigo = p['codigo'].toString();
        _idx[codigo] = _Indice(p, nivel, _textoOuNull(etapa['se']));
        _seq[nivel]!.add(codigo);
      }
    }
  }

  static String? _textoOuNull(dynamic v) {
    if (v == null) return null;
    final s = v.toString();
    return s.isEmpty ? null : s;
  }

  Map<String, dynamic>? pergunta(String codigo) => _idx[codigo]?.p;
  String? nivel(String codigo) => _idx[codigo]?.nivel;
  String? etapaSe(String codigo) => _idx[codigo]?.etapaSe;
  List<String> sequencia(String nivel) => _seq[nivel] ?? const [];
  bool get temMoradores => _etapaMoradores != null;
  Map<String, dynamic>? get etapaMoradores => _etapaMoradores;
  Map<String, Map<String, dynamic>> get grupos => _grupos;

  /// Avalia a entrevista inteira.
  Avaliacao avaliar(
    Map<String, Map<String, dynamic>> respostas, {
    List<Map<String, dynamic>> moradores = const [],
    Map<String, List<Map<String, dynamic>>> grupos = const {},
    Map<String, dynamic> contexto = const {},
  }) {
    final dom = Escopo._(this, 'domicilio', respostas, null, null);
    dom._contexto = contexto;
    final escopos = <String, Escopo>{};
    final ordenados = [...moradores]
      ..sort((a, b) => _int(a['ordem']).compareTo(_int(b['ordem'])));
    for (var i = 0; i < ordenados.length; i++) {
      final m = ordenados[i];
      final cid = (m['client_id'] ?? 'm${i + 1}').toString();
      escopos[cid] = Escopo._(this, 'morador', _respostas(m['respostas']), m, dom);
    }
    dom._moradores = escopos.values.toList();
    final escGrupos = <String, Map<String, Escopo>>{};
    for (final g in _grupos.keys) {
      final etapa = _grupos[g]!;
      final lista = [...(grupos[g] ?? const <Map<String, dynamic>>[])]
        ..sort((a, b) => _int(a['indice']).compareTo(_int(b['indice'])));
      escGrupos[g] = {};
      for (var i = 0; i < lista.length; i++) {
        final inst = lista[i];
        final cid = (inst['client_id'] ?? '$g${i + 1}').toString();
        escGrupos[g]![cid] = Escopo._(this, 'grupo:$g', _respostas(inst['respostas']),
            {...inst, 'nome': rotuloInstancia(etapa, i + 1)}, dom);
      }
    }
    dom._grupos = {for (final e in escGrupos.entries) e.key: e.value.values.toList()};

    final r = Avaliacao();
    _percorrer(dom, null, null, r);
    escopos.forEach((cid, esc) => _percorrer(esc, cid, null, r));
    escGrupos.forEach((g, lista) {
      lista.forEach((cid, esc) => _percorrer(esc, cid, g, r));
      _checarGrupo(g, lista.length, dom, r);
    });

    // A lista de moradores pode ter "se" (ex.: recusa na abordagem): fechada, não cobra moradores nem regras.
    final em = _etapaMoradores;
    final seLista = _textoOuNull(em?['se']);
    if (em != null && (seLista == null || dom.condicao(seLista))) {
      if (escopos.isEmpty) {
        r.erros.add(const Pendencia(null, null, 'Cadastre ao menos um morador.'));
      }
      for (var i = 0; i < ordenados.length; i++) {
        final m = ordenados[i];
        if ((m['nome'] ?? '').toString().trim().isEmpty) {
          r.erros.add(Pendencia(null, (m['client_id'] ?? '').toString(), 'Morador ${i + 1} sem nome.'));
        }
      }
      final declaradoCod = _textoOuNull(em['declarado']);
      if (declaradoCod != null && _idx.containsKey(declaradoCod)) {
        final declarado = dom.valor(declaradoCod);
        if (Expressao.numerico(declarado) && Expressao.paraNumero(declarado)!.toInt() != escopos.length) {
          r.alertas.add(Pendencia(
              declaradoCod,
              null,
              'Foram informadas ${Expressao.paraNumero(declarado)!.toInt()} pessoas na questão '
              '${_numero(declaradoCod)}, mas a lista tem ${escopos.length} morador(es).'));
        }
      }
      for (final regra in (em['regras'] as List? ?? const [])) {
        final rg = regra as Map;
        if (dom.condicao(rg['se'].toString())) {
          final item = Pendencia(null, null, rg['mensagem'].toString());
          if (rg['bloqueia'] == true) {
            r.erros.add(item);
          } else {
            r.alertas.add(item);
          }
        }
      }
    }
    return r;
  }

  /// Condição avaliada no escopo do domicílio (ex.: o "se" de uma etapa).
  bool condicaoDomicilio(
    String expr,
    Map<String, Map<String, dynamic>> respostas, {
    List<Map<String, dynamic>> moradores = const [],
    Map<String, dynamic> contexto = const {},
  }) {
    final dom = Escopo._(this, 'domicilio', respostas, null, null);
    dom._contexto = contexto;
    dom._moradores = [
      for (var i = 0; i < moradores.length; i++)
        Escopo._(this, 'morador', _respostas(moradores[i]['respostas']), moradores[i], dom)
    ];
    return dom.condicao(expr);
  }

  /// Quantidade de repetições: pelo número informado numa questão, e o máximo.
  void _checarGrupo(String g, int n, Escopo dom, Avaliacao r) {
    final etapa = _grupos[g]!;
    final rep = Map<String, dynamic>.from(etapa['repetir'] as Map? ?? const {});
    final se = _textoOuNull(etapa['se']);
    final ativa = se == null || dom.condicao(se);
    final titulo = _textoOuNull(etapa['titulo']) ?? g;
    if (!ativa) return;
    final por = _textoOuNull(rep['por']);
    if (por != null && _idx.containsKey(por)) {
      final esperado = dom.valor(por);
      if (Expressao.numerico(esperado) && Expressao.paraNumero(esperado)!.toInt() != n) {
        r.erros.add(Pendencia(null, null,
            '"$titulo": a questão ${_numero(por)} informa ${Expressao.paraNumero(esperado)!.toInt()}, mas há $n preenchido(s).', g));
      }
    }
    final max = _int(rep['max']);
    if (max > 0 && n > max) {
      r.erros.add(Pendencia(null, null, '"$titulo": no máximo $max.', g));
    }
    final min = _int(rep['min']);
    if (min > 0 && n < min) {
      r.erros.add(Pendencia(null, null, '"$titulo": preencha ao menos $min.', g));
    }
  }

  static String rotuloInstancia(Map<String, dynamic> etapa, int n) {
    final rep = etapa['repetir'] as Map?;
    final titulo = _textoOuNull(etapa['titulo']) ?? 'Item';
    final r = (rep?['rotulo'] ?? '$titulo {n}').toString();
    return r.replaceAll('{n}', '$n');
  }

  void _percorrer(Escopo esc, String? cid, String? grupo, Avaliacao r) {
    final vis = <String, bool>{};
    final calc = <String, Resultado>{};
    final opc = <String, List<Map<String, dynamic>>>{};
    Pendencia item(String codigo, String msg) => Pendencia(codigo, cid, msg, grupo);
    for (final codigo in _seq[esc.nivel] ?? const <String>[]) {
      final p = _idx[codigo]!.p;
      final visivel = esc.visivel(codigo);
      vis[codigo] = visivel;
      final resp = esc.resposta(codigo);
      if (!visivel) {
        if (resp != null && respondida(resp)) {
          r.descartadas.add({'codigo': codigo, 'morador': cid, if (grupo != null) 'grupo': grupo});
        }
        continue;
      }
      if (p['tipo'] == 'calculado') {
        calc[codigo] = esc.calculo(codigo);
        continue;
      }
      if (_textoOuNull(p['opcoes_de']) != null) {
        opc[codigo] = esc.opcoesPermitidas(codigo);
      }
      for (final msg in validarResposta(p, resp, esc)) {
        r.erros.add(item(codigo, msg));
      }
      for (final a in (p['alertas'] as List? ?? const [])) {
        final al = a as Map;
        if (esc.condicao(al['se'].toString())) {
          r.alertas.add(item(codigo, al['mensagem'].toString()));
        }
      }
      if (p['tipo'] == 'cpf' &&
          resp != null &&
          resp['nsnr'] != true &&
          _temTexto(resp['valor']) &&
          !cpfValido(resp['valor'].toString())) {
        r.alertas.add(item(codigo, 'CPF com dígito verificador inválido na questão ${p['numero'] ?? codigo}.'));
      }
    }
    if (grupo != null) {
      r.visiveisGrupos.putIfAbsent(grupo, () => {})[cid!] = vis;
      r.calculadosGrupos.putIfAbsent(grupo, () => {})[cid] = calc;
      r.opcoesGrupos.putIfAbsent(grupo, () => {})[cid] = opc;
    } else if (cid == null) {
      r.visiveisDomicilio.addAll(vis);
      r.calculadosDomicilio.addAll(calc);
      r.opcoesDomicilio.addAll(opc);
    } else {
      r.visiveisMoradores[cid] = vis;
      r.calculadosMoradores[cid] = calc;
      r.opcoesMoradores[cid] = opc;
    }
  }

  static bool obrigatoria(Map<String, dynamic> p) =>
      !p.containsKey('obrigatoria') || p['obrigatoria'] == true || p['obrigatoria'] == null;

  /// Mensagens de erro da resposta de uma pergunta visível.
  List<String> validarResposta(Map<String, dynamic> p, Map<String, dynamic>? resp, Escopo esc) {
    final tipo = p['tipo'];
    if (semResposta.contains(tipo) || p['oculta'] == true) return const [];
    final n = p['numero'] ?? p['codigo'];
    if (resp == null || !respondida(resp)) {
      return obrigatoria(p) ? ['Questão $n é obrigatória.'] : const [];
    }
    if (resp['nsnr'] == true) {
      return p['nsnr'] == true ? const [] : ['Questão $n não aceita NS/NR.'];
    }
    final v = resp['valor'];
    final erros = <String>[];
    String digitos(dynamic x) => x.toString().replaceAll(RegExp(r'\D'), '');
    switch (tipo) {
      case 'inteiro':
        final x = Expressao.paraNumero(v is String || v is num ? v : null);
        if (x == null || x.toDouble() != x.toDouble().truncateToDouble()) {
          erros.add('Questão $n: informe um número inteiro.');
        } else if (x < 0) {
          erros.add('Questão $n: o valor não pode ser negativo.');
        }
        break;
      case 'decimal':
      case 'moeda':
        final x = Expressao.paraNumero(v is String || v is num ? v : null);
        if (x == null) {
          erros.add('Questão $n: informe um número.');
        } else if (x < 0) {
          erros.add('Questão $n: o valor não pode ser negativo.');
        }
        break;
      case 'data':
        final m = v is String ? RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(v) : null;
        if (m == null || !Expressao.dataValida(int.parse(m[1]!), int.parse(m[2]!), int.parse(m[3]!))) {
          erros.add('Questão $n: data inválida.');
        }
        break;
      case 'hora':
        if (v is! String || !RegExp(r'^([01]\d|2[0-3]):[0-5]\d$').hasMatch(v)) {
          erros.add('Questão $n: hora inválida (use HH:MM).');
        }
        break;
      case 'cpf':
        if (digitos(v).length != 11) erros.add('Questão $n: o CPF deve ter 11 dígitos.');
        break;
      case 'cnpj':
        if (digitos(v).length != 14) erros.add('Questão $n: o CNPJ deve ter 14 dígitos.');
        break;
      case 'telefone':
        final d = digitos(v).length;
        if (d < 10 || d > 11) erros.add('Questão $n: telefone deve ter DDD e 8 ou 9 dígitos.');
        break;
      case 'unica':
        final ok = esc.opcoesPermitidas(p['codigo'].toString()).map((o) => o['valor']).toList();
        if (v is! String || !ok.contains(v)) {
          erros.add('Questão $n: opção inválida.');
        } else {
          erros.addAll(_checarComplementos(p, [v], resp));
        }
        break;
      case 'multipla':
        final ok = esc.opcoesPermitidas(p['codigo'].toString()).map((o) => o['valor']).toList();
        if (v is! List || v.isEmpty) {
          erros.add('Questão $n: marque ao menos uma opção.');
          break;
        }
        final maxOpcoes = _int(p['max_opcoes']);
        if (maxOpcoes > 0 && v.length > maxOpcoes) {
          erros.add('Questão $n: marque no máximo $maxOpcoes opções.');
        }
        for (final x in v) {
          if (!ok.contains(x)) erros.add('Questão $n: opção inválida ($x).');
        }
        for (final o in (p['opcoes'] as List? ?? const [])) {
          if (o['exclusiva'] == true && v.contains(o['valor']) && v.length > 1) {
            erros.add('Questão $n: "${o['texto']}" não pode ser marcada junto com outras opções.');
          }
        }
        erros.addAll(_checarComplementos(p, v, resp));
        break;
      case 'composto':
        if (v is! Map) {
          erros.add('Questão $n: resposta inválida.');
          break;
        }
        for (final c in (p['campos'] as List? ?? const [])) {
          final x = v[c['codigo']];
          if (x == null || x == '') {
            erros.add('Questão $n: preencha ${c['rotulo']}.');
          } else if (const ['inteiro', 'decimal', 'moeda'].contains(c['tipo'] ?? 'texto') &&
              (!Expressao.numerico(x) || Expressao.paraNumero(x)! < 0)) {
            erros.add('Questão $n: ${c['rotulo']} deve ser um número.');
          }
        }
        break;
      case 'lista':
        if (v is! List || !_temTexto(v.map((e) => e?.toString() ?? '').join(''))) {
          erros.add('Questão $n: informe ao menos um item.');
        } else if (v.length > (p['itens'] == null ? 99 : _int(p['itens']))) {
          erros.add('Questão $n: no máximo ${_int(p['itens'])} itens.');
        }
        break;
      case 'coordenadas':
        final lat = v is Map ? v['lat'] : null;
        final lng = v is Map ? v['lng'] : null;
        if (!Expressao.numerico(lat) ||
            !Expressao.numerico(lng) ||
            Expressao.paraNumero(lat)!.abs() > 90 ||
            Expressao.paraNumero(lng)!.abs() > 180) {
          erros.add('Questão $n: coordenadas inválidas.');
        }
        break;
    }
    if (p['validacao'] == 'anos_virgula' &&
        v is String &&
        !RegExp(r'^\s*(19|20)\d{2}(\s*[,;]\s*(19|20)\d{2})*\s*$').hasMatch(v)) {
      erros.add('Questão $n: informe os anos com 4 dígitos, separados por vírgula (ex.: 2019, 2022).');
    }
    final comp = p['complemento'];
    if (comp is Map && comp['obrigatorio'] == true && !_temTexto(resp['complemento'])) {
      erros.add('Questão $n: preencha "${comp['rotulo']}".');
    }
    return erros;
  }

  List<String> _checarComplementos(Map<String, dynamic> p, List marcadas, Map<String, dynamic> resp) {
    final erros = <String>[];
    final comps = resp['complementos'] is Map ? resp['complementos'] as Map : const {};
    for (final o in (p['opcoes'] as List? ?? const [])) {
      final oc = o['complemento'];
      if (oc is! Map || !marcadas.contains(o['valor'])) continue;
      final c = comps[o['valor']];
      final tipo = oc['tipo'] ?? 'texto';
      final n = p['numero'] ?? p['codigo'];
      if (!_temTexto(c is String || c is num ? c.toString() : null)) {
        if (!oc.containsKey('obrigatorio') || oc['obrigatorio'] != false) {
          erros.add('Questão $n: preencha "${oc['rotulo']}" da opção "${o['texto']}".');
        }
      } else if (tipo == 'inteiro' && (!Expressao.numerico(c) || Expressao.paraNumero(c)!.toInt() < 0)) {
        erros.add('Questão $n: "${oc['rotulo']}" deve ser um número.');
      }
    }
    return erros;
  }

  String _numero(String codigo) => (_idx[codigo]?.p['numero'] ?? codigo).toString();

  static bool respondida(Map<String, dynamic>? resp) {
    if (resp == null) return false;
    if (resp['nsnr'] == true) return true;
    return Expressao.preenchido(resp['valor']);
  }

  static bool _temTexto(dynamic v) => (v is String || v is num || v is bool) && v.toString().trim().isNotEmpty;

  static int _int(dynamic v) {
    if (v is int) return v;
    if (v is num) return v.toInt();
    return Expressao.paraNumero(v)?.toInt() ?? 0;
  }

  static Map<String, Map<String, dynamic>> _respostas(dynamic r) {
    if (r is! Map) return {};
    return {
      for (final e in r.entries)
        if (e.value is Map) e.key.toString(): Map<String, dynamic>.from(e.value as Map)
    };
  }

  static bool cpfValido(String cpf) {
    final c = cpf.replaceAll(RegExp(r'\D'), '');
    if (c.length != 11 || RegExp(r'^(\d)\1{10}$').hasMatch(c)) return false;
    for (var t = 9; t < 11; t++) {
      var s = 0;
      for (var i = 0; i < t; i++) {
        s += int.parse(c[i]) * ((t + 1) - i);
      }
      if (int.parse(c[t]) != ((10 * s) % 11) % 10) return false;
    }
    return true;
  }

  /// Texto da pergunta com o nome do morador no lugar de [NOME].
  static String textoPara(Map<String, dynamic> p, String? nome) => (p['texto'] ?? '')
      .toString()
      .replaceAll('[NOME]', nome != null && nome.isNotEmpty ? nome : 'o(a) morador(a)');
}

/// Escopo de avaliação: o domicílio, um morador ou uma repetição (que
/// enxergam também as respostas do domicílio). Memoriza visibilidade e
/// cálculos.
class Escopo {
  final String nivel;
  final EstruturaMotor _motor;
  final Map<String, Map<String, dynamic>> _respostas;
  final Map<String, dynamic>? morador;
  final Escopo? _pai;
  List<Escopo> _moradores = const [];
  Map<String, List<Escopo>> _grupos = const {};
  Map<String, dynamic> _contexto = const {};
  final Map<String, bool> _memoVis = {};
  final Map<String, Resultado> _memoCalc = {};
  final Set<String> _emCurso = {};

  Escopo._(this._motor, this.nivel, this._respostas, this.morador, this._pai);

  Escopo get _raiz => _pai ?? this;

  Map<String, dynamic>? resposta(String codigo) => _respostas[codigo];

  Expressao _expressao() => Expressao(
        (nome, ev) => valor(nome, ev),
        (grupo) => [
          for (final m in grupo == null ? escoposMoradores() : escoposGrupo(grupo))
            (String nome, Expressao ev) => m.valor(nome, ev)
        ],
      );

  List<Escopo> escoposMoradores() =>
      nivel == 'domicilio' ? _moradores : (_pai?.escoposMoradores() ?? const []);

  List<Escopo> escoposGrupo(String g) =>
      nivel == 'domicilio' ? (_grupos[g] ?? const []) : (_pai?.escoposGrupo(g) ?? const []);

  bool condicao(String texto) {
    try {
      return _expressao().condicao(texto);
    } on ExpressaoInvalida {
      return false;
    }
  }

  /// Valor de uma pergunta neste escopo, como a linguagem enxerga.
  dynamic valor(String codigo, [Expressao? ev]) {
    final nv = _motor.nivel(codigo);
    if (nv == null) {
      if (codigo.startsWith('ent_')) {
        final e = _raiz._contexto['entrevistado'];
        final v = e is Map ? e[codigo.substring(4)] : null;
        return v == '' ? null : v;
      }
      return null;
    }
    if (nv != nivel) {
      return (nv == 'domicilio' && _pai != null) ? _pai.valor(codigo, ev) : null;
    }
    if (!visivel(codigo)) return null;
    final p = _motor.pergunta(codigo)!;
    if (p['tipo'] == 'calculado') {
      final c = calculo(codigo);
      if (c.incompleto && ev != null) ev.marcarIncompleto();
      return c.valor;
    }
    final r = resposta(codigo);
    if (r == null) return null;
    if (r['nsnr'] == true) return nsnr;
    final v = r['valor'];
    if (const ['inteiro', 'decimal', 'moeda'].contains(p['tipo'])) {
      return Expressao.numerico(v) ? Expressao.paraNumero(v) : null;
    }
    return v;
  }

  bool visivel(String codigo) {
    final memo = _memoVis[codigo];
    if (memo != null) return memo;
    if (_emCurso.contains('v$codigo')) return false; // referência circular
    _emCurso.add('v$codigo');
    final p = _motor.pergunta(codigo)!;
    final etapaSe = _motor.etapaSe(codigo);
    final exibir = EstruturaMotor._textoOuNull(p['exibir_se']);
    var ok = (etapaSe == null || condicao(etapaSe)) && (exibir == null || condicao(exibir));
    if (ok) {
      final seq = _motor.sequencia(nivel);
      final pos = seq.indexOf(codigo);
      for (var i = 0; i < pos && ok; i++) {
        final q = _motor.pergunta(seq[i])!;
        final pular = q['pular'];
        if (pular is! Map) continue;
        final destino = seq.indexOf(pular['para'].toString());
        if (destino != -1 && destino > pos && visivel(seq[i]) && condicao(pular['se'].toString())) {
          ok = false;
        }
      }
    }
    _emCurso.remove('v$codigo');
    return _memoVis[codigo] = ok;
  }

  /// Valor de um campo calculado, com o arredondamento do formato.
  Resultado calculo(String codigo) {
    final memo = _memoCalc[codigo];
    if (memo != null) return memo;
    if (_emCurso.contains('c$codigo')) return const Resultado(null, false);
    _emCurso.add('c$codigo');
    final p = _motor.pergunta(codigo)!;
    Resultado r;
    try {
      r = _expressao().avaliar((p['formula'] ?? '').toString());
    } on ExpressaoInvalida {
      r = const Resultado(null, false);
    }
    var v = r.valor;
    if (v is num) {
      final fmt = (p['formato'] ?? 'decimal').toString();
      if (fmt == 'inteiro' || fmt == 'duracao') {
        v = Expressao.arredondar(v).toInt();
      } else if (fmt != 'auto' || v is double) {
        v = Expressao.arredondar(v, 2);
      }
    } else if (v is bool) {
      v = v ? 1 : 0;
    }
    _emCurso.remove('c$codigo');
    return _memoCalc[codigo] = Resultado(v, r.incompleto);
  }

  /// Opções que podem ser escolhidas (com "opcoes_de", só as marcadas na outra).
  List<Map<String, dynamic>> opcoesPermitidas(String codigo) {
    final p = _motor.pergunta(codigo)!;
    final opcoes = [for (final o in (p['opcoes'] as List? ?? const [])) Map<String, dynamic>.from(o as Map)];
    final de = EstruturaMotor._textoOuNull(p['opcoes_de']);
    if (de == null) return opcoes;
    final origem = valor(de);
    final marcadas = origem is List
        ? origem
        : (origem != null && !identical(origem, nsnr) ? [origem] : const []);
    return opcoes.where((o) => o['sempre'] == true || marcadas.contains(o['valor'])).toList();
  }
}
