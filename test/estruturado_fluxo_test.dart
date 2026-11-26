import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:sxdata/estruturado/armazenamento.dart';
import 'package:sxdata/estruturado/armazenamento_io.dart';
import 'package:sxdata/estruturado/controle_entrevista.dart';
import 'package:sxdata/estruturado/envio.dart';
import 'package:sxdata/estruturado/estruturado_provider.dart';
import 'package:sxdata/estruturado/modelos.dart';
import 'package:sxdata/estruturado/repositorio.dart';
import 'package:sxdata/estruturado/telas/tela_entrevista.dart';
import 'package:sxdata/providers/form_provider.dart';

/// Parte A: rascunho persistente, fila de envio com prova de gravação e
/// telas (lista de moradores, finalização). Parte B: entrevistados.

Map<String, dynamic> _mini() => {
      'schema': 1,
      'titulo': 'Mini domiciliar',
      'etapas': [
        {
          'tipo': 'perguntas', 'nivel': 'domicilio', 'titulo': 'Identificação',
          'perguntas': [
            {'codigo': 'q1', 'numero': '1', 'texto': 'Nome do respondente', 'tipo': 'texto'},
            {'codigo': 'q2', 'numero': '2', 'texto': 'Quantas pessoas moram aqui?', 'tipo': 'inteiro'},
            {'codigo': 'q3', 'numero': '3', 'texto': 'Tem horta?', 'tipo': 'unica', 'opcoes': [
              {'valor': 'sim', 'texto': 'Sim'}, {'valor': 'nao', 'texto': 'Não'}
            ]},
            {'codigo': 'q5', 'numero': '5', 'texto': 'O que planta?', 'tipo': 'texto', 'exibir_se': '(q3 == "sim")'},
            {'codigo': 'q6', 'numero': '6', 'texto': 'Fachada', 'tipo': 'foto', 'obrigatoria': false, 'destino': 'foto'},
          ]
        },
        {
          'tipo': 'moradores', 'numero': '4', 'texto': 'Quem mora no domicílio?', 'rotulo': 'Morador',
          'respondente': 'q1', 'declarado': 'q2', 'regras': []
        },
        {
          'tipo': 'perguntas', 'nivel': 'morador', 'titulo': 'Sobre cada morador',
          'perguntas': [
            {'codigo': 'q7', 'numero': '7', 'texto': 'Gênero de [NOME]', 'tipo': 'unica', 'opcoes': [
              {'valor': 'mulher', 'texto': 'Mulher'}, {'valor': 'homem', 'texto': 'Homem'}
            ]},
            {'codigo': 'q8', 'numero': '8', 'texto': 'Renda de [NOME]', 'tipo': 'moeda', 'nsnr': true},
          ]
        },
        {
          'tipo': 'perguntas', 'nivel': 'domicilio', 'titulo': 'Renda',
          'perguntas': [
            {'codigo': 'q9', 'numero': '9', 'texto': 'Renda total', 'tipo': 'calculado', 'formato': 'moeda', 'formula': 'soma_moradores(q8)'},
          ]
        },
      ]
    };

FormularioEstruturado _form([int versao = 1]) =>
    FormularioEstruturado(id: 50, titulo: 'Mini domiciliar', versao: versao, projectId: 3, definicao: _mini());

Entrevista _completa() {
  final e = Entrevista(questionnaireId: 50, versao: 1, titulo: 'Mini domiciliar', userId: 7);
  e.respostas.addAll({
    'q1': {'valor': 'Ana Souza'},
    'q2': {'valor': 2},
    'q3': {'valor': 'nao'},
    'q5': {'valor': 'milho'}, // oculta (q3 = não): fica no rascunho, não vai
    'q6': {'valor': 'estr_1_fachada.jpg'},
  });
  e.moradores.addAll([
    Morador(ordem: 1, nome: 'Ana Souza', respostas: {'q7': {'valor': 'mulher'}, 'q8': {'valor': 1200}}, concluidas: {2}),
    Morador(ordem: 2, nome: 'Bruno Souza', respostas: {'q7': {'valor': 'homem'}, 'q8': {'nsnr': true}}, concluidas: {2}),
  ]);
  e.status = Entrevista.pendente;
  e.finalizadaEm = DateTime(2026, 11, 26, 10, 30);
  return e;
}

