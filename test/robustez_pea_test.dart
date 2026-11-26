import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sxdata/models/question.dart';
import 'package:sxdata/models/question_option.dart';
import 'package:sxdata/models/questionnaire.dart';
import 'package:sxdata/pea/pea_avaliacao.dart';
import 'package:sxdata/providers/form_provider.dart';
import 'package:sxdata/services/relatorio_erros.dart';
import 'package:sxdata/services/situacao_aparelho.dart';

/// Parte C (robustez) e Parte D (PEA Gerdau no modo assistido).
void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    Aparelho.reiniciarParaTeste();
    SituacaoAparelho.reiniciarParaTeste();
    RelatorioErros.reiniciarParaTeste();
    SituacaoAparelho.enviador = null;
    RelatorioErros.enviador = null;
  });

  group('Confirmação por parte (forms/submit)', () {
    final enviado = {
      'responses': [
        {'question_id': 1, 'response_text': 'a'},
        {'question_id': 2, 'response_text': 'b'},
        {'question_id': 3, 'selected_options': ['x']},
        {'sem_question_id': true},
      ]
    };

    test('partes.respostas divergente mantém pendente', () {
      final msg = FormProvider.conferirPartes({
        'success': true, 'id': 9, 'partes': {'respostas': 2, 'recebidas': 3, 'revisao': null}
      }, enviado);
      expect(msg, contains('2 de 3'));
    });

    test('partes.respostas igual libera; revisao pendente não é falha', () {
      expect(FormProvider.conferirPartes({
        'success': true, 'id': 9, 'partes': {'respostas': 3, 'revisao': 'pendente'}
      }, enviado), isNull);
    });

    test('servidor antigo (sem partes) e reenvio já gravado seguem a regra antiga', () {
      expect(FormProvider.conferirPartes({'success': true, 'id': 9}, enviado), isNull);
      expect(FormProvider.conferirPartes({
        'success': true, 'id': 9, 'duplicated': true, 'partes': {'midias_pendentes': []}
      }, enviado), isNull);
    });
  });

  group('Situação do aparelho', () {
    test('device_id estável e sem dado pessoal; corpo com as contagens', () async {
      Map<String, dynamic>? corpo;
      SituacaoAparelho.enviador = (c) async {
        corpo = c;
        return true;
      };
      expect(await SituacaoAparelho.enviar(forcar: true), isTrue);
      final id1 = corpo!['device_id'];
      expect(id1, matches(RegExp(r'^[0-9a-f-]{36}$')));
      expect(corpo!.keys, containsAll(['app_versao', 'plataforma', 'pendentes', 'pendentes_midias', 'rascunhos', 'ultimo_envio_em']));
      Aparelho.reiniciarParaTeste();
      await SituacaoAparelho.enviar(forcar: true);
      expect(corpo!['device_id'], id1, reason: 'o mesmo aparelho mantém o id');
    });

    test('no máximo a cada 15 minutos sem forçar', () async {
      var n = 0;
      SituacaoAparelho.enviador = (c) async {
        n++;
        return true;
      };
      await SituacaoAparelho.enviar(forcar: true);
      await SituacaoAparelho.enviar();
      expect(n, 1);
      await SituacaoAparelho.enviar(forcar: true);
      expect(n, 2, reason: 'após sincronizar vai sempre');
    });

    test('falha no envio nunca lança nem bloqueia', () async {
      SituacaoAparelho.enviador = (c) async => throw Exception('sem rede');
      expect(await SituacaoAparelho.enviar(forcar: true), isFalse);
    });

    test('heartbeat é enviado ao fim da sincronização', () async {
      var enviado = false;
      SituacaoAparelho.enviador = (c) async {
        enviado = true;
        return true;
      };
      RelatorioErros.enviador = (c) async => true;
      await FormProvider().syncPendingForms();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(enviado, isTrue);
    });
  });

  group('Erros do app', () {
    test('vão para a fila sem dados pessoais', () async {
      RelatorioErros.enviador = (c) async => false; // sem rede: fica guardado
      await RelatorioErros.registrar(
        Exception('Falha ao salvar "Maria da Silva" CPF 529.982.247-25 tel (75) 99876-5432 maria@x.com.br Bearer abc.def'),
        pilha: StackTrace.fromString('#0 main (file.dart:10)\n token 0123456789abcdef0123456789abcdef'),
        tela: 'teste',
      );
      await Future<void>.delayed(const Duration(milliseconds: 50));
      final fila = await RelatorioErros.pendentes();
      expect(fila, hasLength(1));
      final m = fila.single['mensagem'] as String;
      expect(m, isNot(contains('Maria')));
      expect(m, isNot(contains('529.982')));
      expect(m, isNot(contains('99876')));
      expect(m, isNot(contains('maria@')));
      expect(m, isNot(contains('abc.def')));
      expect(fila.single['pilha'], isNot(contains('0123456789abcdef')));
      expect(fila.single['device_id'], isNotNull);
    });

    test('no máximo 20 por execução e 20 guardados', () async {
      RelatorioErros.enviador = (c) async => false;
      for (var i = 0; i < 30; i++) {
        await RelatorioErros.registrar(Exception('erro $i'));
      }
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect((await RelatorioErros.pendentes()).length, 20);
    });

    test('com rede, os guardados são enviados e saem da fila', () async {
      RelatorioErros.enviador = (c) async => false;
      await RelatorioErros.registrar(Exception('um'));
      await Future<void>.delayed(const Duration(milliseconds: 50));
      final recebidos = <String>[];
      RelatorioErros.enviador = (c) async {
        recebidos.add(c['mensagem'] as String);
        return true;
      };
      await RelatorioErros.enviarPendentes();
      expect(recebidos, ['Exception: um']);
      expect(await RelatorioErros.pendentes(), isEmpty);
    });
  });

  group('PEA Gerdau: avaliação no modo assistido', () {
    QuestionOption op(int id, String v, String t) => QuestionOption(id: id, optionText: t, optionValue: v, orderIndex: id);
    final pea = Questionnaire(
      id: 27,
      title: 'PEA Gerdau — Avaliação da atividade',
      description: '',
      createdBy: 1,
      status: 'active',
      requiresConsent: true,
      requiresLocation: false,
      requiresPhoto: false,
      version: '1',
      createdAt: DateTime(2026),
      updatedAt: DateTime(2026),
      questions: [
        Question(id: 645, questionnaireId: 27, questionText: 'Você participou desta atividade como:', questionType: 'radio', isRequired: true, orderIndex: 1, options: [
          op(1, 'int_colaborador_gerdau', 'Colaborador(a) Gerdau'),
          op(2, 'ext_morador', 'Morador(a)'),
          op(3, 'esc_estudante', 'Estudante'),
          op(4, 'esc_outro', 'Outro'),
        ]),
        Question(id: 648, questionnaireId: 27, questionText: 'O tema tem relação com o seu dia a dia{apoio}?', questionType: 'radio', isRequired: true, orderIndex: 4, options: [
          op(5, 'sim', 'Sim'),
        ]),
      ],
    );

    test('reconhece pelo título', () {
      expect(PeaAvaliacao.ehPea(pea), isTrue);
    });

    test('opções só do público, {apoio} trocado e sem consentimento', () {
      final esc = PeaAvaliacao.adaptar(pea, 'esc');
      expect(esc.questions.first.options.map((o) => o.optionValue), ['esc_estudante', 'esc_outro']);
      expect(esc.questions[1].questionText, 'O tema tem relação com o seu dia a dia (na escola, em casa e na comunidade)?');
      expect(esc.requiresConsent, isFalse);
      expect(esc.questions.map((q) => q.id), [645, 648], reason: 'mesmos ids: respostas como sempre');
      final interno = PeaAvaliacao.adaptar(pea, 'int');
      expect(interno.questions.first.options.single.optionValue, 'int_colaborador_gerdau');
      expect(interno.questions[1].questionText, contains('(no seu trabalho e em casa)'));
      expect(PeaAvaliacao.adaptar(pea, 'ext').questions[1].questionText, contains('(na sua comunidade)'));
    });

    test('leitura assistida 1,3x só no externo e no escolar', () {
      expect(PeaAvaliacao.escala('int'), 1.0);
      expect(PeaAvaliacao.escala('ext'), 1.3);
      expect(PeaAvaliacao.escala('esc'), 1.3);
    });
  });
}
