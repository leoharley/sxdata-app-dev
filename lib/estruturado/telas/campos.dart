// Campos de resposta de cada tipo de questão do formulário estruturado.
// A resposta segue o formato do motor: {'valor': ..., 'nsnr': true,
// 'complementos': {opcao: txt}, 'complemento': txt}.

import 'dart:io' as io;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../services/image_downscaler/image_downscaler.dart';
import '../../services/location_service.dart';
import '../../services/photo_storage_service.dart';
import '../../services/platform_caps.dart';
import '../../services/web_media_store/web_media_store.dart';
import '../../utils/phone_format.dart';
import '../expressao.dart';

typedef AoResponder = void Function(Map<String, dynamic>? resp);

const _azul = Color(0xFF23345F);
const _verde = Color(0xFF8FAE5D);

/// Máscara simples por modelo ("###.###.###-##").
class MascaraFormatter extends TextInputFormatter {
  final String modelo;
  MascaraFormatter(this.modelo);

  static String aplicar(String modelo, String texto) {
    final d = texto.replaceAll(RegExp(r'\D'), '');
    final b = StringBuffer();
    var i = 0;
    for (final c in modelo.split('')) {
      if (i >= d.length) break;
      if (c == '#') {
        b.write(d[i++]);
      } else {
        b.write(c);
      }
    }
    return b.toString();
  }

  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue newValue) {
    var d = newValue.text.replaceAll(RegExp(r'\D'), '');
    final apagou = newValue.text.length < oldValue.text.length;
    if (apagou && d == oldValue.text.replaceAll(RegExp(r'\D'), '') && d.isNotEmpty) {
      d = d.substring(0, d.length - 1);
    }
    final max = '#'.allMatches(modelo).length;
    if (d.length > max) d = d.substring(0, max);
    final t = aplicar(modelo, d);
    return TextEditingValue(text: t, selection: TextSelection.collapsed(offset: t.length));
  }
}

/// Moeda: os dígitos entram pela direita (1 → 0,01; 12345 → 123,45).
class MoedaFormatter extends TextInputFormatter {
  static final _fmt = NumberFormat.currency(locale: 'pt_BR', symbol: '', decimalDigits: 2);

  static String formatar(num v) => _fmt.format(v).trim();

  static double? valor(String texto) {
    final d = texto.replaceAll(RegExp(r'\D'), '');
    if (d.isEmpty) return null;
    return int.parse(d) / 100;
  }

  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue newValue) {
    var d = newValue.text.replaceAll(RegExp(r'\D'), '');
    if (d.length > 13) d = d.substring(0, 13);
    if (d.isEmpty) return const TextEditingValue(text: '');
    final t = formatar(int.parse(d) / 100);
    return TextEditingValue(text: t, selection: TextSelection.collapsed(offset: t.length));
  }
}

String formatarNumero(dynamic v, String formato) {
  if (v is! num) return v?.toString() ?? '';
  switch (formato) {
    case 'moeda':
      return 'R\$ ${MoedaFormatter.formatar(v)}';
    case 'duracao':
      final m = v.toInt();
      return '${m ~/ 60} h ${m % 60} min';
    case 'inteiro':
      return v.toInt().toString();
    case 'decimal':
      return NumberFormat.decimalPatternDigits(locale: 'pt_BR', decimalDigits: 2).format(v);
    default:
      return v == v.truncateToDouble() ? v.toInt().toString() : v.toString().replaceAll('.', ',');
  }
}

/// Campo de texto com controller próprio (mantém o cursor entre rebuilds).
class CampoTexto extends StatefulWidget {
  final String inicial;
  final String? rotulo;
  final bool habilitado;
  final TextInputType? teclado;
  final List<TextInputFormatter>? formatadores;
  final int linhas;
  final ValueChanged<String> aoMudar;
  final Widget? sufixo;
  final double escala;

  const CampoTexto({
    super.key,
    required this.inicial,
    required this.aoMudar,
    this.rotulo,
    this.habilitado = true,
    this.teclado,
    this.formatadores,
    this.linhas = 1,
    this.sufixo,
    this.escala = 1,
  });

  @override
  State<CampoTexto> createState() => _CampoTextoState();
}

class _CampoTextoState extends State<CampoTexto> {
  late final TextEditingController _c = TextEditingController(text: widget.inicial);

