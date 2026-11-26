import 'dart:async';

import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:record/record.dart';
import 'package:universal_io/io.dart';

import '../services/platform_caps.dart';
import '../services/web_media_store/web_media_store.dart';

/// Gravação contínua da entrevista estruturada, como no fluxo atual.
///
/// A entrevista pode ser retomada várias vezes: cada sessão vira um arquivo
/// na fila de áudios de sempre (offline_audios no aparelho, IndexedDB na
/// web). A entrevista guarda os nomes e só sai da fila depois que todos subirem.
class GravadorEntrevista {
  AudioRecorder? _recorder;
  AudioRecorder get _rec => _recorder ??= AudioRecorder();
  bool _gravando = false;
  String? _caminhoTemp;
  String _ext = 'm4a';
  final String prefixo;

  GravadorEntrevista(this.prefixo);

  bool get gravando => _gravando;

  Future<void> iniciar() async {
    if (_gravando) return;
    try {
      if (PlatformCaps.hasPermissionHandler) {
        final s = await Permission.microphone.request();
        if (!s.isGranted) return;
      }
      if (!await _rec.hasPermission()) return;
      if (PlatformCaps.hasContinuousAudioRecording) {
        final docs = await getApplicationDocumentsDirectory();
        _caminhoTemp = '${docs.path}/recording_estr_${DateTime.now().millisecondsSinceEpoch}.m4a';
        _ext = 'm4a';
        await _rec.start(const RecordConfig(encoder: AudioEncoder.aacLc, bitRate: 64000, sampleRate: 22050),
            path: _caminhoTemp!);
      } else {
        var enc = AudioEncoder.aacLc;
        _ext = 'm4a';
        if (!await _rec.isEncoderSupported(enc)) {
          enc = AudioEncoder.opus;
          _ext = 'webm';
        }
        await _rec.start(RecordConfig(encoder: enc, bitRate: 64000, sampleRate: 22050), path: '');
      }
      _gravando = true;
    } catch (e) {
      print('❌ Estruturado: erro ao iniciar gravação: $e');
    }
  }

  /// Encerra a sessão e põe o arquivo na fila. Devolve o nome enviado.
  Future<String?> parar() async {
    if (!_gravando) return null;
    _gravando = false;
    try {
      final saida = await _rec.stop();
      if (saida == null || saida.isEmpty) return null;
      final nome = 'audio_estr_${prefixo}_${DateTime.now().millisecondsSinceEpoch}.$_ext';
      if (PlatformCaps.hasContinuousAudioRecording) {
        final docs = await getApplicationDocumentsDirectory();
        final dir = Directory('${docs.path}/offline_audios');
        if (!await dir.exists()) await dir.create(recursive: true);
        final origem = File(saida);
        if (!await origem.exists()) return null;
        await origem.copy('${dir.path}/$nome');
        try {
          await origem.delete();
        } catch (_) {}
      } else {
        final tam = await WebMediaStore.saveFromBlobUrl(blobUrl: saida, filename: nome, kind: 'audio');
        if (tam == 0) {
          await WebMediaStore.delete(nome);
          return null;
        }
      }
      return nome;
    } catch (e) {
      print('❌ Estruturado: erro ao salvar gravação: $e');
      return null;
    }
  }

  Future<void> descartar() async {
    try {
      if (_gravando) await _recorder?.stop();
    } catch (_) {}
    _gravando = false;
    await _recorder?.dispose();
    _recorder = null;
  }
}
