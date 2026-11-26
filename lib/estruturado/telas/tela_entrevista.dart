import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../../providers/form_provider.dart';
import '../../services/location_service.dart';
import '../../services/platform_caps.dart';
import '../controle_entrevista.dart';
import '../estruturado_provider.dart';
import '../gravador.dart';
import '../modelos.dart';
import '../motor.dart';
import 'campos.dart';

const _azul = Color(0xFF23345F);
const _verde = Color(0xFF8FAE5D);

/// Entrevista de um formulário estruturado: etapas do domicílio (uma
/// questão por página), lista de moradores, questões por morador e
/// repetições. Grava o rascunho a cada resposta.
class TelaEntrevista extends StatefulWidget {
  final FormularioEstruturado formulario;
  final Entrevista entrevista;

  /// false nos testes: sem wakelock, GPS e microfone.
  final bool recursosDoAparelho;
  const TelaEntrevista({super.key, required this.formulario, required this.entrevista, this.recursosDoAparelho = true});

  @override
  State<TelaEntrevista> createState() => _TelaEntrevistaState();
}

class _TelaEntrevistaState extends State<TelaEntrevista> with WidgetsBindingObserver {
  late final EstruturadoProvider _prov;
  late final ControleEntrevista _c;
  late final GravadorEntrevista _gravador;
  final _rolagem = ScrollController();
  bool _escolhendoEntrevistado = false;

  @override
  void initState() {
    super.initState();
    _prov = Provider.of<EstruturadoProvider>(context, listen: false);
    _c = ControleEntrevista(widget.formulario, widget.entrevista, aoMudar: _prov.salvarDepois);
    _c.addListener(_aoMudar);
    _gravador = GravadorEntrevista(widget.entrevista.clientId.substring(0, 8));
    WidgetsBinding.instance.addObserver(this);
    if (widget.recursosDoAparelho) {
      WakelockPlus.enable();
      LocationService.iniciarAquecimento();
    }
    final e = widget.entrevista;
    _escolhendoEntrevistado = widget.formulario.modoEntrevistado != null && e.entrevistado == null;
    if (!_escolhendoEntrevistado) _c.preencherAutomaticos();
    if (widget.recursosDoAparelho) _gravador.iniciar();
  }

