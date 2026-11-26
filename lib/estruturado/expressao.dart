// Linguagem de expressões dos formulários estruturados: a mesma serve para
// condição de exibição, pulo, alerta, regra de validação e campo calculado.
//
// Porte fiel de application/libraries/Expressao.php (painel). Os casos de
// test/fixtures/expressoes.json valem para os dois motores: o servidor
// recalcula tudo e manda para revisão o que divergir.
//
// Valores: número, texto, lista (múltipla escolha), nulo (sem resposta ou
// pergunta não aplicável) e NS/NR. Na conta, nulo vale 0 e NS/NR também vale
// 0, mas marca o resultado como incompleto.

/// Marcador da resposta "NS/NR" (não sabe / não respondeu).
class Nsnr {
  const Nsnr._();
  @override
  String toString() => 'NS/NR';
}

const Object nsnr = Nsnr._();

class ExpressaoInvalida implements Exception {
  final String mensagem;
  ExpressaoInvalida(this.mensagem);
  @override
  String toString() => mensagem;
}

/// Resolve o valor de um nome no escopo atual. [ev] permite repassar o
/// "incompleto" de um campo calculado.
typedef Resolvedor = dynamic Function(String nome, Expressao ev);

/// Lista de resolvedores, um por morador (grupo == null) ou por repetição.
typedef Moradores = List<Resolvedor> Function(String? grupo);

class Resultado {
  final dynamic valor;
  final bool incompleto;
  const Resultado(this.valor, this.incompleto);
  Map<String, dynamic> toJson() => {'valor': valor, 'incompleto': incompleto};
  @override
  String toString() => 'Resultado($valor, incompleto: $incompleto)';
}

class Expressao {
  static const palavras = [
    'e', 'ou', 'nao', 'em', 'fora_de', 'contem', 'comeca', 'verdadeiro', 'falso', 'nulo'
  ];

  static const funcoesMorador = [
    'soma_moradores', 'contar_moradores', 'existe_morador', 'todos_moradores',
    'soma_grupo', 'contar_grupo', 'existe_grupo', 'todos_grupo'
  ];

  static const funcoes = [
    'soma', 'min', 'max', 'arred', 'div', 'abs', 'se', 'preenchido', 'vazio', 'nsnr',
    'tem_valor', 'contar', 'idade', 'duracao', 'soma_moradores', 'contar_moradores',
    'existe_morador', 'todos_moradores', 'soma_grupo', 'contar_grupo', 'existe_grupo', 'todos_grupo'
  ];

  static final Map<String, List> _cache = {};

  bool _incompleto = false;
  Resolvedor _resolver;
  final Moradores? _moradores;

  Expressao(this._resolver, [this._moradores]);

  // ------------------------------------------------------------------
  // API
  // ------------------------------------------------------------------

  /// Compila (com cache) e devolve a árvore. Lança [ExpressaoInvalida].
  static List compilar(String texto) {
    return _cache.putIfAbsent(texto, () => _Parser(tokens(texto)).tudo());
  }

  static bool valida(String texto) {
    try {
      compilar(texto);
      return true;
    } on ExpressaoInvalida {
      return false;
    }
  }

  Resultado avaliar(String texto) {
    _incompleto = false;
    final v = _ev(compilar(texto));
    return Resultado(identical(v, nsnr) ? null : v, _incompleto);
  }

  bool condicao(String texto) {
    _incompleto = false;
    return verdade(_ev(compilar(texto)));
  }

  void marcarIncompleto() => _incompleto = true;

  // ------------------------------------------------------------------
  // Avaliação
  // ------------------------------------------------------------------

