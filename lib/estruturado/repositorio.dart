import 'dart:convert';

import '../services/relatorio_erros.dart';
import 'armazenamento.dart';
import 'modelos.dart';

/// Cache das definições e das entrevistas no armazenamento persistente.
///
/// Chaves: "formularios" (lista atual), "def_<id>_<versao>" (uma por versão
/// em uso) e "entrevista_<client_id>".
class RepositorioEstruturado {
  final ArmazenamentoEstruturado? _a;
  RepositorioEstruturado([this._a]);

  ArmazenamentoEstruturado get a => _a ?? ArmazenamentoEstruturado.instancia;

  static const _lista = 'formularios';
  static String _def(int id, int versao) => 'def_${id}_$versao';
  static String _ent(String cid) => 'entrevista_$cid';

  /// Formulários disponíveis da última lista recebida do servidor.
  Future<List<FormularioEstruturado>> formularios() async {
    final txt = await a.ler(_lista);
    if (txt == null) return [];
    final out = <FormularioEstruturado>[];
    for (final m in (jsonDecode(txt) as List)) {
      final f = await definicao((m['id'] as num).toInt(), (m['versao'] as num).toInt());
      if (f != null) out.add(f);
    }
    return out;
  }

  Future<FormularioEstruturado?> definicao(int id, int versao) async {
    final txt = await a.ler(_def(id, versao));
    if (txt == null) return null;
    return FormularioEstruturado.fromJson(jsonDecode(txt) as Map<String, dynamic>);
  }

  /// Reconcilia com a lista do servidor. Mantém as versões antigas que
  /// ainda tenham entrevistas no aparelho (rascunho continua na versão N).
  Future<void> salvarFormularios(List<FormularioEstruturado> lista) async {
    for (final f in lista) {
      await a.gravar(_def(f.id, f.versao), jsonEncode(f.toJson()));
    }
    await a.gravar(_lista, jsonEncode([for (final f in lista) {'id': f.id, 'versao': f.versao}]));
    final emUso = {for (final f in lista) _def(f.id, f.versao)};
    for (final e in await entrevistas()) {
      emUso.add(_def(e.questionnaireId, e.versao));
    }
    for (final k in await a.chaves('def_')) {
      if (!emUso.contains(k)) await a.apagar(k);
    }
  }

  Future<List<Entrevista>> entrevistas() async {
    final out = <Entrevista>[];
    for (final k in await a.chaves('entrevista_')) {
      final txt = await a.ler(k);
      if (txt == null) continue;
      try {
        out.add(Entrevista.fromJson(jsonDecode(txt) as Map<String, dynamic>));
      } catch (e) {
        // Registro ilegível: fica no armazenamento (não se apaga coleta),
        // mas não derruba a lista.
        print('⚠️ Entrevista estruturada ilegível ($k): $e');
        RelatorioErros.registrar(e, nivel: 'fatal', tela: 'storage: entrevista estruturada ilegível');
      }
    }
    out.sort((x, y) => y.atualizadaEm.compareTo(x.atualizadaEm));
    return out;
  }

  Future<Entrevista?> entrevista(String cid) async {
    final txt = await a.ler(_ent(cid));
    return txt == null ? null : Entrevista.fromJson(jsonDecode(txt) as Map<String, dynamic>);
  }

  Future<void> salvar(Entrevista e) => a.gravar(_ent(e.clientId), jsonEncode(e.toJson()));

  Future<void> excluir(String cid) => a.apagar(_ent(cid));

  // ------------------------------------------------------------------
  // Entrevistados pré-cadastrados (por projeto, download incremental)
  // ------------------------------------------------------------------

  static String _entr(int pid) => 'entrevistados_$pid';

  /// {'servidor_em': ..., 'itens': [...]} do projeto.
  Future<Map<String, dynamic>> entrevistados(int projectId) async {
    final txt = await a.ler(_entr(projectId));
    if (txt == null) return {'servidor_em': null, 'itens': []};
    return Map<String, dynamic>.from(jsonDecode(txt) as Map);
  }

  Future<void> salvarEntrevistados(int projectId, Map<String, dynamic> dados) =>
      a.gravar(_entr(projectId), jsonEncode(dados));

  /// Aplica um download incremental: novos e alterados entram ou substituem
  /// (pelo id), os que vierem com ativo: false saem.
  static Map<String, dynamic> mesclarEntrevistados(
      Map<String, dynamic> atual, List novos, String? servidorEm) {
    final porId = <String, Map<String, dynamic>>{
      for (final e in (atual['itens'] as List? ?? const [])) '${(e as Map)['id']}': Map<String, dynamic>.from(e)
    };
    for (final n in novos) {
      final m = Map<String, dynamic>.from(n as Map);
      final id = '${m['id']}';
      if (m['ativo'] == false) {
        porId.remove(id);
      } else {
        porId[id] = m;
      }
    }
    final itens = porId.values.toList()
      ..sort((x, y) => '${x['nome'] ?? ''}'.toLowerCase().compareTo('${y['nome'] ?? ''}'.toLowerCase()));
    return {'servidor_em': servidorEm ?? atual['servidor_em'], 'itens': itens};
  }
}
