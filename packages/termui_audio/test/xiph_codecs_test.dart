import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:termui_audio/src/impl/cli/cli_audio_engine.dart';
import 'package:test/test.dart';

// Directly verifies that the statically linked libtermui_soloud binary
// exports areXiphLibsAvailable() == true without any external Xiph .so/.dll.
@Native<Bool Function()>(
  symbol: 'areXiphLibsAvailable',
  assetId: 'package:termui_audio/src/soloud_cli.dart',
)
external bool _areXiphLibsAvailable();

const String _oggVorbisBase64 =
    'T2dnUwACAAAAAAAAAABp1xxoAAAAABGSMtkBHgF2b3JiaXMAAAAAAUAfAAAAAAAAsDYAAAAA'
    'AACZAU9nZ1MAAAAAAAAAAAAAadccaAEAAAD56jZ+Czv///////////+1A3ZvcmJpcysAAABY'
    'aXBoLk9yZyBsaWJWb3JiaXMgSSAyMDEyMDIwMyAoT21uaXByZXNlbnQpAAAAAAEFdm9yYmlz'
    'EkJDVgEAAAEADFIUISUZU0pjCJVSUikFHWNQW0cdY9Q5RiFkEFOISRmle08qlVhKyBFSWClF'
    'HVNMU0mVUpYpRR1jFFNIIVPWMWWhcxRLhkkJJWxNrnQWS+iZY5YxRh1jzlpKnWPWMUUdY1JS'
    'SaFzGDpmJWQUOkbF6GJ8MDqVokIovsfeUukthYpbir3XGlPrLYQYS2nBCGFz7bXV3EpqxRhj'
    'jDHGxeJTKILQkFUAAAEAAEAEAUJDVgEACgAAwlAMRVGA0JBVAEAGAIAAFEVxFMdxHEeSJMsC'
    'QkNWAQBAAAACAAAojuEokiNJkmRZlmVZlqZ5lqi5qi/7ri7rru3qug6EhqwEAMgAABiGIYfe'
    'ScyQU5BJJilVzDkIofUOOeUUZNJSxphijFHOkFMMMQUxhtAphRDUTjmlDCIIQ0idZM4gSz3o'
    '4GLnOBAasiIAiAIAAIxBjCHGkHMMSgYhco5JyCBEzjkpnZRMSiittJZJCS2V1iLnnJROSial'
    'tBZSy6SU1kIrBQAABDgAAARYCIWGrAgAogAAEIOQUkgpxJRiTjGHlFKOKceQUsw5xZhyjDHo'
    'IFTMMcgchEgpxRhzTjnmIGQMKuYchAwyAQAAAQ4AAAEWQqEhKwKAOAEAgyRpmqVpomhpmih6'
    'pqiqoiiqquV5pumZpqp6oqmqpqq6rqmqrmx5nml6pqiqnimqqqmqrmuqquuKqmrLpqvatumq'
    'tuzKsm67sqzbnqrKtqm6sm6qrm27smzrrizbuuR5quqZput6pum6quvasuq6su2ZpuuKqivb'
    'puvKsuvKtq3Ksq5rpum6oqvarqm6su3Krm27sqz7puvqturKuq7Ksu7btq77sq0Lu+i6tq7K'
    'rq6rsqzrsi3rtmzbQsnzVNUzTdf1TNN1Vde1bdV1bVszTdc1XVeWRdV1ZdWVdV11ZVv3TNN1'
    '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';

const String _oggOpusBase64 =
    'T2dnUwACAAAAAAAAAABc5LJCAAAAAPoCo+QBE09wdXNIZWFkAQE4AYC7AAAAAABPZ2dTAAAA'
    'AAAAAAAAAFzkskIBAAAAMIwiCgP///5PcHVzVGFncx0AAABsaWJvcHVzIDEuNCwgbGlib3B1'
    'c2VuYyAwLjIuMQIAAAAjAAAARU5DT0RFUj1vcHVzZW5jIGZyb20gb3B1cy10b29scyAwLjIc'
    'AAAARU5DT0RFUl9PUFRJT05TPS0tYml0cmF0ZSAxNgAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA'
    'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA'
    'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA'
    'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA'
    'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA'
    'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA'
    'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA'
    'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA'
    'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA'
    'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA'
    'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA'
    'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA'
    'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAE9nZ1MABPgTAAAAAAAAXOSyQgIAAACt'
    'ZsSMBkoxLConR/i0r8qq5bqDlV5Sake/Js8vuQDGIHxlIN5/9fQ90Pz+9mVh6XJztSWQJ98M'
    'WnYGn9wqKL9q6LT3poxMNhQTCrzAP9mwqmpCB0Nt+LFymmozjx0fHqE+JtPgEnz8kdDDqBMN'
    '4NcR4C89zRHvzPNLmhd2udkxUBHtzq1TrviwTc8qBAaZlofx+fdGDVzVseYvK3aIO2hGHO7u'
    'rDXWcxSXDUxGpmbjcjmu+KyntZ1ivSlpENddQWqA7Zlb+pZblJvHWCuEo8PlhZ5JB1TnlbLk'
    'MXWu+K/qdE+asCd4qaWFbVfz1w0Te8EcTroNZR9nbZWMSD3INmZJs52u+LTp5hDGf9hk5wWD'
    'bg6SS7NjkfkDo2IUWdA1HAFFX5TNo/MBjsKRRjdv469s11DxQ2SeZzx6lcmaQPJjMB5esEvt'
    'i1Aidy0=';

