import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sxdata/estruturado/expressao.dart';
import 'package:sxdata/estruturado/motor.dart';

/// Fixture compartilhada com o painel (tests/fixtures/expressoes.json) e os
/// cenários de tests/sxdata/Estrutura_motor_test.php e
/// Estrutura_conjuntos_test.php, com as definições publicadas da JMC.
Map<String, dynamic> _json(String nome) =>
    jsonDecode(File('test/fixtures/$nome').readAsStringSync()) as Map<String, dynamic>;

dynamic _valor(dynamic v) => (v is Map && v['nsnr'] == true) ? nsnr : v;

Resolvedor _resolvedor(Map valores) => (nome, ev) => _valor(valores[nome]);

Map<String, dynamic> r(dynamic v) => {'valor': v};
const Map<String, dynamic> ns = {'nsnr': true};

Map<String, dynamic> morador(String cid, int ordem, String nome, Map<String, Map<String, dynamic>> respostas) =>
    {'client_id': cid, 'ordem': ordem, 'nome': nome, 'respostas': respostas};

void main() {
  group('Fixture compartilhada (expressoes.json)', () {
    final fx = _json('expressoes.json');
    for (final c in (fx['casos'] as List).cast<Map>()) {
      test(c['expr'], () {
        final valores = (c['valores'] as Map?) ?? const {};
        final moradores = (c['moradores'] as List?)?.cast<Map>() ?? const [];
        final ev = Expressao(
          _resolvedor(valores),
          (grupo) => [for (final m in moradores) _resolvedor(m)],
        );
        final res = ev.avaliar(c['expr'] as String);
        final esperado = c['esperado'];
        if (esperado is num) {
          expect(res.valor, isA<num>());
          expect((res.valor as num).toDouble(), closeTo(esperado.toDouble(), 1e-9));
        } else {
          expect(res.valor, esperado);
        }
        if (c.containsKey('incompleto')) expect(res.incompleto, c['incompleto']);
      });
    }
    for (final inv in (fx['invalidas'] as List).cast<String>()) {
      test('inválida: "$inv"', () {
        expect(() => Expressao.compilar(inv), throwsA(isA<ExpressaoInvalida>()));
      });
    }
  });

  group('Formulário Geral da JMC', () {
    final def = _json('def_20.json');

    Avaliacao cenarioRenda(bool nsnrAposentadoria) {
      Map<String, dynamic> m(String cid, int ordem, String nome, String posicao, String nasc,
          Map<String, Map<String, dynamic>> extra) {
        return morador(cid, ordem, nome, {
          'q18': r('mulher'), 'q19': r(posicao), 'q21': r(nasc),
          'q48': r('nao'), 'q60': r('nao'), 'q63': r('nao'), 'q65': r('nao'),
          ...extra,
        });
      }

      final moradores = [
        m('m1', 1, 'Ana', 'chefe', '1980-03-10', {
          'q48': r('sim_trabalhou'),
          'q49': r('militar_ou_servidor_a_publico_a_estatutario_a'),
          'q53': r(2000), 'q54': r('sim'), 'q55': r(500),
        }),
        m('m2', 2, 'Bia', 'conjuge_companheiro_a', '1950-01-01', {
          'q63': r('sim'), 'q64': nsnrAposentadoria ? ns : r(1500),
        }),
        m('m3', 3, 'Caio', 'pensionista', '1990-07-07', {
          'q48': r('sim_trabalhou'),
          'q49': r('conta_propria_trabalha_no_proprio_negocio_sem_empregados'),
          'q53': r(3000),
        }),
      ];
      final dom = {
        'q5': r('2026-11-25'), 'q15': r(3), 'q102': r(100), 'q103': r(0), 'q104': r(0), 'q106': r(''),
      };
      return EstruturaMotor(def).avaliar(dom, moradores: moradores);
    }

    test('renda total e per capita excluem o pensionista', () {
      final res = cenarioRenda(false);
      expect(res.calculadosDomicilio['q109']!.valor, 4100.0);
      expect(res.calculadosDomicilio['q109']!.incompleto, isFalse);
      expect(res.calculadosDomicilio['q110']!.valor, 2050.0);
    });

    test('NS/NR deixa a renda incompleta, sem virar zero silencioso', () {
      final res = cenarioRenda(true);
      expect(res.calculadosDomicilio['q109']!.incompleto, isTrue);
      expect(res.calculadosDomicilio['q110']!.incompleto, isTrue, reason: 'a per capita herda');
      expect(res.calculadosDomicilio['q109']!.valor, 2600.0);
    });

    test('CPF só para chefe e cônjuge; visibilidade por morador', () {
      final v = cenarioRenda(false).visiveisMoradores;
      expect(v['m1']!['q20'], isTrue);
      expect(v['m2']!['q20'], isTrue);
      expect(v['m3']!['q20'], isFalse);
      expect(v['m2']!['q53'], isFalse);
      expect(v['m1']!['q55'], isTrue);
      expect(v['m1']!['q25'], isTrue);
    });

    test('idade menor que 5 esconde a 25', () {
      final res = EstruturaMotor(def).avaliar({'q5': r('2026-11-25')}, moradores: [
        morador('c', 1, 'Davi', {'q19': r('chefe'), 'q21': r('2022-01-01'), 'q48': r('sim_trabalhou')}),
      ]);
      expect(res.visiveisMoradores['c']!['q25'], isFalse);
      expect(res.calculadosMoradores['c']!['idade']!.valor, 4);
      expect(res.alertas.map((a) => a.mensagem),
          contains('Morador com menos de 14 anos: confira a resposta da questão 48.'));
    });

    test('regras da lista de moradores', () {
      final m = EstruturaMotor(def);
      final semChefe = m.avaliar({'q15': r(2)}, moradores: [
        morador('a', 1, 'A', {'q19': r('filho_a')}),
      ]);
      expect(semChefe.erros.map((e) => e.mensagem),
          contains('Um dos moradores deve ser identificado como Chefe (questão 19).'));
      expect(semChefe.alertas.map((e) => e.mensagem),
          contains('Foram informadas 2 pessoas na questão 15, mas a lista tem 1 morador(es).'));
      final dois = m.avaliar({}, moradores: [
        morador('a', 1, 'A', {'q19': r('chefe')}),
        morador('b', 2, 'B', {'q19': r('chefe')}),
      ]);
      expect(dois.erros.map((e) => e.mensagem),
          contains('Mais de um morador foi identificado como Chefe (questão 19).'));
      expect(m.avaliar({}).erros.map((e) => e.mensagem), contains('Cadastre ao menos um morador.'));
    });

    test('144 mostra só o que foi marcado na 143', () {
      final res = EstruturaMotor(def).avaliar({
        'q143': r(['cisterna', 'rio_corrego']),
        'q144': r('rede_de_abastecimento_embasa'),
        'q33': r(['nenhum', 'artesanato']),
      });
      expect(res.opcoesDomicilio['q144']!.map((o) => o['valor']).toList(), ['cisterna', 'rio_corrego', 'ns_nr']);
      expect(res.erros.where((e) => e.codigo == 'q144').map((e) => e.mensagem).toList(),
          ['Questão 144: opção inválida.']);
    });

    test('complemento obrigatório e obrigatoriedade', () {
      final res = EstruturaMotor(def).avaliar({
        'q133': r('sim'),
        'q134': {'valor': 'sim', 'complementos': {'sim': '2'}},
      });
      final por = <String, List<String>>{};
      for (final e in res.erros) {
        if (e.codigo != null) por.putIfAbsent(e.codigo!, () => []).add(e.mensagem);
      }
      expect(por['q133'], ['Questão 133: preencha "Quantas" da opção "Sim. Quantas:".']);
      expect(por.containsKey('q134'), isFalse);
      expect(por['q1'], ['Questão 1 é obrigatória.']);
      expect(por.containsKey('q100'), isFalse);
      expect(por.containsKey('q101'), isFalse);
    });

    test('alerta de pequeno negócio e duração calculada', () {
      final m = EstruturaMotor(def);
      final res = m.avaliar({'q123': r('sim_de_algum_morador_do_domicilio')});
      expect(res.visiveisDomicilio['q124'], isTrue);
      expect(res.alertas.first.mensagem, startsWith('Imóvel com negócio'));
      final d = m.avaliar({'q6': r('08:50'), 'q194': r('10:05')});
      expect(d.calculadosDomicilio['q195']!.valor, 75);
      expect(d.calculadosDomicilio['q195']!.incompleto, isFalse);
    });
  });

  group('Pequenos Negócios da JMC', () {
    final def = _json('def_21.json');
    const loc = 'negocio_localizado_com_pessoa_disponivel_para_a_entrevista';

    test('pulo da 6 para a 121', () {
      final res = EstruturaMotor(def).avaliar({'q6': r('negocio_fechado_ou_parado')});
      final v = res.visiveisDomicilio;
      expect(v['q6'], isTrue);
      expect(v['q7'], isFalse);
      expect(v['q120'], isFalse);
      expect(v['q121'], isTrue);
      expect(v['q136'], isTrue);
      expect(v['q137'], isFalse);
      expect(res.alertas.map((a) => a.mensagem),
          contains('A visita não resultou em entrevista (questões 6 ou 8): marque "Não realizada".'));
    });

    test('recusa pula e aceite segue', () {
      final m = EstruturaMotor(def);
      final recusa = m.avaliar({'q6': r(loc), 'q8': r('nao')});
      expect(recusa.visiveisDomicilio['q9'], isFalse);
      expect(recusa.visiveisDomicilio['q121'], isTrue);
      final aceite = m.avaliar({'q6': r(loc), 'q8': r('sim'), 'q9': r('sim')});
      expect(aceite.visiveisDomicilio['q9'], isTrue);
      expect(aceite.visiveisDomicilio['q137'], isTrue);
    });

    test('NS/NR abre a pergunta de faixa', () {
      final m = EstruturaMotor(def);
      final ok = {'q6': r(loc), 'q8': r('sim')};
      var res = m.avaliar({...ok, 'q82': ns, 'q68': r(1500)});
      expect(res.visiveisDomicilio['q83'], isTrue);
      expect(res.visiveisDomicilio['q69'], isTrue);
      res = m.avaliar({...ok, 'q82': r(800), 'q68': ns});
      expect(res.visiveisDomicilio['q83'], isFalse);
      expect(res.visiveisDomicilio['q69'], isFalse);
    });
  });

  group('Conjuntos, temas, entrevistados e repetições (Parte B)', () {
    Map<String, dynamic> p(String codigo, String tipo, {Map<String, dynamic> extra = const {}}) =>
        {'codigo': codigo, 'numero': codigo.substring(1), 'texto': codigo, 'tipo': tipo, ...extra};

    test('grupo repetido por quantidade e soma com NS/NR', () {
      final def = {
        'etapas': [
          {'tipo': 'perguntas', 'nivel': 'domicilio', 'titulo': 'A', 'perguntas': [p('q1', 'inteiro')]},
          {
            'tipo': 'perguntas', 'nivel': 'grupo', 'grupo': 'negocios', 'titulo': 'Negócios',
            'repetir': {'por': 'q1', 'max': 5, 'rotulo': 'Negócio {n}'},
            'perguntas': [p('q2', 'texto'), p('q3', 'moeda', extra: {'nsnr': true})],
          },
          {
            'tipo': 'perguntas', 'nivel': 'domicilio', 'titulo': 'B',
            'perguntas': [p('q4', 'calculado', extra: {'formato': 'moeda', 'formula': 'soma_grupo("negocios", q3)'})],
          },
        ]
      };
      final m = EstruturaMotor(def);
      final res = m.avaliar({'q1': r(3)}, grupos: {
        'negocios': [
          {'client_id': 'a', 'indice': 1, 'respostas': {'q2': r('Bar'), 'q3': r(1000)}},
          {'client_id': 'b', 'indice': 2, 'respostas': {'q2': r('Salão'), 'q3': ns}},
        ]
      });
      expect(res.calculadosDomicilio['q4']!.valor, 1000.0);
      expect(res.calculadosDomicilio['q4']!.incompleto, isTrue);
      expect(res.visiveisGrupos['negocios']!['a']!['q2'], isTrue);
      expect(res.erros.map((e) => e.mensagem), contains('"Negócios": a questão 1 informa 3, mas há 2 preenchido(s).'));
      expect(EstruturaMotor.rotuloInstancia(def['etapas']![1], 2), 'Negócio 2');
      final muitos = m.avaliar({}, grupos: {
        'negocios': [for (var i = 1; i <= 6; i++) {'client_id': 'g$i', 'indice': i, 'respostas': {'q2': r('x'), 'q3': r(1)}}]
      });
      expect(muitos.erros.map((e) => e.mensagem), contains('"Negócios": no máximo 5.'));
    });

    test('etapa aberta e fechada por resposta', () {
      final def = {
        'etapas': [
          {'tipo': 'perguntas', 'nivel': 'domicilio', 'titulo': 'A', 'perguntas': [
            p('q1', 'unica', extra: {'opcoes': [{'valor': 'sim', 'texto': 'Sim'}, {'valor': 'nao', 'texto': 'Não'}]})
          ]},
          {'tipo': 'perguntas', 'nivel': 'domicilio', 'titulo': 'Atividade', 'se': '(q1 == "sim")',
            'perguntas': [p('q2', 'texto'), p('q3', 'moeda')]},
        ]
      };
      final m = EstruturaMotor(def);
      final nao = m.avaliar({'q1': r('nao')});
      expect(nao.visiveisDomicilio['q2'], isFalse);
      expect(nao.visiveisDomicilio['q3'], isFalse);
      expect(nao.erros, isEmpty);
      expect(m.avaliar({'q1': r('sim')}).visiveisDomicilio['q3'], isTrue);
    });

    test('etapa aberta por tema', () {
      final def = {
        'temas': ['Reassentamento', 'Saúde'],
        'etapas': [
          {'tipo': 'perguntas', 'nivel': 'domicilio', 'titulo': 'Geral', 'perguntas': [
            p('temas', 'multipla', extra: {'opcoes': [{'valor': 'reassentamento', 'texto': 'Reassentamento'}, {'valor': 'saude', 'texto': 'Saúde'}]}),
            p('q1', 'texto'),
          ]},
          {'tipo': 'perguntas', 'nivel': 'domicilio', 'titulo': 'Moradia', 'se': '(temas contem "reassentamento")', 'perguntas': [p('q2', 'texto')]},
          {'tipo': 'perguntas', 'nivel': 'domicilio', 'titulo': 'Saúde', 'se': '(temas contem "saude")', 'perguntas': [p('q3', 'texto')]},
        ]
      };
      final res = EstruturaMotor(def).avaliar({'temas': r(['saude'])});
      expect(res.visiveisDomicilio['q2'], isFalse);
      expect(res.visiveisDomicilio['q3'], isTrue);
    });

    test('etapa aberta por categoria e código do entrevistado', () {
      final def = {
        'entrevistado': {'modo': 'opcional'},
        'etapas': [
          {'tipo': 'perguntas', 'nivel': 'domicilio', 'titulo': 'Geral', 'perguntas': [p('q1', 'texto', extra: {'preencher': 'ent_nome'})]},
          {'tipo': 'perguntas', 'nivel': 'domicilio', 'titulo': 'Comércio', 'se': '(ent_categoria == "comerciante")', 'perguntas': [p('q2', 'texto')]},
          {'tipo': 'perguntas', 'nivel': 'domicilio', 'titulo': 'Liderança', 'se': '(ent_codigo em ["L01", "L02"])', 'perguntas': [
            p('q3', 'texto'), p('q4', 'mensagem', extra: {'exibir_se': '(ent_localidade == "Itapicuru")'}),
          ]},
        ]
      };
      final m = EstruturaMotor(def);
      var res = m.avaliar({}, contexto: {'entrevistado': {'codigo': 'L02', 'nome': 'Zé', 'categoria': 'comerciante', 'localidade': 'Itapicuru'}});
      expect(res.visiveisDomicilio['q2'], isTrue);
      expect(res.visiveisDomicilio['q3'], isTrue);
      expect(res.visiveisDomicilio['q4'], isTrue);
      res = m.avaliar({}, contexto: {'entrevistado': {'codigo': 'X9', 'categoria': 'chefe_de_familia'}});
      expect(res.visiveisDomicilio['q2'], isFalse);
      expect(res.visiveisDomicilio['q3'], isFalse);
      expect(m.avaliar({}).visiveisDomicilio['q2'], isFalse);
    });
  });

  test('CPF com dígito verificador', () {
    expect(EstruturaMotor.cpfValido('529.982.247-25'), isTrue);
    expect(EstruturaMotor.cpfValido('111.111.111-11'), isFalse);
    expect(EstruturaMotor.cpfValido('529.982.247-24'), isFalse);
  });
}
