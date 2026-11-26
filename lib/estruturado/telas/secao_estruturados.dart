import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../providers/auth_provider.dart';
import '../../providers/form_provider.dart';
import '../estruturado_provider.dart';
import '../modelos.dart';
import 'tela_entrevista.dart';

const _azul = Color(0xFF23345F);
const _verde = Color(0xFF8FAE5D);

/// Bloco do painel inicial: entrevistas estruturadas em andamento, na fila
/// e enviadas, e os formulários estruturados disponíveis (selo "Domiciliar").
class SecaoEstruturados extends StatelessWidget {
  const SecaoEstruturados({super.key});

  static Future<void> abrir(BuildContext context, Entrevista e) async {
    final prov = Provider.of<EstruturadoProvider>(context, listen: false);
    final f = await prov.formularioDa(e);
    if (!context.mounted) return;
    if (f == null) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('A versão deste formulário não está no aparelho. Conecte-se à internet e atualize a lista.')));
      return;
    }
    await Navigator.push(context, MaterialPageRoute(builder: (_) => TelaEntrevista(formulario: f, entrevista: e)));
    await prov.recarregarEntrevistas();
  }

  static Future<void> iniciar(BuildContext context, FormularioEstruturado f) async {
    final prov = Provider.of<EstruturadoProvider>(context, listen: false);
    final user = Provider.of<AuthProvider>(context, listen: false).user;
    final e = await prov.iniciar(f, user?.id ?? 0);
    if (!context.mounted) return;
    await Navigator.push(context, MaterialPageRoute(builder: (_) => TelaEntrevista(formulario: f, entrevista: e)));
    await prov.recarregarEntrevistas();
  }

  @override
  Widget build(BuildContext context) {
    return Consumer<EstruturadoProvider>(
      builder: (context, prov, _) {
        final andamento = prov.emAndamento;
        final fila = prov.pendentes;
        final enviadas = prov.enviadas;
        if (prov.formularios.isEmpty && andamento.isEmpty && fila.isEmpty && enviadas.isEmpty) {
          return const SizedBox.shrink();
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (andamento.isNotEmpty) ...[
              _Cartao(
                titulo: 'Entrevistas em andamento',
                icone: Icons.edit_note,
                cor: Colors.orange.shade700,
                filhos: [for (final e in andamento) _ItemEntrevista(e: e)],
              ),
              const SizedBox(height: 16),
            ],
            if (fila.isNotEmpty) ...[
              _Cartao(
                titulo: 'Entrevistas domiciliares para enviar',
                icone: Icons.cloud_upload_outlined,
                cor: _azul,
                acao: TextButton.icon(
                  onPressed: () => Provider.of<FormProvider>(context, listen: false).syncPendingForms(),
                  icon: const Icon(Icons.sync, size: 18),
                  label: const Text('Enviar'),
                ),
                filhos: [for (final e in fila) _ItemEntrevista(e: e)],
              ),
              const SizedBox(height: 16),
            ],
            if (enviadas.isNotEmpty) ...[
              _Cartao(
                titulo: 'Entrevistas domiciliares enviadas (${enviadas.length})',
                icone: Icons.cloud_done_outlined,
                cor: _verde,
                recolhido: true,
                filhos: [for (final e in enviadas.take(30)) _ItemEntrevista(e: e)],
              ),
              const SizedBox(height: 16),
            ],
            if (prov.formularios.isNotEmpty) ...[
              if (prov.doCache)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text('Formulários domiciliares salvos no aparelho (sem conexão).',
                      style: TextStyle(fontSize: 12, color: Colors.grey.shade700)),
                ),
              for (final f in prov.formularios)
                Card(
                  margin: const EdgeInsets.only(bottom: 10),
                  child: ListTile(
                    contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                    leading: const CircleAvatar(backgroundColor: _azul, child: Icon(Icons.home_work_outlined, color: Colors.white)),
                    title: Text(f.titulo, style: const TextStyle(fontWeight: FontWeight.w600, color: _azul)),
                    subtitle: Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                            decoration: BoxDecoration(color: _verde, borderRadius: BorderRadius.circular(10)),
                            child: const Text('Domiciliar', style: TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w600)),
                          ),
                          Text('${f.totalPerguntas} questões · versão ${f.versao}', style: const TextStyle(fontSize: 12)),
                          if (f.projectName != null) Text(f.projectName!, style: const TextStyle(fontSize: 12)),
                        ],
                      ),
                    ),
                    trailing: const Icon(Icons.play_circle_fill, color: _verde, size: 32),
                    onTap: () => iniciar(context, f),
                  ),
                ),
            ],
          ],
        );
      },
    );
  }
}