  dynamic _ev(List n) {
    switch (n[0]) {
      case 'num':
      case 'str':
      case 'bool':
        return n[1];
      case 'nulo':
        return null;
      case 'ref':
        return _resolver(n[1] as String, this);
      case 'lista':
        return [for (final item in n[1] as List) _ev(item as List)];
      case 'neg':
        return -_num(_ev(n[1] as List));
      case 'nao':
        return !verdade(_ev(n[1] as List));
      case 'e':
        return verdade(_ev(n[1] as List)) && verdade(_ev(n[2] as List));
      case 'ou':
        return verdade(_ev(n[1] as List)) || verdade(_ev(n[2] as List));
      case 'bin':
        return _binario(n[1] as String, _ev(n[2] as List), _ev(n[3] as List));
      case 'call':
        return _funcao(n[1] as String, (n[2] as List).cast<List>());
    }
    throw ExpressaoInvalida('Nó desconhecido: ${n[0]}');
  }

  dynamic _binario(String op, dynamic a, dynamic b) {
    switch (op) {
      case '+':
        return _num(a) + _num(b);
      case '-':
        return _num(a) - _num(b);
      case '*':
        return _num(a) * _num(b);
      case '/':
        final d = _num(b);
        return d == 0 ? null : _dividir(_num(a), d);
      case '==':
        return _igual(a, b);
      case '!=':
        return !_igual(a, b);
      case '>':
      case '>=':
      case '<':
      case '<=':
        if (!numerico(a) || !numerico(b)) return false;
        final x = paraNumero(a)!.toDouble();
        final y = paraNumero(b)!.toDouble();
        return op == '>' ? x > y : (op == '>=' ? x >= y : (op == '<' ? x < y : x <= y));
      case 'em':
        return _em(a, b);
      case 'fora_de':
        return !_em(a, b);
      case 'contem':
        return _contem(a, b);
      case 'comeca':
        return _comeca(a, b);
    }
    throw ExpressaoInvalida('Operador desconhecido: $op');
  }

  /// Como no PHP: divisão exata entre inteiros dá inteiro.
  static num _dividir(num a, num b) {
    if (a is int && b is int && a % b == 0) return a ~/ b;
    return a / b;
  }

  dynamic _funcao(String nome, List<List> args) {
    if (funcoesMorador.contains(nome)) return _porMorador(nome, args);
    if (nome == 'se') {
      if (args.length != 3) {
        throw ExpressaoInvalida('se() precisa de 3 argumentos: se(condição, valor_se_sim, valor_se_não).');
      }
      return verdade(_ev(args[0])) ? _ev(args[1]) : _ev(args[2]);
    }
    final v = [for (final a in args) _ev(a)];
    dynamic arg(int i) => i < v.length ? v[i] : null;
    switch (nome) {
      case 'soma':
        num t = 0;
        for (final x in _achatar(v)) {
          t += _num(x);
        }
        return t;
      case 'min':
      case 'max':
        final nums = <double>[];
        for (final x in _achatar(v)) {
          if (identical(x, nsnr)) {
            _incompleto = true;
            continue;
          }
          if (numerico(x)) nums.add(paraNumero(x)!.toDouble());
        }
        if (nums.isEmpty) return null;
        return nums.reduce((p, c) => nome == 'min' ? (c < p ? c : p) : (c > p ? c : p));
      case 'abs':
        return _num(arg(0)).abs();
      case 'arred':
        if (arg(0) == null) return null;
        final casas = arg(1) == null ? 0 : _num(arg(1)).toInt();
        return arredondar(_num(arg(0)), casas);
      case 'div':
        final den = _num(arg(1));
        final nu = _num(arg(0));
        return den == 0 ? null : _dividir(nu, den);
      case 'preenchido':
        return preenchido(arg(0));
      case 'vazio':
        return !preenchido(arg(0));
      case 'nsnr':
        return identical(arg(0), nsnr);
      case 'tem_valor':
        return preenchido(arg(0)) && !identical(arg(0), nsnr);
      case 'contar':
        final x = arg(0);
        if (x is List) return x.length;
        return preenchido(x) && !identical(x, nsnr) ? 1 : 0;
      case 'idade':
        return idade(arg(0), arg(1));
      case 'duracao':
        return duracao(arg(0), arg(1));
    }
    throw ExpressaoInvalida('Função desconhecida: $nome()');
  }