  void _aoMudar() {
    if (mounted) setState(() {});
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden) {
      _prov.salvarAgora(widget.entrevista);
      // Web: a aba oculta pode ser descartada pelo navegador; fecha o áudio
      if (!PlatformCaps.hasContinuousAudioRecording) _fecharAudio();
    } else if (state == AppLifecycleState.resumed && widget.recursosDoAparelho && !_gravador.gravando &&
        widget.entrevista.status == Entrevista.rascunho) {
      _gravador.iniciar();
    }
  }

  Future<void> _fecharAudio() async {
    final nome = await _gravador.parar();
    if (nome != null) {
      widget.entrevista.audios.add(nome);
      await _prov.salvarAgora(widget.entrevista);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _c.removeListener(_aoMudar);
    if (widget.recursosDoAparelho) {
      WakelockPlus.disable();
      LocationService.pararAquecimento();
    }
    final e = widget.entrevista;
    _gravador.parar().then((nome) async {
      if (nome != null) e.audios.add(nome);
      await _prov.salvarAgora(e);
      await _gravador.descartar();
    });
    _rolagem.dispose();
    super.dispose();
  }

  void _topo() {
    if (_rolagem.hasClients) _rolagem.jumpTo(0);
  }

  Future<bool> _confirmarSaida() async {
    await _prov.salvarAgora(widget.entrevista);
    if (!mounted) return true;
    final sair = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Sair da entrevista?'),
        content: const Text('Ela fica salva no aparelho em "Entrevistas em andamento" e pode ser retomada de onde parou.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Continuar aqui')),
          ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Sair')),
        ],
      ),
    );
    return sair == true;
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        if (await _confirmarSaida() && mounted) Navigator.of(this.context).pop();
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(widget.formulario.titulo, style: const TextStyle(fontSize: 15), maxLines: 2),
          actions: [
            if (_gravador.gravando)
              const Padding(padding: EdgeInsets.only(right: 4), child: Icon(Icons.mic, color: Colors.redAccent, size: 20)),
            IconButton(
              tooltip: 'Pendências e finalizar',
              icon: const Icon(Icons.checklist),
              onPressed: _escolhendoEntrevistado ? null : _c.abrirResumo,
            ),
            Builder(
              builder: (ctx) => IconButton(
                tooltip: 'Etapas',
                icon: const Icon(Icons.list_alt),
                onPressed: _escolhendoEntrevistado ? null : () => Scaffold.of(ctx).openEndDrawer(),
              ),
            ),
          ],
        ),
        endDrawer: _escolhendoEntrevistado ? null : _drawerEtapas(),
        body: SafeArea(child: _corpo()),
      ),
    );
  }

  Widget _corpo() {
    if (_escolhendoEntrevistado) {
      return _EscolhaEntrevistado(
        formulario: widget.formulario,
        prov: _prov,
        aoEscolher: (ent) {
          widget.entrevista.entrevistado = ent ?? {'sem_cadastro': true};
          widget.entrevista.entrevistadoId = ent != null ? (ent['id'] as num?)?.toInt() : null;
          setState(() => _escolhendoEntrevistado = false);
          _c.preencherAutomaticos();
          _prov.salvarAgora(widget.entrevista);
        },
      );
    }
    if (_c.etapas.isEmpty) return const Center(child: Text('Formulário sem etapas.'));
    if (_c.noResumo) return _resumo();
    switch (_c.tipoEtapa(_c.etapa)) {
      case 'moradores':
        return _listaMoradores();
      case 'morador':
        return _c.escopo == null ? _listaPorMorador() : _pagina();
      case 'grupo':
        return _c.escopo == null ? _listaGrupo() : _pagina();
      default:
        return _pagina();
    }
  }

  // ------------------------------------------------------------------
  // Etapas (navegação livre entre as já visitadas)
  // ------------------------------------------------------------------

  Widget _drawerEtapas() {
    return Drawer(
      child: SafeArea(
        child: ListView(
          children: [
            const ListTile(title: Text('Etapas', style: TextStyle(fontWeight: FontWeight.bold, color: _azul))),
            for (var i = 0; i < _c.etapas.length; i++)
              if (_c.etapaAberta(i))
                ListTile(
                  selected: i == _c.etapa && !_c.noResumo,
                  leading: Icon(
                    widget.entrevista.etapasVisitadas.contains(i) ? Icons.check_circle_outline : Icons.radio_button_unchecked,
                    color: widget.entrevista.etapasVisitadas.contains(i) ? _verde : Colors.grey,
                  ),
                  title: Text(_c.tituloEtapa(i)),
                  enabled: widget.entrevista.etapasVisitadas.contains(i),
                  onTap: () {
                    Navigator.pop(context);
                    _c.irParaEtapa(i);
                    _topo();
                  },
                ),
            const Divider(),
            ListTile(
              leading: const Icon(Icons.checklist, color: _azul),
              title: const Text('Pendências e finalizar'),
              onTap: () {
                Navigator.pop(context);
                _c.abrirResumo();
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _cabecalho(String titulo, {String? subtitulo}) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      color: const Color(0xFFE9EEF6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(titulo, style: const TextStyle(fontWeight: FontWeight.w600, color: _azul)),
          if (subtitulo != null && subtitulo.isNotEmpty)
            Text(subtitulo, style: TextStyle(fontSize: 12, color: Colors.grey.shade700)),
        ],
      ),
    );
  }

  // ------------------------------------------------------------------
  // Uma questão por página
  // ------------------------------------------------------------------

  Widget _pagina() {
    final cod = _c.codigo;
    final p = _c.perguntaAtual;
    if (cod == null || p == null) {
      return Column(children: [
        _cabecalho(_c.tituloEtapa(_c.etapa)),
        const Expanded(child: Center(child: Text('Nenhuma questão se aplica aqui.'))),
        _barra(),
      ]);
    }
    final nome = _c.nomeDoEscopo();
    final resp = _c.respostasDoEscopo()[cod];
    final erros = _c.mostrarErros ? _c.errosDaQuestao(cod) : const <String>[];
    final alertas = _c.alertasDaQuestao(cod);
    final paginas = _c.paginas(_c.etapa, _c.escopo);
    final pos = paginas.indexOf(cod);
    final numero = (p['numero'] ?? '').toString();
    final calc = _c.calculado(cod);
    return Column(
      children: [
        _cabecalho(
          nome != null ? '${_c.tituloEtapa(_c.etapa)} · $nome' : _c.tituloEtapa(_c.etapa),
          subtitulo: [p['bloco'], p['secao']].where((x) => x != null && '$x'.isNotEmpty).join(' › '),
        ),
        if (paginas.isNotEmpty)
          LinearProgressIndicator(value: (pos + 1) / paginas.length, minHeight: 3, color: _verde, backgroundColor: Colors.grey.shade200),
        Expanded(
          child: ListView(
            controller: _rolagem,
            padding: const EdgeInsets.all(16),
            children: [
              Text(
                '${numero.isNotEmpty ? '$numero. ' : ''}${EstruturaMotor.textoPara(p, nome)}',
                style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600, color: _azul),
              ),
              if (p['ajuda'] != null && '${p['ajuda']}'.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text('${p['ajuda']}', style: TextStyle(fontSize: 13, fontStyle: FontStyle.italic, color: Colors.grey.shade700)),
              ],
              const SizedBox(height: 16),
              CampoQuestao(
                key: ValueKey('${_c.escopo}|$cod'),
                p: p,
                resp: resp,
                opcoes: _c.opcoesDe(cod),
                calculado: calc,
                escopo: _c.escopo ?? 'dom',
                idFotos: widget.entrevista.iniciadaEm.millisecondsSinceEpoch,
                aoResponder: (r) => _c.responder(cod, r),
              ),
              for (final a in alertas) _aviso(a, Colors.orange.shade800, Icons.warning_amber),
              for (final er in erros) _aviso(er, Colors.red.shade700, Icons.error_outline),
            ],
          ),
        ),
        _barra(),
      ],
    );
  }

  Widget _aviso(String texto, Color cor, IconData icone) => Padding(
        padding: const EdgeInsets.only(top: 10),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icone, color: cor, size: 20),
            const SizedBox(width: 8),
            Expanded(child: Text(texto, style: TextStyle(color: cor))),
          ],
        ),
      );

  Widget _barra({String proximaTexto = 'Próxima'}) {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      decoration: const BoxDecoration(color: Colors.white, boxShadow: [BoxShadow(color: Colors.black12, blurRadius: 4)]),
      child: Row(
        children: [
          Expanded(
            child: OutlinedButton.icon(
              onPressed: () {
                _c.anterior();
                _topo();
              },
              icon: const Icon(Icons.chevron_left),
              label: const Text('Anterior'),
              style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 14)),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: ElevatedButton.icon(
              onPressed: () {
                FocusScope.of(context).unfocus();
                if (_c.proxima()) _topo();
              },
              icon: const Icon(Icons.chevron_right),
              label: Text(proximaTexto),
            ),
          ),
        ],
      ),
    );
  }

  // ------------------------------------------------------------------
  // Lista de moradores
  // ------------------------------------------------------------------

  Future<String?> _pedirNome({String? inicial, required String titulo}) {
    final ctrl = TextEditingController(text: inicial ?? '');
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(titulo),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          textCapitalization: TextCapitalization.words,
          decoration: const InputDecoration(labelText: 'Nome completo', border: OutlineInputBorder()),
          onSubmitted: (t) => Navigator.pop(ctx, t),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancelar')),
          ElevatedButton(onPressed: () => Navigator.pop(ctx, ctrl.text), child: const Text('Salvar')),
        ],
      ),
    );
  }

  Future<bool> _confirmar(String titulo, String texto) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(titulo),
        content: Text(texto),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
          ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: Colors.red.shade700),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Remover')),
        ],
      ),
    );
    return ok == true;
  }

  Widget _listaMoradores() {
    final et = _c.etapas[_c.etapa];
    final e = widget.entrevista;
    final declarado = et['declarado']?.toString();
    final alertas = _c.av.alertas.where((a) => a.codigo == declarado && a.morador == null).map((a) => a.mensagem);
    final regras = _c.av.erros.where((x) => x.codigo == null && x.grupo == null).map((x) => x.mensagem);
    return Column(
      children: [
        _cabecalho('${et['numero'] ?? ''}. ${et['texto'] ?? 'Moradores'}', subtitulo: [et['bloco'], et['secao']].where((x) => x != null).join(' › ')),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              if (et['ajuda'] != null)
                Text('${et['ajuda']}', style: TextStyle(fontSize: 13, fontStyle: FontStyle.italic, color: Colors.grey.shade700)),
              const SizedBox(height: 8),
              for (final a in alertas) _aviso(a, Colors.orange.shade800, Icons.warning_amber),
              if (_c.mostrarErros) for (final r in regras) _aviso(r, Colors.red.shade700, Icons.error_outline),
              const SizedBox(height: 8),
              ReorderableListView(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                buildDefaultDragHandles: false,
                onReorder: _c.moverMorador,
                children: [
                  for (var i = 0; i < e.moradores.length; i++)
                    Card(
                      key: ValueKey(e.moradores[i].clientId),
                      child: ListTile(
                        leading: CircleAvatar(backgroundColor: _azul, child: Text('${i + 1}', style: const TextStyle(color: Colors.white))),
                        title: Text(e.moradores[i].nome.isEmpty ? '(sem nome)' : e.moradores[i].nome),
                        subtitle: i == 0 ? const Text('Respondente') : null,
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              icon: const Icon(Icons.edit, color: _azul),
                              onPressed: () async {
                                final n = await _pedirNome(inicial: e.moradores[i].nome, titulo: 'Editar morador');
                                if (n != null && n.trim().isNotEmpty) _c.renomearMorador(e.moradores[i].clientId, n);
                              },
                            ),
                            IconButton(
                              icon: Icon(Icons.delete_outline, color: Colors.red.shade700),
                              onPressed: () async {
                                final m = e.moradores[i];
                                if (await _confirmar('Remover morador?',
                                    '${m.nome.isEmpty ? 'Este morador' : m.nome} e as respostas dele serão removidos desta entrevista.')) {
                                  _c.removerMorador(m.clientId);
                                }
                              },
                            ),
                            ReorderableDragStartListener(index: i, child: const Icon(Icons.drag_handle)),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: () async {
                  final sugestao = e.moradores.isEmpty ? _c.nomeRespondente : null;
                  final n = await _pedirNome(
                      inicial: sugestao, titulo: e.moradores.isEmpty ? '1º morador (respondente)' : '${e.moradores.length + 1}º morador');
                  if (n != null && n.trim().isNotEmpty) _c.adicionarMorador(n);
                },
                icon: const Icon(Icons.person_add),
                label: const Text('Adicionar morador'),
              ),
            ],
          ),
        ),
        _barra(proximaTexto: 'Continuar'),
      ],
    );
  }

  Widget _chipStatus(String s) {
    final (txt, cor) = switch (s) {
      'concluido' => ('Concluído', _verde),
      'em_andamento' => ('Em andamento', Colors.orange.shade700),
      _ => ('Não iniciado', Colors.grey),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(color: cor.withValues(alpha: 0.15), borderRadius: BorderRadius.circular(12)),
      child: Text(txt, style: TextStyle(color: cor, fontSize: 12, fontWeight: FontWeight.w600)),
    );
  }

  Widget _listaPorMorador() {
    final e = widget.entrevista;
    return Column(
      children: [
        _cabecalho(_c.tituloEtapa(_c.etapa), subtitulo: 'Toque num morador para responder as questões dele.'),
        Expanded(
          child: e.moradores.isEmpty
              ? const Center(child: Padding(padding: EdgeInsets.all(24), child: Text('Cadastre os moradores na lista de moradores primeiro.')))
              : ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    for (final m in e.moradores)
                      Card(
                        child: ListTile(
                          leading: CircleAvatar(backgroundColor: _azul, child: Text('${m.ordem}', style: const TextStyle(color: Colors.white))),
                          title: Text(m.nome.isEmpty ? 'Morador ${m.ordem}' : m.nome),
                          subtitle: Padding(padding: const EdgeInsets.only(top: 4), child: Align(alignment: Alignment.centerLeft, child: _chipStatus(_c.statusMorador(_c.etapa, m)))),
                          trailing: const Icon(Icons.chevron_right),
                          onTap: () {
                            _c.abrirEscopo(m.clientId);
                            _topo();
                          },
                        ),
                      ),
                  ],
                ),
        ),
        _barra(proximaTexto: 'Continuar'),
      ],
    );
  }

  Widget _listaGrupo() {
    final i = _c.etapa;
    final g = _c.grupoAtual!;
    final lista = _c.repeticoes();
    final qtd = _c.quantidadeEsperada();
    final erros = _c.av.erros.where((x) => x.grupo == g && x.codigo == null).map((x) => x.mensagem);
    final rep = _c.etapas[i]['repetir'];
    final max = rep is Map && rep['max'] is num ? (rep['max'] as num).toInt() : null;
    return Column(
      children: [
        _cabecalho(_c.tituloEtapa(i), subtitulo: qtd),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              for (final er in erros) _aviso(er, Colors.red.shade700, Icons.error_outline),
              for (final r in lista)
                Card(
                  child: ListTile(
                    title: Text(EstruturaMotor.rotuloInstancia(_c.etapas[i], r.indice)),
                    subtitle: Padding(padding: const EdgeInsets.only(top: 4), child: Align(alignment: Alignment.centerLeft, child: _chipStatus(r.status))),
                    onTap: () {
                      _c.abrirEscopo(r.clientId);
                      _topo();
                    },
                    trailing: IconButton(
                      icon: Icon(Icons.delete_outline, color: Colors.red.shade700),
                      onPressed: () async {
                        if (await _confirmar('Remover item?', 'As respostas deste item serão removidas.')) {
                          _c.removerRepeticao(r.clientId);
                        }
                      },
                    ),
                  ),
                ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: max != null && lista.length >= max ? null : _c.adicionarRepeticao,
                icon: const Icon(Icons.add),
                label: const Text('Adicionar'),
              ),
            ],
          ),
        ),
        _barra(proximaTexto: 'Continuar'),
      ],
    );
  }

  // ------------------------------------------------------------------
  // Resumo: pendências, alertas e finalização
  // ------------------------------------------------------------------

  Widget _resumo() {
    final pend = _c.pendencias();
    final alertas = _c.av.alertas;
    final e = widget.entrevista;
    return Column(
      children: [
        _cabecalho('Pendências e finalização',
            subtitulo: '${e.moradores.length} morador(es) · ${pend.isEmpty ? 'sem pendências' : '${pend.length} pendência(s)'}'),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              if (pend.isEmpty)
                const ListTile(
                  leading: Icon(Icons.check_circle, color: _verde),
                  title: Text('Tudo preenchido. A entrevista pode ser finalizada.'),
                )
              else ...[
                const Text('Resolva antes de finalizar:', style: TextStyle(fontWeight: FontWeight.w600, color: _azul)),
                for (final x in pend)
                  ListTile(
                    dense: true,
                    leading: Icon(Icons.error_outline, color: Colors.red.shade700),
                    title: Text(x.mensagem),
                    trailing: x.etapa != null ? const Icon(Icons.chevron_right) : null,
                    onTap: x.etapa == null
                        ? null
                        : () {
                            if (x.codigo != null) {
                              _c.irParaQuestao(x.etapa!, x.escopo, x.codigo!);
                            } else {
                              _c.irParaEtapa(x.etapa!);
                              _c.mostrarErros = true;
                            }
                            _topo();
                          },
                  ),
              ],
              if (alertas.isNotEmpty) ...[
                const SizedBox(height: 16),
                const Text('Alertas (não impedem finalizar):', style: TextStyle(fontWeight: FontWeight.w600, color: _azul)),
                for (final a in alertas)
                  ListTile(
                    dense: true,
                    leading: Icon(Icons.warning_amber, color: Colors.orange.shade800),
                    title: Text(a.morador != null ? '${e.morador(a.morador!)?.nome ?? ''}: ${a.mensagem}' : a.mensagem),
                  ),
              ],
            ],
          ),
        ),
        Container(
          padding: const EdgeInsets.all(16),
          color: Colors.white,
          child: Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: _c.fecharResumo,
                  style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 14)),
                  child: const Text('Voltar'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: ElevatedButton.icon(
                  onPressed: pend.isEmpty ? _finalizar : null,
                  icon: const Icon(Icons.done_all),
                  label: const Text('Finalizar'),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Future<void> _finalizar() async {
    final alertas = _c.av.alertas.length;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Finalizar entrevista?'),
        content: Text(alertas > 0
            ? 'Há $alertas alerta(s) para conferir. A entrevista vai para a fila de envio e ainda pode ser editada enquanto não for enviada.'
            : 'A entrevista vai para a fila de envio e ainda pode ser editada enquanto não for enviada.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Revisar')),
          ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Finalizar')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final e = widget.entrevista;
    if (e.latitude == null) {
      final pos = LocationService.posicaoAquecida;
      if (pos != null) {
        e.latitude = pos.latitude;
        e.longitude = pos.longitude;
      }
    }
    if (!_c.finalizar()) {
      setState(() {});
      return;
    }
    final nome = await _gravador.parar();
    if (nome != null) e.audios.add(nome);
    await _prov.salvarAgora(e);
    if (!mounted) return;
    final formProvider = Provider.of<FormProvider>(context, listen: false);
    final messenger = ScaffoldMessenger.of(context);
    Navigator.of(context).pop(true);
    messenger.showSnackBar(const SnackBar(
      content: Text('Entrevista finalizada e salva no aparelho. O envio é feito na sincronização.'),
      backgroundColor: _verde,
    ));
    // Tenta enviar já (sem bloquear): se não houver rede, fica pendente
    unawaited(formProvider.syncPendingForms());
  }
}

