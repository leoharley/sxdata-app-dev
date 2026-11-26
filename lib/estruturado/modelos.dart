// Modelos do fluxo de formulário estruturado: o formulário baixado da API e a
// entrevista (rascunho, pendente, enviada ou com erro), sempre serializáveis
// em JSON para o armazenamento persistente.

import 'package:uuid/uuid.dart';

class FormularioEstruturado {
  final int id;
  final String titulo;
  final String? descricao;
  final int? projectId;
  final String? projectName;
  final int versao;
  final int? versaoId;
  final String? atualizadoEm;
  final Map<String, dynamic> definicao;

  FormularioEstruturado({
    required this.id,
    required this.titulo,
    this.descricao,
    this.projectId,
    this.projectName,
    required this.versao,
    this.versaoId,
    this.atualizadoEm,
    required this.definicao,
  });

  factory FormularioEstruturado.fromJson(Map<String, dynamic> j) => FormularioEstruturado(
        id: _int(j['id']) ?? 0,
        titulo: (j['titulo'] ?? 'Formulário').toString(),
        descricao: j['descricao']?.toString(),
        projectId: _int(j['project_id']),
        projectName: j['project_name']?.toString(),
        versao: _int(j['versao']) ?? 1,
        versaoId: _int(j['versao_id']),
        atualizadoEm: j['atualizado_em']?.toString(),
        definicao: Map<String, dynamic>.from(j['definicao'] as Map? ?? const {}),
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'titulo': titulo,
        'descricao': descricao,
        'project_id': projectId,
        'project_name': projectName,
        'versao': versao,
        'versao_id': versaoId,
        'atualizado_em': atualizadoEm,
        'definicao': definicao,
      };

  List<Map<String, dynamic>> get etapas =>
      [for (final e in (definicao['etapas'] as List? ?? const [])) Map<String, dynamic>.from(e as Map)];

  bool get temMoradores => etapas.any((e) => e['tipo'] == 'moradores');

  /// "entrevistado": {"modo": "opcional"|"obrigatorio"} ou null.
  String? get modoEntrevistado {
    final e = definicao['entrevistado'];
    return e is Map ? e['modo']?.toString() : null;
  }

  int get totalPerguntas => etapas.fold(0, (s, e) => s + ((e['perguntas'] as List?)?.length ?? 0));
}

class Morador {
  final String clientId;
  int ordem;
  String nome;
  Map<String, Map<String, dynamic>> respostas;

  /// Índices das etapas por morador que este morador já concluiu.
  Set<int> concluidas;

  /// Etapas por morador que ele já abriu (para "em andamento").
  Set<int> iniciadas;

  Morador({
    String? clientId,
    required this.ordem,
    this.nome = '',
    Map<String, Map<String, dynamic>>? respostas,
    Set<int>? concluidas,
    Set<int>? iniciadas,
  })  : clientId = clientId ?? const Uuid().v4(),
        respostas = respostas ?? {},
        concluidas = concluidas ?? {},
        iniciadas = iniciadas ?? {};

  factory Morador.fromJson(Map<String, dynamic> j) => Morador(
        clientId: j['client_id']?.toString(),
        ordem: _int(j['ordem']) ?? 1,
        nome: (j['nome'] ?? '').toString(),
        respostas: _respostas(j['respostas']),
        concluidas: {for (final x in (j['concluidas'] as List? ?? const [])) _int(x) ?? -1},
        iniciadas: {for (final x in (j['iniciadas'] as List? ?? const [])) _int(x) ?? -1},
      );

  Map<String, dynamic> toJson() => {
        'client_id': clientId,
        'ordem': ordem,
        'nome': nome,
        'respostas': respostas,
        'concluidas': concluidas.toList()..sort(),
        'iniciadas': iniciadas.toList()..sort(),
      };

  /// Status para o envio e para a lista: considera todas as etapas por morador.
  String status(List<int> etapasMorador) {
    if (etapasMorador.isNotEmpty && etapasMorador.every(concluidas.contains)) return 'concluido';
    if (respostas.isNotEmpty || iniciadas.isNotEmpty || concluidas.isNotEmpty) return 'em_andamento';
    return 'nao_iniciado';
  }

  /// Status numa etapa por morador.
  String statusNaEtapa(int etapa) {
    if (concluidas.contains(etapa)) return 'concluido';
    if (iniciadas.contains(etapa)) return 'em_andamento';
    return 'nao_iniciado';
  }