  dynamic _porMorador(String nome, List<List> args) {
    String? grupo;
    if (nome.endsWith('_grupo')) {
      grupo = args.isNotEmpty ? _texto(_ev(args[0])) : '';
      if (grupo.isEmpty) {
        throw ExpressaoInvalida('$nome() precisa do código do grupo entre aspas.');
      }
      args = args.sublist(1);
      nome = const {
        'soma_grupo': 'soma_moradores',
        'contar_grupo': 'contar_moradores',
        'existe_grupo': 'existe_morador',
        'todos_grupo': 'todos_moradores',
      }[nome]!;
    }
    final lista = _moradores != null ? _moradores(grupo) : const <Resolvedor>[];
    final externo = _resolver;
    num total = 0;
    var conta = 0;
    var existe = false;
    var todos = true;
    for (final resolverMorador in lista) {
      _resolver = resolverMorador;
      try {
        if (nome == 'soma_moradores') {
          if (args.isEmpty) {
            throw ExpressaoInvalida('soma_moradores() precisa de uma expressão.');
          }
          if (args.length > 1 && !verdade(_ev(args[1]))) continue;
          total += _num(_ev(args[0]));
        } else {
          final ok = args.isNotEmpty ? verdade(_ev(args[0])) : true;
          if (ok) {
            conta++;
            existe = true;
          } else {
            todos = false;
          }
        }
      } finally {
        _resolver = externo;
      }
    }
    switch (nome) {
      case 'soma_moradores':
        return total;
      case 'contar_moradores':
        return conta;
      case 'existe_morador':
        return existe;
      default:
        return todos;
    }
  }

  // ------------------------------------------------------------------
  // Semântica dos valores
  // ------------------------------------------------------------------

  num _num(dynamic v) {
    if (identical(v, nsnr)) {
      _incompleto = true;
      return 0;
    }
    if (v is bool) return v ? 1 : 0;
    if (numerico(v)) return paraNumero(v)!;
    return 0;
  }

  static final _numeroTexto = RegExp(r'^\s*[+-]?(\d+(\.\d*)?|\.\d+)([eE][+-]?\d+)?\s*$');

  static bool numerico(dynamic v) {
    if (v is num) return !v.isNaN;
    if (v is String) return _numeroTexto.hasMatch(v);
    return false;
  }

  /// Número de um valor numérico (int quando for inteiro, como `$v + 0`).
  static num? paraNumero(dynamic v) {
    if (v is num) return v;
    if (v is String && _numeroTexto.hasMatch(v)) {
      final t = v.trim();
      return int.tryParse(t) ?? double.parse(t);
    }
    return null;
  }

  static bool verdade(dynamic v) {
    if (v == null || identical(v, nsnr) || v == false || v == '' || (v is List && v.isEmpty)) {
      return false;
    }
    if (numerico(v)) return paraNumero(v)!.toDouble() != 0;
    return true;
  }

  static bool preenchido(dynamic v) {
    if (v == null || v == '') return false;
    if (v is List) {
      for (final x in v) {
        if (preenchido(x)) return true;
      }
      return false;
    }
    if (v is Map) return preenchido(v.values.toList());
    if (v is String && v.trim().isEmpty) return false;
    return true;
  }

  /// Texto como o PHP faz `(string)`: 2.0 vira "2", 2.5 vira "2.5".
  static String _texto(dynamic v) {
    if (v == null) return '';
    if (v is bool) return v ? '1' : '';
    if (v is num) return _numTexto(v);
    return v.toString();
  }

  static String _numTexto(num v) {
    if (v is int) return v.toString();
    if (v.isFinite && v == v.truncateToDouble() && v.abs() < 1e15) return v.toInt().toString();
    return v.toString();
  }

  static String _norm(dynamic v) {
    if (v is bool) return v ? '1' : '0';
    if (numerico(v)) return _numTexto(paraNumero(v)!);
    return _texto(v).trim().toLowerCase();
  }

