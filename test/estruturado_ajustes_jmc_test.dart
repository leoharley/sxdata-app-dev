import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sxdata/estruturado/controle_entrevista.dart';
import 'package:sxdata/estruturado/modelos.dart';
import 'package:sxdata/estruturado/motor.dart';

/// Ajustes de 27/11/2026 no Formulário Geral da JMC (versão 2), com os mesmos
/// cenários de tests/sxdata/Estrutura_motor_test.php no painel:
/// recusa na abertura, 50 em múltipla escolha e até 5 fatores na 182.
Map<String, dynamic> _json(String nome) =>
    jsonDecode(File('test/fixtures/$nome').readAsStringSync()) as Map<String, dynamic>;

Map<String, dynamic> r(dynamic v) => {'valor': v};

void main() {
  final def = _json('def_20_v2.json');
  final m = EstruturaMotor(def);
  final abordagem = {'q1': r('itapicuru'), 'q2': r('2026-11-28'), 'q3': r('09:00'), 'q4': r('IMV-01')};
  const aceita = 'morador_a_disponivel_para_a_entrevista';

  test('recusa na abertura fecha o resto e permite finalizar', () {
    final rec = m.avaliar({...abordagem, 'q5': r('recusa')});
    expect([for (final e in rec.visiveisDomicilio.entries) if (e.value) e.key], ['q1', 'q2', 'q3', 'q4', 'q5']);
    expect(rec.erros, isEmpty);
    final ok = m.avaliar({...abordagem, 'q5': r(aceita)});
    expect(ok.visiveisDomicilio['q6'], isTrue);
    expect(ok.erros.map((e) => e.mensagem), contains('Cadastre ao menos um morador.'));
  });

  test('50 em múltipla escolha: CNPJ e rendimento', () {
    const aux = 'trabalhador_a_familiar_auxiliar_ajuda_membro_do_domicilio_se';
    const cp = 'conta_propria_trabalha_no_proprio_negocio_sem_empregados';
    List<dynamic> vis(List<String> q50) {
      final a = m.avaliar({'q2': r('2026-11-28')}, moradores: [
        {'client_id': 'a', 'ordem': 1, 'nome': 'A', 'respostas': {'q20': r('chefe'), 'q49': r('sim_trabalhou'), 'q50': r(q50)}}
      ]);
      final v = a.visiveisMoradores['a']!;
      return [v['q51'], v['q54'], [for (final e in a.erros) if (e.codigo == 'q50') e.mensagem]];
    }

    expect(vis([aux]), [false, false, []]);
    expect(vis([aux, cp]), [true, true, []]);
    expect(vis(['empregado_a_do_setor_privado_sem_carteira_de_trabalho_assina', cp]), [true, true, []]);
    expect(vis(['ns_nr', cp])[2], ['Questão 50: "NS/NR" não pode ser marcada junto com outras opções.']);
  });

  test('bloco de perspectivas futuras e até 5 fatores', () {
    Map<String, bool> d(Map<String, Map<String, dynamic>> x) => m.avaliar({'q5': r(aceita), ...x}).visiveisDomicilio;
    expect(d({'q179': r('nunca_pensei_sobre_isso')})['q180'], isFalse);
    expect(d({'q179': r('na_nao_reside_na_comunidade')})['q180'], isFalse);
    expect(d({'q179': r('tenho_algumas_preocupacoes_com_essa_proximidade')})['q180'], isTrue);
    final sim = d({'q181': r('sim_e_ja_consideramos_outros_locais'), 'q184': r('sim')});
    expect([sim['q182'], sim['q183'], sim['q184'], sim['q185']], [true, true, true, true]);
    final fica = d({'q181': r('nao_preferimos_permanecer_onde_vivemos_atualmente')});
    expect([fica['q182'], fica['q183'], fica['q184']], [false, false, false]);

    final ops = [for (final o in m.pergunta('q182')!['opcoes'] as List) o['valor'].toString()];
    List<String> erros(List<String> marcadas) => [
          for (final e in m.avaliar({'q5': r(aceita), 'q181': r('sim_e_ja_consideramos_outros_locais'), 'q182': r(marcadas)}).erros)
            if (e.codigo == 'q182') e.mensagem
        ];
    expect(erros(ops.sublist(0, 5)), isEmpty);
    expect(erros(ops.sublist(0, 6)), ['Questão 182: marque no máximo 5 opções.']);
  });

  test('navegação: com recusa, a lista e as questões por morador ficam fechadas', () {
    final f = FormularioEstruturado(id: 20, titulo: 'JMC', versao: 2, definicao: def);
    final e = Entrevista(questionnaireId: 20, versao: 2, titulo: 'JMC', userId: 1);
    final c = ControleEntrevista(f, e, aoMudar: (_) {});
    final tipos = [for (var i = 0; i < c.etapas.length; i++) c.tipoEtapa(i)];
    expect(tipos, ['domicilio', 'domicilio', 'moradores', 'morador', 'domicilio']);
    expect([for (var i = 0; i < tipos.length; i++) c.etapaAberta(i)], [true, true, true, true, true]);
    abordagem.forEach(c.responder);
    c.responder('q5', r('recusa'));
    expect([for (var i = 0; i < tipos.length; i++) c.etapaAberta(i)], [true, false, false, false, false]);
    expect(c.pendencias(), isEmpty);
    expect(c.podeFinalizar, isTrue);
  });
}