  @override
  void didUpdateWidget(CampoTexto old) {
    super.didUpdateWidget(old);
    // Valor trocado de fora (preenchimento automático, data do calendário)
    if (widget.inicial != old.inicial && widget.inicial != _c.text) {
      _c.text = widget.inicial;
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: _c,
      enabled: widget.habilitado,
      keyboardType: widget.linhas > 1 ? TextInputType.multiline : widget.teclado,
      inputFormatters: widget.formatadores,
      minLines: widget.linhas > 1 ? widget.linhas : 1,
      maxLines: widget.linhas > 1 ? null : 1,
      style: TextStyle(fontSize: 16 * widget.escala),
      decoration: InputDecoration(
        labelText: widget.rotulo,
        border: const OutlineInputBorder(),
        filled: true,
        fillColor: widget.habilitado ? Colors.white : Colors.grey.shade200,
        suffixIcon: widget.sufixo,
      ),
      onChanged: widget.aoMudar,
    );
  }
}

/// Campo da questão conforme o tipo.
class CampoQuestao extends StatelessWidget {
  final Map<String, dynamic> p;
  final Map<String, dynamic>? resp;
  final List<Map<String, dynamic>> opcoes;
  final Resultado? calculado;
  final AoResponder aoResponder;

  /// Chave do escopo (morador/repetição), para os controllers não se misturarem.
  final String escopo;

  /// Identificador numérico da entrevista (nome das fotos no aparelho).
  final int idFotos;
  final double escala;

  const CampoQuestao({
    super.key,
    required this.p,
    required this.resp,
    required this.opcoes,
    required this.aoResponder,
    required this.escopo,
    required this.idFotos,
    this.calculado,
    this.escala = 1,
  });

  String get tipo => (p['tipo'] ?? 'texto').toString();
  String get _k => '$escopo|${p['codigo']}';
  bool get _ns => resp?['nsnr'] == true;
  dynamic get _v => resp?['valor'];

  Map<String, dynamic> _com(Map<String, dynamic> extra) {
    final r = <String, dynamic>{...?resp}..remove('nsnr');
    r.addAll(extra);
    return r;
  }