  static bool _igual(dynamic a, dynamic b) {
    if (identical(a, nsnr) || identical(b, nsnr)) return identical(a, b);
    if (a == null || b == null) return a == null && b == null;
    if (a is List && b is! List) return _contem(a, b);
    if (b is List && a is! List) return _contem(b, a);
    if (a is List && b is List) {
      final x = a.map(_norm).toList()..sort();
      final y = b.map(_norm).toList()..sort();
      if (x.length != y.length) return false;
      for (var i = 0; i < x.length; i++) {
        if (x[i] != y[i]) return false;
      }
      return true;
    }
    if (numerico(a) && numerico(b)) {
      return paraNumero(a)!.toDouble() == paraNumero(b)!.toDouble();
    }
    return _norm(a) == _norm(b);
  }

  static bool _em(dynamic a, dynamic lista) {
    if (a == null || identical(a, nsnr)) return false;
    final l = lista is List ? lista : [lista];
    for (final x in (a is List ? a : [a])) {
      for (final y in l) {
        if (_igual(x, y)) return true;
      }
    }
    return false;
  }

  static bool _contem(dynamic a, dynamic b) {
    if (a == null || identical(a, nsnr) || b == null) return false;
    if (a is List) {
      for (final y in (b is List ? b : [b])) {
        for (final x in a) {
          if (_igual(x, y)) return true;
        }
      }
      return false;
    }
    return _norm(a).contains(_norm(b));
  }

  static bool _comeca(dynamic a, dynamic b) {
    if (a == null || identical(a, nsnr) || b == null) return false;
    final p = _norm(b);
    for (final x in (a is List ? a : [a])) {
      if (p.isEmpty || _norm(x).startsWith(p)) return true;
    }
    return false;
  }

  static List _achatar(List v) {
    final r = [];
    for (final x in v) {
      if (x is List) {
        r.addAll(_achatar(x));
      } else {
        r.add(x);
      }
    }
    return r;
  }

  /// Arredondamento como o round() do PHP: metade para longe do zero, com
  /// tolerância ao erro de representação (1.005 vira 1.01).
  static double arredondar(num v, [int casas = 0]) {
    final f = _pow10(casas);
    final x = v * f;
    final r = (x + (x >= 0 ? 1e-9 : -1e-9) * (x.abs() > 1 ? x.abs() : 1)).round();
    return r / f;
  }

  static double _pow10(int n) {
    var r = 1.0;
    for (var i = 0; i < n.abs(); i++) {
      r *= 10;
    }
    return n >= 0 ? r : 1 / r;
  }

  /// Idade em anos completos entre a data de nascimento e a de referência.
  static int? idade(dynamic nasc, dynamic ref) {
    final n = _data(nasc);
    final r = _data(ref);
    if (n == null || r == null || n.compareTo(r) > 0) return null;
    final p = n.split('-').map(int.parse).toList();
    final q = r.split('-').map(int.parse).toList();
    var anos = q[0] - p[0];
    if (q[1] < p[1] || (q[1] == p[1] && q[2] < p[2])) anos--;
    return anos;
  }

  /// Minutos entre duas horas HH:MM (passando da meia-noite, soma 24 h).
  static int? duracao(dynamic ini, dynamic fim) {
    final a = _minutos(ini);
    final b = _minutos(fim);
    if (a == null || b == null) return null;
    return b >= a ? b - a : b + 1440 - a;
  }

  static bool dataValida(int a, int m, int d) {
    if (m < 1 || m > 12 || d < 1 || a < 1) return false;
    final dt = DateTime.utc(a, m, d);
    return dt.year == a && dt.month == m && dt.day == d;
  }

  static String? _data(dynamic v) {
    if (v is! String) return null;
    final t = v.trim();
    var m = RegExp(r'^(\d{4})-(\d{2})-(\d{2})').firstMatch(t);
    if (m != null && dataValida(int.parse(m[1]!), int.parse(m[2]!), int.parse(m[3]!))) {
      return '${m[1]}-${m[2]}-${m[3]}';
    }
    m = RegExp(r'^(\d{2})/(\d{2})/(\d{4})$').firstMatch(t);
    if (m != null && dataValida(int.parse(m[3]!), int.parse(m[2]!), int.parse(m[1]!))) {
      return '${m[3]}-${m[2]}-${m[1]}';
    }
    return null;
  }