const String _nativeFlacBase64 =
    'ZkxhQwAAACICQAJAAABbAAEtAfQA8AAACWC4f3Njyt/ZSSO27oWgnjnyAwAAEgAAAAAAAAAA'
    'AAAAAAAAAAACQIQAACggAAAAcmVmZXJlbmNlIGxpYkZMQUMgMS40LjMgMjAyMzA2MjMAAAAA'
    '//gkCADKQgAABWuDvHAAFe/d78iEIYhtLSq7+xEMQwjIlqurrYiEMYhk1qq79dGIQwjMkvVy'
    'rfkYxDERJV7v1sZjMYyNLVV1eZEEIYzJrXVy+1EIYhmTWq7q9uQhDGYk3VXL/cjEMIRGl7q6'
    '2xCMYzETfv3e/IhCGIbS0qu/sRDEMIyJarq62IhDGIZNaqu/XRiEMIzJL1cq35GMQxESVe79'
    'bGYzGMjS1VdXmRBCGMya11cvtRCGIZk1qu6vbkIQxmJN1Vy/3IxDCERpe6utsQjGMxE3793v'
    'yIQhiG0tKrv7EQxDCMiWq6utiIQxiGTWqrv10YhDCMyS9XKt+RjEMRElXu/WxmMxjI0tVXV5'
    'kQQhjMmtdXL7UQhiGZNarur25CEMZiTdVcv9yFQD//gkCAHNQvGH8BODvHAAEYQiNL3V1tiE'
    'YxmIm/fu9+RCEMQ2lpVd/YiGIYRkS1XV1sRCGMQya1Vd+ujEIYRmSXq5VvyMYhiIkq9362Mx'
    'mMZGlqq6vMiCEMZk1rq5faiEMQzJrVd1e3IQhjMSbqrl/uRiGEIjS91dbYhGMZiJv37vfkQh'
    'DENpaVXf2IhiGEZEtV1dbEQhjEMmtVXfroxCGEZkl6uVb8jGIYiJKvd+tjMZjGRpaqurzIgh'
    'DGZNa6uX2ohDEMya1XdXtyEIYzEm6q5f7kYhhCI0vdXW2IRjGYib9+735EIQxDaWlV39iIYh'
    'hGRLVdXWxEIYxDJrVV366MQhhGZJerlW/IxiGIiSr3frYzGYxkaWqrq8yIIQxmTWurl9qIQx'
    'DMmtV3DbA//4JAgCxEIMVAglg7xwABW5CEMZiTdVcv9yMQwhEaXurrbEIxjMRN+/d78iEIYh'
    'tLSq7+xEMQwjIlqurrYiEMYhk1qq79dGIQwjMkvVyrfkYxDERJV7v1sZjMYyNLVV1eZEEIYz'
    'JrXVy+1EIYhmTWq7q9uQhDGYk3VXL/cjEMIRGl7q62xCMYzETfv3e/IhCGIbS0qu/sRDEMIy'
    'Jarq62IhDGIZNaqu/XRiEMIzJL1cq35GMQxESVe79bGYzGMjS1VdXmRBCGMya11cvtRCGIZk'
    '1qu6vbkIQxmJN1Vy/3IxDCERpe6utsQjGMxE3793vyIQhiG0tKrv7EQxDCMiWq6utiIQxiGT'
    'Wqrv10YhDCMyS9XKt+RjEMRElXu/WxmMxjI0tVXV5kQQhjMgFob/+CQIA8NMA/oI/QzxD1wP'
    '9w6vC6mDM+UBwciDehYAiNTEZM19/XzUjMxGTXFi/3smIRmZPc/625sxDQmsvLHRYTMRCIlR'
    '7aKlqNiIJEZejr7OjIzEbRF/6+xIJiMyN7FX/1khmYiJPOr54mRhMakyzrVtSmRECVEvq0uv'
    'I1MRkzX39fNSMzEZNcWL/eyYhGZk9z/rbmzENCay8sdFhMxEIiVHtoqWo2IgkRl6Ovs6MjMR'
    'tEX/r7EgmIzI3sVf/WSGZiIk86vniZGExqTLOtW1KZEQJUS+rS68jUxGTNff181IzMRk1xYv'
    '97JiEZmT3P+tubMQ0JrLyx0WEzEQiJUe2ipajYiCRGXo6+zoyMxG0Rf+vsSCYjMjexV/9ZIZ'
    'mIiTzq+eJkYTANge//hkCARfLUbwSvAz8fv1bIKZb0WPOAn5SQYYIMNa9faqJNVNGdONKFGF'
    'mKTqqq22inWmlmHHmEPRuiqyyqnO6XmnnGGMSqiqy2qreVFGGiDC3oT+m6q2ncAE6A==';