  @override
  Widget build(BuildContext context) {
    final campo = _campo(context);
    final temNsnr = p['nsnr'] == true && !const ['unica', 'multipla', 'calculado', 'mensagem'].contains(tipo);
    final comp = p['complemento'];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        campo,
        if (temNsnr)
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            value: _ns,
            title: Text('NS/NR (não sabe / não respondeu)', style: TextStyle(fontSize: 15 * escala)),
            onChanged: (v) => aoResponder(v == true ? {'nsnr': true} : null),
          ),
        if (comp is Map && !_ns) ...[
          const SizedBox(height: 12),
          CampoTexto(
            key: ValueKey('$_k|comp'),
            inicial: (resp?['complemento'] ?? '').toString(),
            rotulo: '${comp['rotulo'] ?? 'Complemento'}${comp['obrigatorio'] == true ? '' : ' (opcional)'}',
            escala: escala,
            aoMudar: (t) => aoResponder(_com({'complemento': t})),
          ),
        ],
      ],
    );
  }

  Widget _campo(BuildContext context) {
    switch (tipo) {
      case 'mensagem':
        return const SizedBox.shrink();
      case 'calculado':
        return _calculado();
      case 'unica':
        return _unica();
      case 'multipla':
        return _multipla();
      case 'inteiro':
        return _texto(teclado: TextInputType.number, formatadores: [FilteringTextInputFormatter.digitsOnly],
            converter: (t) => int.tryParse(t), exibir: (v) => '${v ?? ''}');
      case 'decimal':
        return _texto(
            teclado: const TextInputType.numberWithOptions(decimal: true),
            formatadores: [FilteringTextInputFormatter.allow(RegExp(r'[0-9,]'))],
            converter: (t) => double.tryParse(t.replaceAll(',', '.')),
            exibir: (v) => v is num ? v.toString().replaceAll('.', ',') : '${v ?? ''}');
      case 'moeda':
        return _texto(
            teclado: TextInputType.number,
            formatadores: [MoedaFormatter()],
            converter: (t) => MoedaFormatter.valor(t),
            exibir: (v) => v is num ? MoedaFormatter.formatar(v) : '',
            prefixo: 'R\$');
      case 'telefone':
        return _texto(teclado: TextInputType.phone, formatadores: [PhoneInputFormatter()], exibir: (v) => formatPhone('${v ?? ''}'));
      case 'cpf':
        return _texto(teclado: TextInputType.number, formatadores: [MascaraFormatter('###.###.###-##')]);
      case 'cnpj':
        return _texto(teclado: TextInputType.number, formatadores: [MascaraFormatter('##.###.###/####-##')]);
      case 'data':
        return _data(context);
      case 'hora':
        return _hora(context);
      case 'texto_longo':
        return _texto(linhas: 4);
      case 'composto':
        return _composto();
      case 'lista':
        return _lista();
      case 'foto':
        return CampoFoto(key: ValueKey('$_k|foto'), valor: _v is String ? _v as String : null, idFotos: idFotos,
            aoMudar: (nome) => aoResponder(nome == null ? null : {'valor': nome}));
      case 'coordenadas':
        return CampoCoordenadas(key: ValueKey('$_k|gps'), valor: _v is Map ? Map<String, dynamic>.from(_v as Map) : null,
            aoMudar: (v) => aoResponder(v == null ? null : {'valor': v}));
      default:
        return _texto();
    }
  }

  Widget _calculado() {
    final c = calculado;
    final fmt = (p['formato'] ?? 'decimal').toString();
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(color: const Color(0xFFF1F6EA), borderRadius: BorderRadius.circular(8)),
      child: Row(
        children: [
          const Icon(Icons.calculate_outlined, color: _verde),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              c?.valor == null ? 'Ainda sem valor' : formatarNumero(c!.valor, fmt),
              style: TextStyle(fontSize: 20 * escala, fontWeight: FontWeight.w600, color: _azul),
            ),
          ),
          if (c?.incompleto == true)
            Chip(
              label: const Text('incompleta'),
              backgroundColor: Colors.orange.shade100,
              labelStyle: TextStyle(color: Colors.orange.shade900, fontSize: 12),
            ),
        ],
      ),
    );
  }

  Widget _texto({
    TextInputType? teclado,
    List<TextInputFormatter>? formatadores,
    dynamic Function(String t)? converter,
    String Function(dynamic v)? exibir,
    int linhas = 1,
    String? prefixo,
  }) {
    final inicial = _ns ? '' : (exibir != null ? exibir(_v) : '${_v ?? ''}');
    return CampoTexto(
      key: ValueKey('$_k|txt'),
      inicial: inicial,
      habilitado: !_ns,
      teclado: teclado,
      formatadores: formatadores,
      linhas: linhas,
      escala: escala,
      sufixo: prefixo != null ? Padding(padding: const EdgeInsets.all(14), child: Text(prefixo)) : null,
      aoMudar: (t) {
        if (t.trim().isEmpty) {
          aoResponder(resp?['complemento'] != null ? _com({'valor': null}) : null);
          return;
        }
        final v = converter != null ? (converter(t) ?? t) : t;
        aoResponder(_com({'valor': v}));
      },
    );
  }

  Widget _unica() {
    final comps = Map<String, dynamic>.from(resp?['complementos'] as Map? ?? const {});
    return Column(
      children: [
        for (final o in opcoes) ...[
          RadioListTile<String>(
            contentPadding: EdgeInsets.zero,
            value: o['valor'].toString(),
            groupValue: _v is String ? _v as String : null,
            activeColor: _azul,
            title: Text(o['texto'].toString(), style: TextStyle(fontSize: 16 * escala)),
            onChanged: (v) => aoResponder({
              'valor': v,
              if (comps.containsKey(v)) 'complementos': {v: comps[v]},
              if (resp?['complemento'] != null) 'complemento': resp!['complemento'],
            }),
          ),
          if (_v == o['valor'] && o['complemento'] is Map) _complementoOpcao(o, comps),
        ],
      ],
    );
  }

  Widget _multipla() {
    final marcadas = [for (final x in (_v is List ? _v as List : const [])) x.toString()];
    final comps = Map<String, dynamic>.from(resp?['complementos'] as Map? ?? const {});
    final exclusivas = {for (final o in opcoes) if (o['exclusiva'] == true) o['valor'].toString()};
    // [multipla max=N]: atingido o limite, as outras opções (não exclusivas) ficam travadas
    final max = p['max_opcoes'] is num ? (p['max_opcoes'] as num).toInt() : 0;
    final noLimite = max > 0 && marcadas.where((x) => !exclusivas.contains(x)).length >= max;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (max > 0)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Text(
              'Marque até $max opções${marcadas.isNotEmpty ? ' (${marcadas.length} marcada${marcadas.length == 1 ? '' : 's'})' : ''}.',
              style: TextStyle(fontSize: 13 * escala, color: noLimite ? Colors.orange.shade800 : Colors.grey.shade700),
            ),
          ),
        for (final o in opcoes) ...[
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            activeColor: _azul,
            value: marcadas.contains(o['valor']),
            enabled: !(noLimite && !marcadas.contains(o['valor']) && !exclusivas.contains(o['valor'].toString())),
            title: Text(o['texto'].toString(), style: TextStyle(fontSize: 16 * escala)),
            onChanged: (sim) {
              final v = o['valor'].toString();
              var nova = [...marcadas];
              if (sim == true) {
                // Exclusiva desmarca as outras; outra desmarca a exclusiva
                nova = exclusivas.contains(v) ? [v] : [...nova.where((x) => !exclusivas.contains(x)), v];
              } else {
                nova.remove(v);
              }
              final c = {for (final e in comps.entries) if (nova.contains(e.key)) e.key: e.value};
              aoResponder(nova.isEmpty
                  ? null
                  : {'valor': nova, if (c.isNotEmpty) 'complementos': c, if (resp?['complemento'] != null) 'complemento': resp!['complemento']});
            },
          ),
          if (marcadas.contains(o['valor']) && o['complemento'] is Map) _complementoOpcao(o, comps),
        ],
      ],
    );
  }

  Widget _complementoOpcao(Map<String, dynamic> o, Map<String, dynamic> comps) {
    final c = o['complemento'] as Map;
    final v = o['valor'].toString();
    final inteiro = c['tipo'] == 'inteiro';
    return Padding(
      padding: const EdgeInsets.only(left: 40, bottom: 8),
      child: CampoTexto(
        key: ValueKey('$_k|op|$v'),
        inicial: (comps[v] ?? '').toString(),
        rotulo: '${c['rotulo'] ?? 'Qual'}${c['obrigatorio'] == false ? ' (opcional)' : ''}',
        teclado: inteiro ? TextInputType.number : null,
        formatadores: inteiro ? [FilteringTextInputFormatter.digitsOnly] : null,
        escala: escala,
        aoMudar: (t) {
          final novos = {...comps, v: t};
          aoResponder(_com({'complementos': novos}));
        },
      ),
    );
  }

  Widget _data(BuildContext context) {
    String exibir(dynamic v) {
      final m = v is String ? RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(v) : null;
      return m != null ? '${m[3]}/${m[2]}/${m[1]}' : '${v ?? ''}';
    }

    return Row(
      children: [
        Expanded(
          child: CampoTexto(
            key: ValueKey('$_k|data'),
            inicial: _ns ? '' : exibir(_v),
            rotulo: 'dd/mm/aaaa',
            habilitado: !_ns,
            teclado: TextInputType.number,
            formatadores: [MascaraFormatter('##/##/####')],
            escala: escala,
            aoMudar: (t) {
              final m = RegExp(r'^(\d{2})/(\d{2})/(\d{4})$').firstMatch(t);
              if (t.isEmpty) {
                aoResponder(null);
              } else if (m != null && Expressao.dataValida(int.parse(m[3]!), int.parse(m[2]!), int.parse(m[1]!))) {
                aoResponder(_com({'valor': '${m[3]}-${m[2]}-${m[1]}'}));
              } else {
                aoResponder(_com({'valor': t}));
              }
            },
          ),
        ),
        IconButton(
          icon: const Icon(Icons.calendar_month, color: _azul),
          onPressed: _ns
              ? null
              : () async {
                  final atual = _v is String ? DateTime.tryParse(_v as String) : null;
                  final d = await showDatePicker(
                    context: context,
                    initialDate: atual ?? DateTime.now(),
                    firstDate: DateTime(1900),
                    lastDate: DateTime(2100),
                    locale: const Locale('pt', 'BR'),
                  );
                  if (d != null) {
                    aoResponder(_com({'valor': DateFormat('yyyy-MM-dd').format(d)}));
                  }
                },
        ),
      ],
    );
  }

  Widget _hora(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: CampoTexto(
            key: ValueKey('$_k|hora'),
            inicial: _ns ? '' : '${_v ?? ''}',
            rotulo: 'HH:MM',
            habilitado: !_ns,
            teclado: TextInputType.number,
            formatadores: [MascaraFormatter('##:##')],
            escala: escala,
            aoMudar: (t) => aoResponder(t.isEmpty ? null : _com({'valor': t})),
          ),
        ),
        IconButton(
          icon: const Icon(Icons.access_time, color: _azul),
          onPressed: _ns
              ? null
              : () async {
                  final t = await showTimePicker(context: context, initialTime: TimeOfDay.now());
                  if (t != null) {
                    aoResponder(_com({'valor': '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}'}));
                  }
                },
        ),
      ],
    );
  }

  Widget _composto() {
    final v = Map<String, dynamic>.from(_v is Map ? _v as Map : const {});
    final campos = [for (final c in (p['campos'] as List? ?? const [])) Map<String, dynamic>.from(c as Map)];
    return Row(
      children: [
        for (final c in campos) ...[
          Expanded(
            child: CampoTexto(
              key: ValueKey('$_k|c|${c['codigo']}'),
              inicial: _ns ? '' : '${v[c['codigo']] ?? ''}',
              rotulo: c['rotulo']?.toString(),
              habilitado: !_ns,
              teclado: const ['inteiro', 'decimal', 'moeda'].contains(c['tipo']) ? TextInputType.number : null,
              formatadores: c['tipo'] == 'inteiro' ? [FilteringTextInputFormatter.digitsOnly] : null,
              escala: escala,
              aoMudar: (t) {
                final novo = {...v};
                if (t.trim().isEmpty) {
                  novo.remove(c['codigo']);
                } else {
                  novo[c['codigo'].toString()] = c['tipo'] == 'inteiro' ? (int.tryParse(t) ?? t) : t;
                }
                aoResponder(novo.isEmpty ? null : _com({'valor': novo}));
              },
            ),
          ),
          if (c != campos.last) const SizedBox(width: 12),
        ],
      ],
    );
  }

  Widget _lista() {
    final n = (p['itens'] is num ? (p['itens'] as num).toInt() : 3).clamp(1, 20);
    final v = [for (final x in (_v is List ? _v as List : const [])) x?.toString() ?? ''];
    while (v.length < n) {
      v.add('');
    }
    return Column(
      children: [
        for (var i = 0; i < n; i++)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: CampoTexto(
              key: ValueKey('$_k|l|$i'),
              inicial: v[i],
              rotulo: '${i + 1}º',
              escala: escala,
              aoMudar: (t) {
                final novo = [...v];
                novo[i] = t;
                while (novo.isNotEmpty && novo.last.trim().isEmpty) {
                  novo.removeLast();
                }
                aoResponder(novo.isEmpty ? null : _com({'valor': novo}));
              },
            ),
          ),
      ],
    );
  }
}