  static int? _minutos(dynamic v) {
    if (v is! String) return null;
    final m = RegExp(r'^(\d{1,2}):(\d{2})').firstMatch(v.trim());
    if (m == null) return null;
    final h = int.parse(m[1]!);
    final i = int.parse(m[2]!);
    return (h < 24 && i < 60) ? h * 60 + i : null;
  }

  // ------------------------------------------------------------------
  // Léxico
  // ------------------------------------------------------------------

  static bool _ehDigito(int c) => c >= 0x30 && c <= 0x39;
  static bool _ehEspaco(int c) => c == 0x20 || (c >= 0x09 && c <= 0x0d);
  static bool _iniciaNome(int c) =>
      (c >= 0x41 && c <= 0x5a) || (c >= 0x61 && c <= 0x7a) || c == 0x5f || c >= 0x80;
  static bool _continuaNome(int c) => _iniciaNome(c) || _ehDigito(c);

  static const _semAcento = {
    'ã': 'a', 'á': 'a', 'ç': 'c', 'é': 'e', 'ê': 'e', 'í': 'i', 'ó': 'o', 'õ': 'o', 'ú': 'u'
  };

  static List<List> tokens(String s) {
    final t = <List>[];
    var i = 0;
    final n = s.length;
    final numero = RegExp(r'\d*\.?\d+(?:[eE][-+]?\d+)?');
    while (i < n) {
      final c = s.codeUnitAt(i);
      if (_ehEspaco(c)) {
        i++;
        continue;
      }
      if (_ehDigito(c) || (c == 0x2e && i + 1 < n && _ehDigito(s.codeUnitAt(i + 1)))) {
        final m = numero.matchAsPrefix(s, i)!;
        final txt = m[0]!;
        t.add(['num', int.tryParse(txt) ?? double.parse(txt), i]);
        i += txt.length;
        continue;
      }
      if (c == 0x22 || c == 0x27) {
        var j = i + 1;
        final buf = StringBuffer();
        while (j < n && s.codeUnitAt(j) != c) {
          if (s.codeUnitAt(j) == 0x5c && j + 1 < n) j++;
          buf.writeCharCode(s.codeUnitAt(j));
          j++;
        }
        if (j >= n) {
          throw ExpressaoInvalida('Texto sem aspas de fechamento na posição ${i + 1}.');
        }
        t.add(['str', buf.toString(), i]);
        i = j + 1;
        continue;
      }
      if (_iniciaNome(c)) {
        var j = i + 1;
        while (j < n && _continuaNome(s.codeUnitAt(j))) {
          j++;
        }
        final nome = s.substring(i, j);
        var p = nome.toLowerCase();
        _semAcento.forEach((k, v) => p = p.replaceAll(k, v));
        t.add(palavras.contains(p) ? ['kw', p, i] : ['id', nome, i]);
        i = j;
        continue;
      }
      if (i + 1 < n) {
        final dois = s.substring(i, i + 2);
        if (const ['==', '!=', '>=', '<=', '<>'].contains(dois)) {
          t.add(['op', dois == '<>' ? '!=' : dois, i]);
          i += 2;
          continue;
        }
      }
      final ch = s[i];
      if ('+-*/()[],<>=!'.contains(ch)) {
        if (ch == '!') {
          throw ExpressaoInvalida('Use "nao" para negar (posição ${i + 1}).');
        }
        t.add(['op', ch == '=' ? '==' : ch, i]);
        i++;
        continue;
      }
      throw ExpressaoInvalida('Caractere inesperado "$ch" na posição ${i + 1}.');
    }
    t.add(['fim', null, n]);
    return t;
  }
}

/// Parser descendente recursivo (precedência: ou < e < nao < comparação < +- < * /).
class _Parser {
  final List<List> t;
  int i = 0;
  _Parser(this.t);