/// Escolha do entrevistado pré-cadastrado (Parte B): busca por nome ou
/// código entre os do projeto; no modo opcional há "Sem cadastro".
class _EscolhaEntrevistado extends StatefulWidget {
  final FormularioEstruturado formulario;
  final EstruturadoProvider prov;
  final ValueChanged<Map<String, dynamic>?> aoEscolher;
  const _EscolhaEntrevistado({required this.formulario, required this.prov, required this.aoEscolher});

  @override
  State<_EscolhaEntrevistado> createState() => _EscolhaEntrevistadoState();
}

class _EscolhaEntrevistadoState extends State<_EscolhaEntrevistado> {
  List<Map<String, dynamic>> _todos = [];
  String _busca = '';
  bool _carregando = true;

  @override
  void initState() {
    super.initState();
    widget.prov.entrevistadosDoProjeto(widget.formulario.projectId).then((l) {
      if (mounted) {
        setState(() {
          _todos = l;
          _carregando = false;
        });
      }
    });
  }

  String _sem(String s) {
    var t = s.toLowerCase();
    const mapa = {'á': 'a', 'à': 'a', 'â': 'a', 'ã': 'a', 'é': 'e', 'ê': 'e', 'í': 'i', 'ó': 'o', 'ô': 'o', 'õ': 'o', 'ú': 'u', 'ç': 'c'};
    mapa.forEach((k, v) => t = t.replaceAll(k, v));
    return t;
  }