/// Foto: usa a câmera e a fila de fotos de sempre. O valor é o nome do
/// arquivo que sobe para o painel.
class CampoFoto extends StatefulWidget {
  final String? valor;
  final int idFotos;
  final ValueChanged<String?> aoMudar;
  const CampoFoto({super.key, required this.valor, required this.idFotos, required this.aoMudar});

  @override
  State<CampoFoto> createState() => _CampoFotoState();
}

class _CampoFotoState extends State<CampoFoto> {
  bool _ocupado = false;
  Uint8List? _bytes;
  String? _caminho;

  @override
  void initState() {
    super.initState();
    _carregarPrevia();
  }

  Future<void> _carregarPrevia() async {
    final nome = widget.valor;
    if (nome == null) return;
    try {
      if (PlatformCaps.isWeb) {
        final b = await WebMediaStore.readBytes(nome);
        if (mounted) setState(() => _bytes = b);
      } else {
        final c = await PhotoStorageService.getPhotoLocalPath(nome);
        if (mounted) setState(() => _caminho = c);
      }
    } catch (_) {}
  }

  Future<void> _descartar(String nome) async {
    try {
      if (PlatformCaps.isWeb) {
        await WebMediaStore.delete(nome);
      } else {
        // Foto refeita: a anterior sai da fila para não subir à toa
        await PhotoStorageService.updatePhotoSyncStatus(nome, 'synced');
        await PhotoStorageService.removePhotoAfterSync(nome);
      }
    } catch (_) {}
  }