  /// Para o motor.
  Map<String, dynamic> paraMotor() =>
      {'client_id': clientId, 'ordem': ordem, 'nome': nome, 'respostas': respostas};
}

/// Uma repetição de um grupo (@repetir): benfeitorias, bens, negócios...
class Repeticao {
  final String clientId;
  int indice;
  Map<String, Map<String, dynamic>> respostas;
  bool concluida;
  bool iniciada;

  Repeticao({String? clientId, required this.indice, Map<String, Map<String, dynamic>>? respostas,
      this.concluida = false, this.iniciada = false})
      : clientId = clientId ?? const Uuid().v4(),
        respostas = respostas ?? {};

  factory Repeticao.fromJson(Map<String, dynamic> j) => Repeticao(
        clientId: j['client_id']?.toString(),
        indice: _int(j['indice']) ?? 1,
        respostas: _respostas(j['respostas']),
        concluida: j['concluida'] == true,
        iniciada: j['iniciada'] == true,
      );

  Map<String, dynamic> toJson() => {
        'client_id': clientId,
        'indice': indice,
        'respostas': respostas,
        'concluida': concluida,
        'iniciada': iniciada,
      };

  String get status => concluida ? 'concluido' : (iniciada || respostas.isNotEmpty ? 'em_andamento' : 'nao_iniciado');

  Map<String, dynamic> paraMotor() => {'client_id': clientId, 'indice': indice, 'respostas': respostas};
}

class Entrevista {
  static const rascunho = 'rascunho';
  static const pendente = 'pendente';
  static const enviada = 'enviada';
  static const erro = 'erro';

  final String clientId;
  final int questionnaireId;
  final int versao;
  final String titulo;
  final int userId;
  String status;
  DateTime iniciadaEm;
  DateTime atualizadaEm;
  DateTime? finalizadaEm;
  DateTime? editadaEm;
  DateTime? enviadaEm;
  Map<String, Map<String, dynamic>> respostas;
  List<Morador> moradores;
  Map<String, List<Repeticao>> grupos;
  double? latitude;
  double? longitude;
  String? locationName;

  /// Arquivos de áudio da entrevista (um por sessão de gravação); o
  /// primeiro vai em audio_path.
  List<String> audios;

  /// Fotos já usadas em respostas (para segurar o envio até subirem).
  int? entrevistadoId;
  Map<String, dynamic>? entrevistado;

  int? serverId;
  int tentativas;
  String? ultimoErro;
  DateTime? ultimaTentativa;

  /// Onde o entrevistador parou: etapa, morador/repetição e questão.
  int etapaAtual;
  String? escopoAtual;
  String? questaoAtual;
  Set<int> etapasVisitadas;

  Entrevista({
    String? clientId,
    required this.questionnaireId,
    required this.versao,
    required this.titulo,
    required this.userId,
    this.status = rascunho,
    DateTime? iniciadaEm,
    DateTime? atualizadaEm,
    this.finalizadaEm,
    this.editadaEm,
    this.enviadaEm,
    Map<String, Map<String, dynamic>>? respostas,
    List<Morador>? moradores,
    Map<String, List<Repeticao>>? grupos,
    this.latitude,
    this.longitude,
    this.locationName,
    List<String>? audios,
    this.entrevistadoId,
    this.entrevistado,
    this.serverId,
    this.tentativas = 0,
    this.ultimoErro,
    this.ultimaTentativa,
    this.etapaAtual = 0,
    this.escopoAtual,
    this.questaoAtual,
    Set<int>? etapasVisitadas,
  })  : clientId = clientId ?? const Uuid().v4(),
        iniciadaEm = iniciadaEm ?? DateTime.now(),
        atualizadaEm = atualizadaEm ?? DateTime.now(),
        respostas = respostas ?? {},
        moradores = moradores ?? [],
        grupos = grupos ?? {},
        audios = audios ?? [],
        etapasVisitadas = etapasVisitadas ?? {0};