  List tudo() {
    if (t[0][0] == 'fim') throw ExpressaoInvalida('Expressão vazia.');
    final n = _ou();
    if (t[i][0] != 'fim') {
      throw ExpressaoInvalida('Trecho inesperado na posição ${(t[i][2] as int) + 1}: "${t[i][1]}".');
    }
    return n;
  }

  bool _ve(String tipo, [String? valor]) {
    final tk = t[i];
    return tk[0] == tipo && (valor == null || tk[1] == valor);
  }

  void _exige(String tipo, String valor) {
    if (!_ve(tipo, valor)) {
      throw ExpressaoInvalida('Esperado "$valor" na posição ${(t[i][2] as int) + 1}.');
    }
    i++;
  }

  List _ou() {
    var n = _e();
    while (_ve('kw', 'ou')) {
      i++;
      n = ['ou', n, _e()];
    }
    return n;
  }

  List _e() {
    var n = _nao();
    while (_ve('kw', 'e')) {
      i++;
      n = ['e', n, _nao()];
    }
    return n;
  }

  List _nao() {
    if (_ve('kw', 'nao')) {
      i++;
      return ['nao', _nao()];
    }
    return _comparacao();
  }

  List _comparacao() {
    final n = _soma();
    for (final op in const ['==', '!=', '>=', '<=', '>', '<']) {
      if (_ve('op', op)) {
        i++;
        return ['bin', op, n, _soma()];
      }
    }
    for (final kw in const ['em', 'fora_de', 'contem', 'comeca']) {
      if (_ve('kw', kw)) {
        i++;
        return ['bin', kw, n, _soma()];
      }
    }
    return n;
  }

  List _soma() {
    var n = _produto();
    while (_ve('op', '+') || _ve('op', '-')) {
      final op = t[i++][1] as String;
      n = ['bin', op, n, _produto()];
    }
    return n;
  }

  List _produto() {
    var n = _unario();
    while (_ve('op', '*') || _ve('op', '/')) {
      final op = t[i++][1] as String;
      n = ['bin', op, n, _unario()];
    }
    return n;
  }

  List _unario() {
    if (_ve('op', '-')) {
      i++;
      return ['neg', _unario()];
    }
    return _primario();
  }

  List _primario() {
    final tk = t[i];
    switch (tk[0]) {
      case 'num':
        i++;
        return ['num', tk[1]];
      case 'str':
        i++;
        return ['str', tk[1]];
      case 'kw':
        if (tk[1] == 'verdadeiro' || tk[1] == 'falso') {
          i++;
          return ['bool', tk[1] == 'verdadeiro'];
        }
        if (tk[1] == 'nulo') {
          i++;
          return ['nulo'];
        }
        break;
      case 'id':
        i++;
        if (_ve('op', '(')) {
          final nome = (tk[1] as String).toLowerCase();
          if (!Expressao.funcoes.contains(nome)) {
            throw ExpressaoInvalida('Função desconhecida: ${tk[1]}().');
          }
          i++;
          final args = <List>[];
          if (!_ve('op', ')')) {
            do {
              args.add(_ou());
            } while (_ve('op', ',') && (++i > 0));
          }
          _exige('op', ')');
          return ['call', nome, args];
        }
        return ['ref', tk[1]];
      case 'op':
        if (tk[1] == '(') {
          i++;
          final n = _ou();
          _exige('op', ')');
          return n;
        }
        if (tk[1] == '[') {
          i++;
          final itens = <List>[];
          if (!_ve('op', ']')) {
            do {
              itens.add(_ou());
            } while (_ve('op', ',') && (++i > 0));
          }
          _exige('op', ']');
          return ['lista', itens];
        }
        break;
      case 'fim':
        throw ExpressaoInvalida('A expressão terminou antes do esperado.');
    }
    throw ExpressaoInvalida('Trecho inesperado na posição ${(tk[2] as int) + 1}: "${tk[1]}".');
  }
}