  Future<void> _tirar() async {
    setState(() => _ocupado = true);
    try {
      if (PlatformCaps.hasPermissionHandler) {
        final s = await Permission.camera.request();
        if (!s.isGranted) throw Exception('Permissão da câmera negada.');
      }
      final foto = await ImagePicker().pickImage(
        source: ImageSource.camera,
        maxWidth: PlatformCaps.isWeb ? null : 1600,
        maxHeight: PlatformCaps.isWeb ? null : 1600,
        imageQuality: PlatformCaps.isWeb ? null : 70,
      );
      if (foto == null) return;
      String nome;
      if (PlatformCaps.isWeb) {
        final bytes = await ImageDownscaler.downscale(await foto.readAsBytes(), maxDimension: 1600, quality: 0.7);
        if (bytes.isEmpty) throw Exception('A foto veio vazia.');
        nome = 'estr_${widget.idFotos}_${DateTime.now().millisecondsSinceEpoch}.jpg';
        await WebMediaStore.save(filename: nome, bytes: bytes, kind: 'photo');
        _bytes = bytes;
      } else {
        nome = await PhotoStorageService.savePhotoOffline(io.File(foto.path), widget.idFotos, photoType: 'photo1');
        _caminho = await PhotoStorageService.getPhotoLocalPath(nome);
      }
      final antiga = widget.valor;
      widget.aoMudar(nome);
      if (antiga != null && antiga != nome) await _descartar(antiga);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Não foi possível anexar a foto: $e')));
      }
    } finally {
      if (mounted) setState(() => _ocupado = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    Widget? previa;
    if (_bytes != null) {
      previa = Image.memory(_bytes!, height: 200, fit: BoxFit.cover, cacheHeight: 400);
    } else if (_caminho != null && !PlatformCaps.isWeb) {
      previa = Image.file(io.File(_caminho!), height: 200, fit: BoxFit.cover, cacheHeight: 400);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (previa != null) ClipRRect(borderRadius: BorderRadius.circular(8), child: previa),
        if (widget.valor != null && previa == null)
          const ListTile(leading: Icon(Icons.check_circle, color: _verde), title: Text('Foto anexada')),
        const SizedBox(height: 8),
        ElevatedButton.icon(
          onPressed: _ocupado ? null : _tirar,
          icon: _ocupado
              ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
              : const Icon(Icons.camera_alt),
          label: Text(widget.valor == null ? 'Tirar foto' : 'Tirar outra foto'),
        ),
      ],
    );
  }
}

