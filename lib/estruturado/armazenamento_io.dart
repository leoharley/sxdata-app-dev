import 'dart:io';

import 'package:path_provider/path_provider.dart';

import 'armazenamento.dart';

ArmazenamentoEstruturado criarArmazenamento() => ArmazenamentoArquivos();

/// Um arquivo JSON por chave em <documentos do app>/estruturado.
class ArmazenamentoArquivos extends ArmazenamentoEstruturado {
  Directory? _dir;

  /// Testes: pasta fixa em vez da de documentos do app.
  ArmazenamentoArquivos([this._dir]);

  Future<Directory> _pasta() async {
    if (_dir != null) return _dir!;
    final docs = await getApplicationDocumentsDirectory();
    final d = Directory('${docs.path}${Platform.pathSeparator}estruturado');
    if (!await d.exists()) await d.create(recursive: true);
    return _dir = d;
  }

  Future<File> _arquivo(String chave) async {
    final d = await _pasta();
    return File('${d.path}${Platform.pathSeparator}${ArmazenamentoEstruturado.chaveSegura(chave)}.json');
  }

  @override
  Future<void> gravar(String chave, String valor) async {
    final f = await _arquivo(chave);
    final tmp = File('${f.path}.tmp');
    await tmp.writeAsString(valor, flush: true);
    await tmp.rename(f.path);
  }

  @override
  Future<String?> ler(String chave) async {
    final f = await _arquivo(chave);
    if (await f.exists()) return f.readAsString();
    return null;
  }

  @override
  Future<void> apagar(String chave) async {
    final f = await _arquivo(chave);
    if (await f.exists()) await f.delete();
  }

  @override
  Future<List<String>> chaves(String prefixo) async {
    final d = await _pasta();
    final p = ArmazenamentoEstruturado.chaveSegura(prefixo);
    final out = <String>[];
    await for (final e in d.list()) {
      if (e is! File) continue;
      final nome = e.uri.pathSegments.last;
      if (!nome.endsWith('.json')) continue;
      final chave = nome.substring(0, nome.length - 5);
      if (chave.startsWith(p)) out.add(chave);
    }
    return out..sort();
  }
}