  factory Entrevista.fromJson(Map<String, dynamic> j) => Entrevista(
        clientId: j['client_id']?.toString(),
        questionnaireId: _int(j['questionnaire_id']) ?? 0,
        versao: _int(j['versao']) ?? 1,
        titulo: (j['titulo'] ?? '').toString(),
        userId: _int(j['user_id']) ?? 0,
        status: (j['status'] ?? rascunho).toString(),
        iniciadaEm: _data(j['iniciada_em']),
        atualizadaEm: _data(j['atualizada_em']),
        finalizadaEm: _dataOuNull(j['finalizada_em']),
        editadaEm: _dataOuNull(j['editada_em']),
        enviadaEm: _dataOuNull(j['enviada_em']),
        respostas: _respostas(j['respostas']),
        moradores: [for (final m in (j['moradores'] as List? ?? const [])) Morador.fromJson(Map<String, dynamic>.from(m as Map))],
        grupos: {
          for (final e in ((j['grupos'] as Map?) ?? const {}).entries)
            e.key.toString(): [for (final r in (e.value as List)) Repeticao.fromJson(Map<String, dynamic>.from(r as Map))]
        },
        latitude: (j['latitude'] as num?)?.toDouble(),
        longitude: (j['longitude'] as num?)?.toDouble(),
        locationName: j['location_name']?.toString(),
        audios: [for (final a in (j['audios'] as List? ?? const [])) a.toString()],
        entrevistadoId: _int(j['entrevistado_id']),
        entrevistado: j['entrevistado'] is Map ? Map<String, dynamic>.from(j['entrevistado'] as Map) : null,
        serverId: _int(j['server_id']),
        tentativas: _int(j['tentativas']) ?? 0,
        ultimoErro: j['ultimo_erro']?.toString(),
        ultimaTentativa: _dataOuNull(j['ultima_tentativa']),
        etapaAtual: _int(j['etapa_atual']) ?? 0,
        escopoAtual: j['escopo_atual']?.toString(),
        questaoAtual: j['questao_atual']?.toString(),
        etapasVisitadas: {for (final x in (j['etapas_visitadas'] as List? ?? const [0])) _int(x) ?? 0},
      );

  Map<String, dynamic> toJson() => {
        'client_id': clientId,
        'questionnaire_id': questionnaireId,
        'versao': versao,
        'titulo': titulo,
        'user_id': userId,
        'status': status,
        'iniciada_em': iniciadaEm.toIso8601String(),
        'atualizada_em': atualizadaEm.toIso8601String(),
        'finalizada_em': finalizadaEm?.toIso8601String(),
        'editada_em': editadaEm?.toIso8601String(),
        'enviada_em': enviadaEm?.toIso8601String(),
        'respostas': respostas,
        'moradores': [for (final m in moradores) m.toJson()],
        'grupos': {for (final e in grupos.entries) e.key: [for (final r in e.value) r.toJson()]},
        'latitude': latitude,
        'longitude': longitude,
        'location_name': locationName,
        'audios': audios,
        'entrevistado_id': entrevistadoId,
        'entrevistado': entrevistado,
        'server_id': serverId,
        'tentativas': tentativas,
        'ultimo_erro': ultimoErro,
        'ultima_tentativa': ultimaTentativa?.toIso8601String(),
        'etapa_atual': etapaAtual,
        'escopo_atual': escopoAtual,
        'questao_atual': questaoAtual,
        'etapas_visitadas': etapasVisitadas.toList()..sort(),
      };

  /// Respostas de um escopo: domicílio (null), morador ou repetição.
  Map<String, Map<String, dynamic>> respostasDe({String? morador, String? grupo}) {
    if (grupo != null) {
      return grupos[grupo]?.firstWhere((r) => r.clientId == morador).respostas ?? respostas;
    }
    if (morador != null) return moradores.firstWhere((m) => m.clientId == morador).respostas;
    return respostas;
  }

  Morador? morador(String clientId) {
    for (final m in moradores) {
      if (m.clientId == clientId) return m;
    }
    return null;
  }

  /// Contexto do motor (refs ent_*).
  Map<String, dynamic> get contexto => {
        if (entrevistado != null && entrevistado!['contexto'] is Map)
          'entrevistado': Map<String, dynamic>.from(entrevistado!['contexto'] as Map),
      };
}

int? _int(dynamic v) {
  if (v is int) return v;
  if (v is num) return v.toInt();
  if (v is String) return int.tryParse(v.trim());
  return null;
}

DateTime _data(dynamic v) => _dataOuNull(v) ?? DateTime.now();

DateTime? _dataOuNull(dynamic v) => v is String && v.isNotEmpty ? DateTime.tryParse(v) : null;

Map<String, Map<String, dynamic>> _respostas(dynamic r) {
  if (r is! Map) return {};
  return {
    for (final e in r.entries)
      if (e.value is Map) e.key.toString(): Map<String, dynamic>.from(e.value as Map)
  };
}