class _Cartao extends StatelessWidget {
  final String titulo;
  final IconData icone;
  final Color cor;
  final List<Widget> filhos;
  final Widget? acao;
  final bool recolhido;
  const _Cartao({required this.titulo, required this.icone, required this.cor, required this.filhos, this.acao, this.recolhido = false});

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Theme(
        data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          initiallyExpanded: !recolhido,
          leading: Icon(icone, color: cor),
          title: Text(titulo, style: TextStyle(fontWeight: FontWeight.w600, color: cor)),
          trailing: acao,
          children: filhos,
        ),
      ),
    );
  }
}

class _ItemEntrevista extends StatelessWidget {
  final Entrevista e;
  const _ItemEntrevista({required this.e});

  String get _situacao {
    switch (e.status) {
      case Entrevista.rascunho:
        return 'Em andamento';
      case Entrevista.pendente:
        return e.ultimoErro != null && e.ultimoErro!.startsWith('Aguardando') ? 'Aguardando mídia' : 'Pendente de envio';
      case Entrevista.erro:
        return 'Erro no envio';
      default:
        return 'Enviada${e.serverId != null ? ' (nº ${e.serverId})' : ''}';
    }
  }

  @override
  Widget build(BuildContext context) {
    final prov = Provider.of<EstruturadoProvider>(context, listen: false);
    final fmt = DateFormat('dd/MM HH:mm');
    final chefe = e.moradores.isNotEmpty ? e.moradores.first.nome : null;
    final linhas = <String>[
      '$_situacao · ${e.moradores.length} morador(es) · ${fmt.format(e.atualizadaEm)}',
      if (e.tentativas > 0 && e.status != Entrevista.enviada) '${e.tentativas} tentativa(s)',
      if (e.ultimoErro != null && e.status != Entrevista.enviada) e.ultimoErro!,
    ];
    return ListTile(
      title: Text(chefe != null && chefe.isNotEmpty ? '$chefe — ${e.titulo}' : e.titulo, maxLines: 2, overflow: TextOverflow.ellipsis),
      subtitle: Text(linhas.join('\n'), style: const TextStyle(fontSize: 12)),
      isThreeLine: linhas.length > 1,
      onTap: () async {
        if (e.status == Entrevista.rascunho) {
          await SecaoEstruturados.abrir(context, e);
          return;
        }
        await _opcoes(context, prov);
      },
      trailing: e.status == Entrevista.rascunho
          ? IconButton(
              icon: Icon(Icons.delete_outline, color: Colors.red.shade700),
              tooltip: 'Excluir rascunho',
              onPressed: () async {
                final ok = await showDialog<bool>(
                  context: context,
                  builder: (ctx) => AlertDialog(
                    title: const Text('Excluir esta entrevista?'),
                    content: const Text('As respostas coletadas serão apagadas do aparelho. Isso não pode ser desfeito.'),
                    actions: [
                      TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
                      ElevatedButton(
                          style: ElevatedButton.styleFrom(backgroundColor: Colors.red.shade700),
                          onPressed: () => Navigator.pop(ctx, true),
                          child: const Text('Excluir')),
                    ],
                  ),
                );
                if (ok == true) await prov.excluir(e);
              },
            )
          : const Icon(Icons.more_vert),
    );
  }

  Future<void> _opcoes(BuildContext context, EstruturadoProvider prov) async {
    final escolha = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Wrap(
          children: [
            ListTile(
              leading: const Icon(Icons.edit),
              title: Text(e.status == Entrevista.enviada ? 'Editar e reenviar' : 'Editar antes de enviar'),
              onTap: () => Navigator.pop(ctx, 'editar'),
            ),
            if (e.status != Entrevista.enviada)
              ListTile(leading: const Icon(Icons.sync), title: const Text('Tentar enviar agora'), onTap: () => Navigator.pop(ctx, 'enviar')),
          ],
        ),
      ),
    );
    if (!context.mounted) return;
    if (escolha == 'editar') {
      await prov.reabrir(e);
      if (context.mounted) await SecaoEstruturados.abrir(context, e);
    } else if (escolha == 'enviar') {
      if (e.status == Entrevista.erro) await prov.tentarDeNovo(e);
      if (context.mounted) await Provider.of<FormProvider>(context, listen: false).syncPendingForms();
    }
  }
}
