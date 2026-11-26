import 'package:idb_shim/idb.dart';

import '../services/web_media_store/web_media_store_web.dart';
import 'armazenamento.dart';

ArmazenamentoEstruturado criarArmazenamento() => ArmazenamentoIndexedDb();

/// Object store "estruturado" do IndexedDB sxdata_media (versão 3).
class ArmazenamentoIndexedDb extends ArmazenamentoEstruturado {
  static const _store = WebMediaStore.estruturadoStore;

  @override
  Future<void> gravar(String chave, String valor) async {
    final db = await WebMediaStore.abrir();
    final txn = db.transaction(_store, idbModeReadWrite);
    await txn.objectStore(_store).put(valor, ArmazenamentoEstruturado.chaveSegura(chave));
    await txn.completed;
  }

  @override
  Future<String?> ler(String chave) async {
    final db = await WebMediaStore.abrir();
    final txn = db.transaction(_store, idbModeReadOnly);
    final v = await txn.objectStore(_store).getObject(ArmazenamentoEstruturado.chaveSegura(chave));
    await txn.completed;
    return v?.toString();
  }

  @override
  Future<void> apagar(String chave) async {
    final db = await WebMediaStore.abrir();
    final txn = db.transaction(_store, idbModeReadWrite);
    await txn.objectStore(_store).delete(ArmazenamentoEstruturado.chaveSegura(chave));
    await txn.completed;
  }

  @override
  Future<List<String>> chaves(String prefixo) async {
    final db = await WebMediaStore.abrir();
    final txn = db.transaction(_store, idbModeReadOnly);
    final p = ArmazenamentoEstruturado.chaveSegura(prefixo);
    final out = <String>[];
    await for (final c in txn.objectStore(_store).openKeyCursor(autoAdvance: true)) {
      final k = c.key.toString();
      if (k.startsWith(p)) out.add(k);
    }
    await txn.completed;
    return out..sort();
  }
}
