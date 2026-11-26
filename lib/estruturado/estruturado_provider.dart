import 'dart:async';

import 'package:flutter/foundation.dart';

import '../services/api_service.dart';
import '../services/photo_storage_service.dart';
import '../services/platform_caps.dart';
import '../services/relatorio_erros.dart';
import 'envio.dart';
import 'modelos.dart';
import 'repositorio.dart';

/// Formulários estruturados disponíveis e entrevistas do aparelho
/// (rascunhos, pendentes, enviadas e com erro).
class EstruturadoProvider with ChangeNotifier {
  final RepositorioEstruturado repo;
  EstruturadoProvider([RepositorioEstruturado? repo]) : repo = repo ?? RepositorioEstruturado() {
    SincronizadorEstruturado.alterado.addListener(recarregarEntrevistas);
  }

  List<FormularioEstruturado> _formularios = [];
  List<Entrevista> _entrevistas = [];
  bool _carregando = false;
  bool _doCache = false;
  String? _erro;
  final Map<String, Timer> _debounce = {};

  List<FormularioEstruturado> get formularios => _formularios;
  List<Entrevista> get entrevistas => _entrevistas;
  bool get carregando => _carregando;
  bool get doCache => _doCache;
  String? get erro => _erro;

  List<Entrevista> get emAndamento => _entrevistas.where((e) => e.status == Entrevista.rascunho).toList();
  List<Entrevista> get pendentes =>
      _entrevistas.where((e) => e.status == Entrevista.pendente || e.status == Entrevista.erro).toList();
  List<Entrevista> get enviadas => _entrevistas.where((e) => e.status == Entrevista.enviada).toList();

  @override
  void dispose() {
    SincronizadorEstruturado.alterado.removeListener(recarregarEntrevistas);
    for (final t in _debounce.values) {
      t.cancel();
    }
    super.dispose();
  }

  /// Fila padrão: API real e recolocação de fotos do aparelho.
  static SincronizadorEstruturado sincronizadorPadrao() => SincronizadorEstruturado(
        repo: RepositorioEstruturado(),
        enviar: (corpo) async {
          final r = await ApiService.enviarEstruturado(corpo);
          if (!const [200, 400, 401, 404, 413, 422].contains(r.status)) {
            RelatorioErros.registrar('estruturado/enviar HTTP ${r.status}: ${r.corpo?['message'] ?? ''}',
                nivel: 'aviso', tela: 'sincronizacao: estruturado/enviar');
          }
          return r;
        },
        recolocarMidia: (nome) async => PlatformCaps.hasFileSystem ? PhotoStorageService.requeue(nome) : false,
      );

  /// Mostra o cache na hora e troca pela lista do servidor; se a rede
  /// falhar, mantém o cache (nunca apaga em falha).
  Future<void> carregar() async {
    _carregando = true;
    _erro = null;
    notifyListeners();
    try {
      _formularios = await repo.formularios();
      _entrevistas = await repo.entrevistas();
      if (_formularios.isNotEmpty) {
        _carregando = false;
        notifyListeners();
      }
    } catch (e) {
      print('⚠️ Cache de estruturados ilegível: $e');
    }
    try {
      final r = await ApiService.getFormulariosEstruturados();
      if (r['success'] == true) {
        final lista = [
          for (final j in (r['data'] as List? ?? const []))
            FormularioEstruturado.fromJson(Map<String, dynamic>.from(j as Map))
        ];
        await repo.salvarFormularios(lista);
        _formularios = lista;
        _doCache = false;
        unawaited(_baixarEntrevistados());
      } else {
        throw Exception(r['message'] ?? 'resposta sem sucesso');
      }
    } catch (e) {
      print('⚠️ Formulários estruturados do servidor indisponíveis: $e');
      _doCache = _formularios.isNotEmpty;
    } finally {
      _carregando = false;
      notifyListeners();
    }
  }

  /// Entrevistados dos projetos dos formulários que os usam (incremental).
  Future<void> _baixarEntrevistados() async {
    final projetos = {
      for (final f in _formularios)
        if (f.modoEntrevistado != null && f.projectId != null) f.projectId!
    };
    for (final pid in projetos) {
      try {
        final atual = await repo.entrevistados(pid);
        final desde = atual['servidor_em']?.toString();
        final r = await ApiService.getEntrevistados(projectId: pid, desde: desde);
        final novo = RepositorioEstruturado.mesclarEntrevistados(
            atual, r['data'] as List? ?? const [], r['servidor_em']?.toString());
        await repo.salvarEntrevistados(pid, novo);
      } catch (e) {
        print('⚠️ Entrevistados do projeto $pid indisponíveis: $e');
      }
    }
  }

  Future<List<Map<String, dynamic>>> entrevistadosDoProjeto(int? projectId) async {
    if (projectId == null) return [];
    final d = await repo.entrevistados(projectId);
    return [for (final e in (d['itens'] as List? ?? const [])) Map<String, dynamic>.from(e as Map)];
  }

  Future<void> recarregarEntrevistas() async {
    try {
      _entrevistas = await repo.entrevistas();
      notifyListeners();
    } catch (e) {
      print('⚠️ Erro ao ler entrevistas estruturadas: $e');
    }
  }

  /// Definição na versão em que a entrevista foi iniciada.
  Future<FormularioEstruturado?> formularioDa(Entrevista e) => repo.definicao(e.questionnaireId, e.versao);

  Future<Entrevista> iniciar(FormularioEstruturado f, int userId) async {
    final e = Entrevista(questionnaireId: f.id, versao: f.versao, titulo: f.titulo, userId: userId);
    await salvarAgora(e);
    return e;
  }

  /// Grava com debounce curto (a cada resposta).
  void salvarDepois(Entrevista e) {
    e.atualizadaEm = DateTime.now();
    _debounce[e.clientId]?.cancel();
    _debounce[e.clientId] = Timer(const Duration(milliseconds: 400), () => salvarAgora(e));
  }

  Future<void> salvarAgora(Entrevista e) async {
    _debounce.remove(e.clientId)?.cancel();
    e.atualizadaEm = DateTime.now();
    await repo.salvar(e);
    final i = _entrevistas.indexWhere((x) => x.clientId == e.clientId);
    if (i >= 0) {
      _entrevistas[i] = e;
    } else {
      _entrevistas.insert(0, e);
    }
    notifyListeners();
  }

  Future<void> excluir(Entrevista e) async {
    _debounce.remove(e.clientId)?.cancel();
    await repo.excluir(e.clientId);
    _entrevistas.removeWhere((x) => x.clientId == e.clientId);
    notifyListeners();
  }

  /// Entrevista enviada ou pendente volta a ser editada: ao finalizar de
  /// novo, vai para a fila (com edited_at se já estava no painel).
  Future<void> reabrir(Entrevista e) async {
    e.status = Entrevista.rascunho;
    await salvarAgora(e);
  }

  /// Volta para a fila uma entrevista marcada com erro (após o suporte
  /// corrigir o servidor, por exemplo).
  Future<void> tentarDeNovo(Entrevista e) async {
    e.status = Entrevista.pendente;
    e.ultimoErro = null;
    await salvarAgora(e);
  }
}
