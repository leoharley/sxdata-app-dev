import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

import '../estruturado/estruturado_provider.dart';
import '../estruturado/modelos.dart';
import '../models/form_response.dart';
import '../providers/form_provider.dart';
import '../services/local_storage_service.dart';
import '../services/registro_tentativas.dart';
import '../services/situacao_aparelho.dart';
import '../utils/web_download_helper.dart';

const _azul = Color(0xFF23345F);

/// Envios pendentes (Parte C): por coleta, a situação (pendente, erro,
/// aguardando mídia), as tentativas, o último erro e "Tentar agora".
/// "Exportar pendências" gera um JSON para o suporte recuperar uma coleta presa.
class EnviosPendentesScreen extends StatefulWidget {
  const EnviosPendentesScreen({super.key});

  @override
  State<EnviosPendentesScreen> createState() => _EnviosPendentesScreenState();
}

class _ItemSimples {
  final FormResponse form;
  final Map<String, dynamic> tentativas;
  final List<String> midias;
  _ItemSimples(this.form, this.tentativas, this.midias);
}

class _EnviosPendentesScreenState extends State<EnviosPendentesScreen> {
  List<_ItemSimples> _simples = [];
  List<Entrevista> _estruturadas = [];
  bool _carregando = true;
  bool _enviando = false;

  @override
  void initState() {
    super.initState();
    _carregar();
  }

  Future<void> _carregar() async {
    setState(() => _carregando = true);
    final formProvider = Provider.of<FormProvider>(context, listen: false);
    final estr = Provider.of<EstruturadoProvider>(context, listen: false);
    final itens = <_ItemSimples>[];
    try {
      final forms = [
        ...await LocalStorageService.getFormResponsesByStatus('pending'),
        ...await LocalStorageService.getFormResponsesByStatus('error'),
      ];
      Set<String> midias = {};
      try {
        midias = await formProvider.midiasPendentes();
      } catch (_) {}
      for (final f in forms) {
        itens.add(_ItemSimples(
          f,
          f.id != null ? await RegistroTentativas.de(f.id!) : const {},
          FormProvider.pendingMediaOfForm(f, midias),
        ));
      }
    } catch (_) {}
    await estr.recarregarEntrevistas();
    if (!mounted) return;
    setState(() {
      _simples = itens;
      _estruturadas = estr.pendentes;
      _carregando = false;
    });
  }

  Future<void> _tentarAgora({FormResponse? simples, Entrevista? estruturada}) async {
    setState(() => _enviando = true);
    final formProvider = Provider.of<FormProvider>(context, listen: false);
    final estr = Provider.of<EstruturadoProvider>(context, listen: false);
    final messenger = ScaffoldMessenger.of(context);
    try {
      if (simples != null && simples.syncStatus == 'error' && simples.id != null) {
        await LocalStorageService.updateFormSyncStatus(simples.id!, 'pending');
      }
      if (estruturada != null && estruturada.status == Entrevista.erro) {
        await estr.tentarDeNovo(estruturada);
      }
      await formProvider.syncPendingForms();
      final erro = formProvider.lastSyncError;
      messenger.showSnackBar(SnackBar(content: Text(erro ?? 'Sincronização concluída.')));
    } finally {
      if (mounted) setState(() => _enviando = false);
      await _carregar();
    }
  }

  Future<void> _exportar() async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      final dados = {
        'exportado_em': DateTime.now().toIso8601String(),
        'device_id': await Aparelho.id(),
        'app_versao': await Aparelho.versao(),
        'plataforma': Aparelho.plataforma,
        'coletas_simples': [for (final i in _simples) i.form.toJson()],
        'entrevistas_estruturadas': [for (final e in _estruturadas) e.toJson()],
      };
      final bytes = Uint8List.fromList(utf8.encode(const JsonEncoder.withIndent(' ').convert(dados)));
      final nome = 'sxdata_pendencias_${DateFormat('yyyyMMdd_HHmm').format(DateTime.now())}.json';
      if (kIsWeb) {
        WebDownloadHelper.downloadFile(bytes, nome);
      } else {
        final dir = await getTemporaryDirectory();
        final arq = File('${dir.path}/$nome');
        await arq.writeAsBytes(bytes, flush: true);
        await Share.shareXFiles([XFile(arq.path, mimeType: 'application/json')], subject: 'Pendências SXData');
      }
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('Não foi possível exportar: $e')));
    }
  }

  Widget _linha({
    required String titulo,
    required String situacao,
    required Color cor,
    required int tentativas,
    String? erro,
    required VoidCallback aoTentar,
  }) {
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(titulo, style: const TextStyle(fontWeight: FontWeight.w600, color: _azul)),
            const SizedBox(height: 6),
            Wrap(spacing: 8, runSpacing: 4, children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(color: cor.withValues(alpha: 0.15), borderRadius: BorderRadius.circular(10)),
                child: Text(situacao, style: TextStyle(color: cor, fontSize: 12, fontWeight: FontWeight.w600)),
              ),
              Text('$tentativas tentativa(s)', style: const TextStyle(fontSize: 12)),
            ]),
            if (erro != null && erro.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(erro, style: TextStyle(fontSize: 12, color: Colors.grey.shade800)),
            ],
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                onPressed: _enviando ? null : aoTentar,
                icon: const Icon(Icons.sync, size: 18),
                label: const Text('Tentar agora'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final fmt = DateFormat('dd/MM/yyyy HH:mm');
    final vazio = _simples.isEmpty && _estruturadas.isEmpty;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Envios pendentes'),
        actions: [
          IconButton(
            tooltip: 'Exportar pendências',
            icon: const Icon(Icons.ios_share),
            onPressed: vazio ? null : _exportar,
          ),
        ],
      ),
      body: _carregando
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _carregar,
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  if (_enviando) const LinearProgressIndicator(),
                  if (vazio)
                    const Padding(
                      padding: EdgeInsets.all(32),
                      child: Center(child: Text('Nenhum envio pendente neste aparelho.')),
                    ),
                  for (final i in _simples)
                    _linha(
                      titulo: 'Coleta ${i.form.id ?? ''} · questionário ${i.form.questionnaireId} · '
                          '${fmt.format(i.form.completedAt ?? i.form.startedAt)}',
                      situacao: i.form.syncStatus == 'error'
                          ? 'Erro'
                          : (i.midias.isNotEmpty ? 'Aguardando mídia' : 'Pendente'),
                      cor: i.form.syncStatus == 'error' ? Colors.red.shade700 : (i.midias.isNotEmpty ? Colors.orange.shade800 : _azul),
                      tentativas: ((i.tentativas['n'] as num?) ?? 0).toInt(),
                      erro: i.tentativas['erro']?.toString(),
                      aoTentar: () => _tentarAgora(simples: i.form),
                    ),
                  for (final e in _estruturadas)
                    _linha(
                      titulo: '${e.titulo} · ${e.moradores.length} morador(es) · ${fmt.format(e.finalizadaEm ?? e.atualizadaEm)}',
                      situacao: e.status == Entrevista.erro
                          ? 'Erro'
                          : ((e.ultimoErro ?? '').startsWith('Aguardando') ? 'Aguardando mídia' : 'Pendente'),
                      cor: e.status == Entrevista.erro ? Colors.red.shade700 : _azul,
                      tentativas: e.tentativas,
                      erro: e.ultimoErro,
                      aoTentar: () => _tentarAgora(estruturada: e),
                    ),
                ],
              ),
            ),
    );
  }
}