const String _oggFlacBase64 =
    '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'
    'qstqq3lRRhogwt6E/puqtp3ABOg=';

void main() {
  group('Static Xiph codecs in libtermui_soloud', () {
    late CliAudioEngine cli;
    late Directory tempDir;

    setUp(() async {
      tempDir = Directory.systemTemp.createTempSync('termui_xiph_test_');
      cli = CliAudioEngine();
      await cli.init();
    });

    tearDown(() async {
      await cli.dispose();
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    });

    test('native library reports Xiph codecs available', () {
      expect(_areXiphLibsAvailable(), isTrue);
    });

    test('decodes Ogg Vorbis from memory and disk', () async {
      final bytes = base64Decode(_oggVorbisBase64);
      final memBuf = await cli.loadMem('tiny_vorbis.ogg', bytes);
      expect(cli.getBufferDuration(memBuf).inMilliseconds, greaterThan(50));
      final voice = cli.play(memBuf);
      cli.stop(voice);
      await cli.disposeBuffer(memBuf);

      final file = File('${tempDir.path}/tiny_vorbis.ogg')
        ..writeAsBytesSync(bytes);
      final diskBuf = await cli.loadFile(file.path, stream: true);
      expect(cli.getBufferDuration(diskBuf).inMilliseconds, greaterThan(50));
      await cli.disposeBuffer(diskBuf);
    });

    test('decodes Ogg Opus from memory, disk, and buffer stream', () async {
      final bytes = base64Decode(_oggOpusBase64);
      final memBuf = await cli.loadMem('tiny_opus.ogg', bytes);
      expect(cli.getBufferDuration(memBuf).inMilliseconds, greaterThan(50));
      final voice = cli.play(memBuf);
      cli.stop(voice);
      await cli.disposeBuffer(memBuf);

      final file = File('${tempDir.path}/tiny_opus.ogg')
        ..writeAsBytesSync(bytes);
      final diskBuf = await cli.loadFile(file.path, stream: true);
      expect(cli.getBufferDuration(diskBuf).inMilliseconds, greaterThan(50));
      await cli.disposeBuffer(diskBuf);

      final streamBuf = await cli.createBufferStream(
        bufferingTimeNeeds: Duration.zero,
      );
      cli.addStreamData(streamBuf, Uint8List.fromList(bytes));
      cli.setStreamEnded(streamBuf);
      final streamVoice = cli.play(streamBuf);
      cli.stop(streamVoice);
      await cli.disposeBuffer(streamBuf);
    });

    test('decodes native FLAC and Ogg FLAC from memory and disk', () async {
      final nativeFlac = base64Decode(_nativeFlacBase64);
      final nativeBuf = await cli.loadMem('tiny_native.flac', nativeFlac);
      expect(cli.getBufferDuration(nativeBuf).inMilliseconds, greaterThan(50));
      final nativeVoice = cli.play(nativeBuf);
      cli.stop(nativeVoice);
      await cli.disposeBuffer(nativeBuf);

      final oggFlac = base64Decode(_oggFlacBase64);
      final oggFlacBuf = await cli.loadMem('tiny_ogg_flac.oga', oggFlac);
      expect(cli.getBufferDuration(oggFlacBuf).inMilliseconds, greaterThan(50));
      final oggFlacVoice = cli.play(oggFlacBuf);
      cli.stop(oggFlacVoice);
      await cli.disposeBuffer(oggFlacBuf);

      final file = File('${tempDir.path}/tiny_ogg_flac.oga')
        ..writeAsBytesSync(oggFlac);
      final diskBuf = await cli.loadFile(file.path, stream: true);
      expect(cli.getBufferDuration(diskBuf).inMilliseconds, greaterThan(50));
      await cli.disposeBuffer(diskBuf);
    });
  });
}