Map<String, dynamic> _ok(int moradores, {bool duplicada = false, List<String> faltando = const []}) => {
      'success': true, 'id': 812, 'duplicated': duplicada,
      'partes': {'respostas': 6, 'moradores': moradores, 'repeticoes': 0, 'calculados': 1},
      'missing_media': faltando, 'message': 'Entrevista gravada.'
    };

void main() {
  group('Rascunho persistente', () {
    test('sobrevive a fechar e reabrir o app (memória)', () async {
      final dados = <String, String>{};
      final prov = EstruturadoProvider(RepositorioEstruturado(ArmazenamentoMemoria(dados)));
      final e = await prov.iniciar(_form(), 7);
      e.respostas['q1'] = {'valor': 'Ana'};
      e.moradores.add(Morador(ordem: 1, nome: 'Ana'));
      prov.salvarDepois(e);
      await Future<void>.delayed(const Duration(milliseconds: 600));
      prov.dispose();

      // "Reabre": nada da sessão anterior, só o que foi gravado
      final reaberto = RepositorioEstruturado(ArmazenamentoMemoria(Map.of(dados)));
      final lista = await reaberto.entrevistas();
      expect(lista, hasLength(1));
      expect(lista.first.clientId, e.clientId, reason: 'client_id estável');
      expect(lista.first.respostas['q1'], {'valor': 'Ana'});
      expect(lista.first.moradores.single.clientId, e.moradores.single.clientId);
      expect(lista.first.status, Entrevista.rascunho);
    });

    test('arquivos no aparelho: gravação atômica e leitura por outra instância', () async {
      final dir = await Directory.systemTemp.createTemp('estr_');
      try {
        final a = ArmazenamentoArquivos(dir);
        final e = _completa();
        await RepositorioEstruturado(a).salvar(e);
        final outra = RepositorioEstruturado(ArmazenamentoArquivos(dir));
        final lida = await outra.entrevista(e.clientId);
        expect(jsonEncode(lida!.toJson()), jsonEncode(e.toJson()));
        expect(dir.listSync().where((f) => f.path.endsWith('.tmp')), isEmpty);
        await outra.excluir(e.clientId);
        expect(await outra.entrevistas(), isEmpty);
      } finally {
        await dir.delete(recursive: true);
      }
    });

    test('rascunho iniciado na versão 1 continua na 1 quando chega a 2', () async {
      final repo = RepositorioEstruturado(ArmazenamentoMemoria());
      await repo.salvarFormularios([_form(1)]);
      final e = Entrevista(questionnaireId: 50, versao: 1, titulo: 'x', userId: 7);
      await repo.salvar(e);
      await repo.salvarFormularios([_form(2)]);
      expect((await repo.formularios()).single.versao, 2);
      expect(await repo.definicao(50, 1), isNotNull, reason: 'versão com rascunho fica no cache');
      await repo.excluir(e.clientId);
      await repo.salvarFormularios([_form(2)]);
      expect(await repo.definicao(50, 1), isNull, reason: 'sem rascunho, a versão antiga sai');
    });
  });

  group('Corpo do envio', () {
    test('só as visíveis, moradores com client_id e calculados do app', () {
      final corpo = Envio.montarCorpo(_form(), _completa());
      final codigos = [for (final r in corpo['respostas'] as List) r['codigo']];
      expect(codigos, containsAll(['q1', 'q2', 'q3', 'q6']));
      expect(codigos, isNot(contains('q5')), reason: 'pergunta oculta não vai');
      expect(corpo['photo_path'], 'estr_1_fachada.jpg');
      final m = corpo['moradores'] as List;
      expect(m, hasLength(2));
      expect(m[1]['respostas'], [{'codigo': 'q7', 'valor': 'homem'}, {'codigo': 'q8', 'nsnr': true}]);
      expect(m[0]['status'], 'concluido');
      expect(corpo['calculados']['domicilio']['q9'], {'valor': 1200.0, 'incompleto': true});
      expect(corpo['started_at'], matches(RegExp(r'^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}[+-]\d{2}:\d{2}$')));
      expect(Envio.midias(_form(), _completa()), {'estr_1_fachada.jpg'});
    });
  });

  group('Fila de envio (prova de gravação)', () {
    late ArmazenamentoMemoria mem;
    late RepositorioEstruturado repo;
    late Entrevista e;
    final recolocadas = <String>[];

    setUp(() async {
      mem = ArmazenamentoMemoria();
      repo = RepositorioEstruturado(mem);
      await repo.salvarFormularios([_form()]);
      e = _completa();
      await repo.salvar(e);
      recolocadas.clear();
    });

    SincronizadorEstruturado sync(Future<RespostaHttp> Function(Map<String, dynamic>) enviar) =>
        SincronizadorEstruturado(repo: repo, enviar: enviar, recolocarMidia: (n) async {
          recolocadas.add(n);
          return true;
        });

    test('sucesso libera com id e partes.moradores conferidos', () async {
      Map<String, dynamic>? enviado;
      final r = await sync((c) async {
        enviado = c;
        return RespostaHttp(200, _ok(2));
      }).sincronizar();
      final x = await repo.entrevista(e.clientId);
      expect(r.enviadas, 1);
      expect(x!.status, Entrevista.enviada);
      expect(x.serverId, 812);
      expect(enviado!['client_id'], e.clientId);
    });

    test('duplicado também é sucesso', () async {
      await sync((c) async => RespostaHttp(200, _ok(2, duplicada: true))).sincronizar();
      expect((await repo.entrevista(e.clientId))!.status, Entrevista.enviada);
    });

    test('missing_media recoloca a mídia e mantém pendente', () async {
      await sync((c) async => RespostaHttp(200, _ok(2, faltando: ['estr_1_fachada.jpg']))).sincronizar();
      final x = await repo.entrevista(e.clientId);
      expect(x!.status, Entrevista.pendente);
      expect(recolocadas, ['estr_1_fachada.jpg']);
    });

    test('falha de rede fica pendente e conta a tentativa', () async {
      await sync((c) async => throw const SocketException('sem rede')).sincronizar();
      final x = await repo.entrevista(e.clientId);
      expect(x!.status, Entrevista.pendente);
      expect(x.tentativas, 1);
      expect(x.ultimoErro, contains('Sem conexão'));
    });

    test('partes.moradores divergente não libera', () async {
      await sync((c) async => RespostaHttp(200, _ok(1))).sincronizar();
      final x = await repo.entrevista(e.clientId);
      expect(x!.status, Entrevista.pendente);
      expect(x.ultimoErro, contains('1 de 2'));
    });

    test('sem id não libera; 422 vira erro e continua no aparelho; 413 fica pendente', () async {
      await sync((c) async => const RespostaHttp(200, {'success': true})).sincronizar();
      expect((await repo.entrevista(e.clientId))!.status, Entrevista.pendente);
      await sync((c) async => const RespostaHttp(413, {'success': false, 'limit_exceeded': true})).sincronizar();
      expect((await repo.entrevista(e.clientId))!.status, Entrevista.pendente);
      await sync((c) async => const RespostaHttp(422, {'success': false, 'message': 'sem versão'})).sincronizar();
      final x = await repo.entrevista(e.clientId);
      expect(x!.status, Entrevista.erro);
      expect(x.respostas, isNotEmpty);
    });

    test('foto ainda na fila segura a entrevista', () async {
      var chamou = false;
      await sync((c) async {
        chamou = true;
        return RespostaHttp(200, _ok(2));
      }).sincronizar(midiasPendentes: {'estr_1_fachada.jpg'});
      expect(chamou, isFalse);
      expect((await repo.entrevista(e.clientId))!.status, Entrevista.pendente);
    });

    test('edição depois de enviada reenvia com edited_at', () async {
      await sync((c) async => RespostaHttp(200, _ok(2))).sincronizar();
      final x = (await repo.entrevista(e.clientId))!;
      final c = ControleEntrevista(_form(), x, aoMudar: (_) {});
      c.responder('q1', {'valor': 'Ana S. Souza'});
      expect(c.finalizar(), isTrue);
      await repo.salvar(x);
      Map<String, dynamic>? corpo;
      await sync((b) async {
        corpo = b;
        return RespostaHttp(200, _ok(2));
      }).sincronizar();
      expect(corpo!['edited_at'], isNotNull);
      expect(corpo!['client_id'], e.clientId);
    });
  });

  group('Entrevistados (download incremental)', () {
    test('novo, alterado e removido', () {
      var d = RepositorioEstruturado.mesclarEntrevistados({'itens': []}, [
        {'id': 1, 'nome': 'Zé', 'ativo': true},
        {'id': 2, 'nome': 'Ana', 'ativo': true},
      ], '2026-11-26 08:00:00');
      expect([for (final x in d['itens']) x['nome']], ['Ana', 'Zé']);
      d = RepositorioEstruturado.mesclarEntrevistados(d, [
        {'id': 1, 'nome': 'José', 'ativo': true},
        {'id': 2, 'nome': 'Ana', 'ativo': false},
        {'id': 3, 'nome': 'Bia', 'ativo': true},
      ], '2026-11-27 08:00:00');
      expect([for (final x in d['itens']) x['nome']], ['Bia', 'José']);
      expect(d['servidor_em'], '2026-11-27 08:00:00');
    });
  });

  group('Telas', () {
    Future<void> abrir(WidgetTester tester, Entrevista e) async {
      final prov = EstruturadoProvider(RepositorioEstruturado(ArmazenamentoMemoria()));
      await tester.pumpWidget(MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: prov),
          ChangeNotifierProvider(create: (_) => FormProvider()),
        ],
        child: MaterialApp(home: TelaEntrevista(formulario: _form(), entrevista: e, recursosDoAparelho: false)),
      ));
      await tester.pump();
    }

    testWidgets('lista de moradores com status', (tester) async {
      final e = _completa()..status = Entrevista.rascunho;
      e.moradores[1].concluidas.clear();
      e.moradores.add(Morador(ordem: 3, nome: 'Caio Souza'));
      e.moradores[1].iniciadas.add(2);
      e.etapaAtual = 2;
      await abrir(tester, e);
      expect(find.text('Ana Souza'), findsOneWidget);
      expect(find.text('Concluído'), findsOneWidget);
      expect(find.text('Em andamento'), findsOneWidget);
      expect(find.text('Não iniciado'), findsOneWidget);

      // Tocar no morador abre as questões dele com [NOME] trocado
      await tester.tap(find.text('Caio Souza'));
      await tester.pump();
      expect(find.text('7. Gênero de Caio Souza'), findsOneWidget);
      await tester.pump(const Duration(seconds: 1));
    });

    testWidgets('finalizar bloqueado com pendência e liberado sem ela', (tester) async {
      final e = _completa()..status = Entrevista.rascunho;
      e.moradores[1].concluidas.clear();
      e.moradores[1].respostas.remove('q7');
      await abrir(tester, e);
      await tester.tap(find.byIcon(Icons.checklist));
      await tester.pump();
      ButtonStyleButton botao() => tester.widget<ButtonStyleButton>(find.ancestor(
          of: find.text('Finalizar'), matching: find.byWidgetPredicate((w) => w is ButtonStyleButton)));
      expect(botao().onPressed, isNull);
      expect(find.textContaining('Bruno Souza: Questão 7 é obrigatória.'), findsOneWidget);

      // Resolve: responde e conclui o morador
      e.moradores[1].respostas['q7'] = {'valor': 'homem'};
      e.moradores[1].concluidas.add(2);
      await tester.tap(find.text('Voltar'));
      await tester.pump();
      await tester.tap(find.byIcon(Icons.checklist));
      await tester.pump();
      // O controle reavalia ao abrir o resumo
      expect(botao().onPressed, isNotNull);
      expect(find.text('Tudo preenchido. A entrevista pode ser finalizada.'), findsOneWidget);
      await tester.pump(const Duration(seconds: 1));
    });
  });
}
