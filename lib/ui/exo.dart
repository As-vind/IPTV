// Pilotage du lecteur natif ExoPlayer (Android) : image directe de la puce vidéo (4K / HDR fluides),
// sous-titres intégrés, choix des pistes audio et sous-titres.
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Piste audio ou sous-titres proposée par ExoPlayer.
class ExoTrack {
  final bool audio;
  final int g, i;
  final String lang, label, codec;
  final int channels;
  final bool forced, selected, supported;
  ExoTrack(Map m)
      : audio = m['type'] == 'audio',
        g = (m['g'] as num).toInt(),
        i = (m['i'] as num).toInt(),
        lang = '${m['lang'] ?? ''}',
        label = '${m['label'] ?? ''}',
        codec = '${m['codec'] ?? ''}',
        channels = (m['ch'] as num? ?? -1).toInt(),
        forced = m['forced'] == true,
        selected = m['sel'] == true,
        supported = m['ok'] != false;
}

class ExoCtl extends ChangeNotifier {
  MethodChannel? _ch;
  final Completer<void> _ready = Completer<void>();
  Duration pos = Duration.zero, dur = Duration.zero, buf = Duration.zero;
  /// [playing] : lecture demandée, même si la vidéo charge encore (voir [buffering]).
  bool playing = false, buffering = true, ended = false, hdr = false;
  int w = 0, h = 0;
  double fps = 0;
  String codec = '';

  /// Erreur de lecture, ou format illisible par l'appareil (« image » / « son »).
  void Function(String msg)? onError;
  void Function(String what)? onUnsupported;
  VoidCallback? onTracks;

  void attach(int id) {
    _ch = MethodChannel('asvind/exo_$id')..setMethodCallHandler(_onCall);
    if (!_ready.isCompleted) _ready.complete();
  }

  Future<dynamic> _onCall(MethodCall c) async {
    switch (c.method) {
      case 'state':
        final m = c.arguments as Map;
        pos = Duration(milliseconds: (m['pos'] as num).toInt());
        final d = (m['dur'] as num).toInt();
        dur = d < 0 ? Duration.zero : Duration(milliseconds: d);
        buf = Duration(milliseconds: (m['buf'] as num).toInt());
        playing = (m['want'] ?? m['playing']) == true && m['ended'] != true;
        buffering = m['buffering'] == true;
        ended = m['ended'] == true;
        w = (m['w'] as num? ?? 0).toInt();
        h = (m['h'] as num? ?? 0).toInt();
        fps = (m['fps'] as num? ?? 0).toDouble();
        codec = '${m['codec'] ?? ''}';
        hdr = m['hdr'] == true;
        notifyListeners();
      case 'error':
        onError?.call('${c.arguments}');
      case 'unsupported':
        onUnsupported?.call('${c.arguments}');
      case 'tracks':
        onTracks?.call();
    }
    return null;
  }

  Future<T?> _call<T>(String m, [Map<String, Object?>? a]) async {
    await _ready.future.timeout(const Duration(seconds: 10));
    return _ch!.invokeMethod<T>(m, a);
  }

  Future<void> open(String url,
          {Map<String, String> headers = const {}, Duration start = Duration.zero, String? aLang, String? sLang, int bufferSec = 50, int maxMb = 160}) =>
      _call('open', {
        'url': url, 'headers': headers, 'start': start.inMilliseconds,
        'aLang': aLang, 'sLang': sLang, 'bufferSec': bufferSec, 'maxMb': maxMb,
      });
  Future<void> play() => _call('play');
  Future<void> pause() => _call('pause');
  Future<void> seek(Duration d) => _call('seek', {'ms': d.inMilliseconds});
  Future<void> stop() => _call('stop');
  Future<void> resize(String mode) => _call('resize', {'mode': mode});
  Future<void> subtitleScale(double s) => _call('subSize', {'scale': s});
  Future<void> select(ExoTrack t) => _call('select', {'g': t.g, 'i': t.i});
  Future<void> textOff() => _call('textOff');
  Future<List<ExoTrack>> tracks() async {
    final l = await _call<List>('tracks');
    return [for (final m in l ?? const []) ExoTrack(m as Map)];
  }
}

/// Secours pour les TV qui dessinent à l'envers l'interface posée sur la vidéo native : toute l'interface est
/// retournée de 180° (elle apparaît donc à l'endroit), sauf la vidéo, et les flèches suivent ce que l'on voit.
final ValueNotifier<bool> flipUi = ValueNotifier(false);

class FlipUi extends StatelessWidget {
  final Widget child;
  const FlipUi({super.key, required this.child});

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<bool>(
        valueListenable: flipUi,
        builder: (_, on, child) => Actions(
          actions: {
            if (on)
              DirectionalFocusIntent: CallbackAction<DirectionalFocusIntent>(
                onInvoke: (i) => primaryFocus?.focusInDirection(switch (i.direction) {
                  TraversalDirection.up => TraversalDirection.down,
                  TraversalDirection.down => TraversalDirection.up,
                  TraversalDirection.left => TraversalDirection.right,
                  TraversalDirection.right => TraversalDirection.left,
                }),
              ),
          },
          child: Transform.flip(flipX: on, flipY: on, child: child),
        ),
        child: child,
      );
}

/// Vue vidéo native (composition « hybride » : la vraie surface vidéo d'Android, sans copie d'image).
class ExoVideo extends StatelessWidget {
  final ExoCtl ctl;
  const ExoVideo({super.key, required this.ctl});

  @override
  Widget build(BuildContext context) {
    return PlatformViewLink(
      viewType: 'asvind/exo',
      surfaceFactory: (context, controller) => AndroidViewSurface(
        controller: controller as AndroidViewController,
        gestureRecognizers: const <Factory<OneSequenceGestureRecognizer>>{},
        hitTestBehavior: PlatformViewHitTestBehavior.transparent,
      ),
      onCreatePlatformView: (params) {
        final c = PlatformViewsService.initExpensiveAndroidView(
          id: params.id,
          viewType: 'asvind/exo',
          layoutDirection: TextDirection.ltr,
          creationParamsCodec: const StandardMessageCodec(),
        )
          ..addOnPlatformViewCreatedListener(params.onPlatformViewCreated)
          ..addOnPlatformViewCreatedListener(ctl.attach);
        c.create();
        return c;
      },
    );
  }
}