/// Coordenadas: captura automática (com o LocationService de sempre),
/// tentar de novo e recapturar.
class CampoCoordenadas extends StatefulWidget {
  final Map<String, dynamic>? valor;
  final ValueChanged<Map<String, dynamic>?> aoMudar;
  const CampoCoordenadas({super.key, required this.valor, required this.aoMudar});

  @override
  State<CampoCoordenadas> createState() => _CampoCoordenadasState();
}

class _CampoCoordenadasState extends State<CampoCoordenadas> {
  bool _buscando = false;
  String? _erro;

  @override
  void initState() {
    super.initState();
    if (widget.valor == null) WidgetsBinding.instance.addPostFrameCallback((_) => _capturar());
  }

  Future<void> _capturar() async {
    if (_buscando) return;
    setState(() {
      _buscando = true;
      _erro = null;
    });
    try {
      final r = await LocationService.obterPosicao();
      if (r.ok) {
        widget.aoMudar({
          'lat': double.parse(r.position!.latitude.toStringAsFixed(7)),
          'lng': double.parse(r.position!.longitude.toStringAsFixed(7)),
          'precisao': r.position!.accuracy.round(),
        });
      } else {
        _erro = r.erro;
      }
    } catch (e) {
      _erro = 'Não foi possível obter a localização: $e';
    } finally {
      if (mounted) setState(() => _buscando = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final v = widget.valor;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (v != null)
          ListTile(
            leading: const Icon(Icons.location_on, color: _verde),
            title: Text('${v['lat']}, ${v['lng']}'),
            subtitle: v['precisao'] != null ? Text('Precisão aproximada: ${v['precisao']} m') : null,
          ),
        if (_buscando)
          const ListTile(
            leading: SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2)),
            title: Text('Obtendo localização...'),
          ),
        if (_erro != null && !_buscando)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(_erro!, style: TextStyle(color: Colors.red.shade700)),
          ),
        OutlinedButton.icon(
          onPressed: _buscando ? null : _capturar,
          icon: const Icon(Icons.my_location),
          label: Text(v == null ? 'Tentar de novo' : 'Recapturar'),
        ),
      ],
    );
  }
}
