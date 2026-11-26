import 'package:flutter/material.dart';

import '../models/questionnaire.dart';

/// Parte D: formulário "PEA Gerdau — Avaliação da atividade" no modo
/// assistido. É um questionário simples (fluxo de sempre); o app só:
///  - pergunta antes o público da atividade (não vai como resposta);
///  - mostra na 1ª pergunta só as opções do público (prefixos int_, ext_, esc_);
///  - troca {apoio} no texto da pergunta 4;
///  - não pede consentimento identificado (avaliação anônima);
///  - no público externo e escolar, usa fonte grande (1,3x) e botões maiores.
class PeaAvaliacao {
  PeaAvaliacao._();

  static const publicos = {
    'int': 'Interno (colaboradores)',
    'ext': 'Comunidade',
    'esc': 'Escolar',
  };

  static const _apoio = {
    'int': ' (no seu trabalho e em casa)',
    'ext': ' (na sua comunidade)',
    'esc': ' (na escola, em casa e na comunidade)',
  };

  static String _norm(String s) {
    var t = s.toLowerCase();
    const mapa = {'ã': 'a', 'á': 'a', 'ç': 'c', 'é': 'e', 'ê': 'e', 'í': 'i', 'ó': 'o', 'õ': 'o', 'ú': 'u'};
    mapa.forEach((k, v) => t = t.replaceAll(k, v));
    return t;
  }

  /// Reconhece o formulário pelo título.
  static bool ehPea(Questionnaire q) {
    final t = _norm(q.title);
    return t.contains('pea gerdau') && t.contains('avaliacao da atividade');
  }

  static double escala(String publico) => publico == 'int' ? 1.0 : 1.3;

  /// Cópia do questionário adaptada ao público (mesmos ids de perguntas e
  /// opções: as respostas vão como no fluxo de sempre).
  static Questionnaire adaptar(Questionnaire q, String publico) {
    final ordenadas = [...q.questions]..sort((a, b) => a.orderIndex.compareTo(b.orderIndex));
    final primeira = ordenadas.isEmpty ? null : ordenadas.first.id;
    final perguntas = [
      for (final p in q.questions)
        p.copyWith(
          questionText: p.questionText.replaceAll('{apoio}', _apoio[publico] ?? ''),
          options: p.id == primeira
              ? p.options.where((o) => (o.optionValue ?? '').startsWith('${publico}_')).toList()
              : p.options,
        )
    ];
    return Questionnaire(
      id: q.id,
      title: q.title,
      description: q.description,
      createdBy: q.createdBy,
      status: q.status,
      requiresConsent: false,
      requiresLocation: q.requiresLocation,
      requiresPhoto: q.requiresPhoto,
      estimatedTime: q.estimatedTime,
      version: q.version,
      createdAt: q.createdAt,
      updatedAt: q.updatedAt,
      questions: perguntas,
    );
  }

  /// Pergunta o público da atividade. null se cancelar.
  static Future<String?> escolherPublico(BuildContext context) {
    return showDialog<String>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('Público da atividade'),
        children: [
          for (final e in publicos.entries)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx, e.key),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text(e.value, style: const TextStyle(fontSize: 17)),
              ),
            ),
        ],
      ),
    );
  }

  /// Leitura assistida: fonte 1,3x e botões maiores em volta da tela.
  static Widget leituraAssistida(BuildContext context, String publico, Widget filho) {
    final f = escala(publico);
    if (f == 1.0) return filho;
    final tema = Theme.of(context);
    return MediaQuery(
      data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(f)),
      child: Theme(
        data: tema.copyWith(
          elevatedButtonTheme: ElevatedButtonThemeData(
            style: (tema.elevatedButtonTheme.style ?? const ButtonStyle()).copyWith(
              minimumSize: const WidgetStatePropertyAll(Size(88, 60)),
            ),
          ),
          outlinedButtonTheme: OutlinedButtonThemeData(
            style: (tema.outlinedButtonTheme.style ?? const ButtonStyle()).copyWith(
              minimumSize: const WidgetStatePropertyAll(Size(88, 60)),
            ),
          ),
          radioTheme: tema.radioTheme.copyWith(visualDensity: const VisualDensity(horizontal: 2, vertical: 2)),
        ),
        child: filho,
      ),
    );
  }
}