  @override
  Widget build(BuildContext context) {
    final obrigatorio = widget.formulario.modoEntrevistado == 'obrigatorio';
    final b = _sem(_busca.trim());
    final lista = b.isEmpty
        ? _todos
        : _todos.where((x) => _sem('${x['nome'] ?? ''} ${x['codigo'] ?? ''} ${x['localidade'] ?? ''}').contains(b)).toList();
    return Column(
      children: [
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(16),
          color: const Color(0xFFE9EEF6),
          child: Text(obrigatorio ? 'Escolha o entrevistado para começar' : 'Escolha o entrevistado (ou siga sem cadastro)',
              style: const TextStyle(fontWeight: FontWeight.w600, color: _azul)),
        ),
        Padding(
          padding: const EdgeInsets.all(16),
          child: TextField(
            decoration: const InputDecoration(prefixIcon: Icon(Icons.search), labelText: 'Nome ou código', border: OutlineInputBorder()),
            onChanged: (t) => setState(() => _busca = t),
          ),
        ),
        Expanded(
          child: _carregando
              ? const Center(child: CircularProgressIndicator())
              : lista.isEmpty
                  ? Center(
                      child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(_todos.isEmpty
                          ? 'Nenhum entrevistado cadastrado neste aparelho para o projeto. Conecte-se à internet para baixar a lista.'
                          : 'Nenhum entrevistado encontrado.'),
                    ))
                  : ListView.builder(
                      itemCount: lista.length,
                      itemBuilder: (ctx, i) {
                        final x = lista[i];
                        return ListTile(
                          leading: const Icon(Icons.person_outline, color: _azul),
                          title: Text('${x['nome'] ?? ''}'),
                          subtitle: Text([x['codigo'], x['categoria'], x['localidade']].where((v) => v != null && '$v'.isNotEmpty).join(' · ')),
                          onTap: () => widget.aoEscolher(x),
                        );
                      },
                    ),
        ),
        if (!obrigatorio)
          Padding(
            padding: const EdgeInsets.all(16),
            child: SizedBox(
              width: double.infinity,
              child: OutlinedButton(onPressed: () => widget.aoEscolher(null), child: const Text('Sem cadastro')),
            ),
          ),
      ],
    );
  }
}
