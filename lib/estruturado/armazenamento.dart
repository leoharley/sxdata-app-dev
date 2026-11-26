// Armazenamento chave-valor dos formulários estruturados: definições em
// cache, rascunhos, entrevistas pendentes e entrevistados.
//
// Não usa SharedPreferences/localStorage: uma entrevista com 8 moradores
// passa de 100 KB, e o limite do navegador é de ~5 MB.
//  - Nativo: um arquivo JSON por chave em <documentos>/estruturado (gravação
//    em arquivo temporário + rename, para não corromper se o app fechar).
//  - Web: object store "estruturado" no IndexedDB sxdata_media.
// Atualizar o app não apaga nada: a pasta e o banco são os mesmos.

import 'armazenamento_io.dart'
    if (dart.library.html) 'armazenamento_web.dart' as plataforma;

abstract class ArmazenamentoEstruturado {
  Future<void> gravar(String chave, String valor);
  Future<String?> ler(String chave);
  Future<void> apagar(String chave);
  Future<List<String>> chaves(String prefixo);

  static ArmazenamentoEstruturado? _instancia;

  static ArmazenamentoEstruturado get instancia =>
      _instancia ??= plataforma.criarArmazenamento();

  /// Testes: troca a implementação (ex.: [ArmazenamentoMemoria]).
  static set instancia(ArmazenamentoEstruturado a) => _instancia = a;

  /// Só caracteres seguros para nome de arquivo.
  static String chaveSegura(String chave) =>
      chave.replaceAll(RegExp(r'[^A-Za-z0-9_.\-]'), '_');
}

/// Em memória (testes). [copiar] simula "fechar e reabrir": o mapa é o
/// mesmo, mas nenhum objeto da sessão anterior sobrevive.
class ArmazenamentoMemoria extends ArmazenamentoEstruturado {
  final Map<String, String> dados;
  ArmazenamentoMemoria([Map<String, String>? dados]) : dados = dados ?? {};

  @override
  Future<void> gravar(String chave, String valor) async => dados[chave] = valor;

  @override
  Future<String?> ler(String chave) async => dados[chave];

  @override
  Future<void> apagar(String chave) async => dados.remove(chave);

  @override
  Future<List<String>> chaves(String prefixo) async =>
      dados.keys.where((k) => k.startsWith(prefixo)).toList()..sort();
}
