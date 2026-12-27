import 'package:anonimcam/features/camera/data/native_video_recorder.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('com.anonimcam.anonimcam/video_recorder');
  final calls = <MethodCall>[];

  setUp(() {
    calls.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      switch (call.method) {
        case 'startRecording':
          return <String, dynamic>{
            'textureId': 7,
            'width': 1080,
            'height': 1920,
            'fps': 30,
            'audioEnabled': true,
          };
        case 'stopRecording':
          return <String, dynamic>{
            'path': '/tmp/VID_1.mp4',
            'width': 1080,
            'height': 1920,
            'fps': 30,
            'durationMs': 30120,
          };
        default:
          return null;
      }
    });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test('startRecording ve stopRecording argümanları doğru iletilir', () async {
    final recorder = NativeVideoRecorder();
    final info = await recorder.startRecording(
      outputPath: '/tmp/VID_1.mp4',
      width: 1080,
      height: 1920,
      fps: 30,
      isFrontCamera: true,
      effect: 1,
      intensity: 0.85,
      disabledIds: const [2, 5],
      highAccuracy: true,
      enableAudio: true,
      audioAnonymization: true,
    );

    expect(info.textureId, 7);
    expect(info.audioEnabled, isTrue);
    expect(calls.single.method, 'startRecording');
    final args = calls.single.arguments as Map<dynamic, dynamic>;
    expect(args['audioAnonymization'], isTrue);
    expect(args['isFrontCamera'], isTrue);
    expect(args['effect'], 1);
    expect(args['disabledIds'], [2, 5]);

    final res = await recorder.stopRecording();
    expect(res.path, '/tmp/VID_1.mp4');
    expect(res.durationMs, 30120);
  });

  test('Kanal üzerinden updateFaces ve setAudioAnonymization şeması uyumlu',
      () async {
    await channel.invokeMethod<void>('updateFaces', {
      'faces': [
        [0.1, 0.2, 0.4, 0.6],
      ],
    });
    await channel.invokeMethod<void>('setAudioAnonymization', {
      'enabled': true,
    });
    await channel.invokeMethod<void>('setEffect', {'effect': 3});
    await channel.invokeMethod<void>('setIntensity', {'intensity': 0.5});

    expect(
      calls.map((c) => c.method).toList(),
      ['updateFaces', 'setAudioAnonymization', 'setEffect', 'setIntensity'],
    );
    final rect = const Rect.fromLTRB(0.1, 0.2, 0.4, 0.6);
    expect(
      ((calls.first.arguments as Map)['faces'] as List).single,
      [rect.left, rect.top, rect.right, rect.bottom],
    );
  });
}
