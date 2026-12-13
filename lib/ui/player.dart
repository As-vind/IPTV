// Lecteur vidéo (media_kit / mpv) : direct, films, épisodes, zapping, pistes, reprise.
import 'dart:async';
import 'dart:io';

import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'exo.dart';

import '../core/channels.dart';
import '../core/desktop.dart';
import '../core/jellyfin.dart';
import '../core/models.dart';
import '../core/net.dart';
import '../core/store.dart';
import '../core/text.dart';
import 'scope.dart';
import 'widgets.dart';
import 'theme.dart';

class PlayerScreen extends StatefulWidget {
  final List<PlayItem> items;
  final int index;
  final bool resume;
  const PlayerScreen({super.key, required this.items, required this.index, this.resume = true});
  @override
  State<PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends State<PlayerScreen> {
  late final Player _player = Player();
  late final VideoController _ctrl = VideoController(_player, configuration: _videoConfig());

  /// Android : « Direct » = la puce vidéo dessine elle-même l'image à l'écran (4K/HDR fluides, très peu de
  /// processeur). « Compatible » = chaque image est recopiée pour être traitée (permet luminosité, netteté…
  /// mais saccade en 4K sur la plupart des TV).
  bool get _direct => Platform.isAndroid && _s.pset['hwdec'] != false && '${_s.pset['vout2'] ?? 'copy'}' == 'direct';
  VideoControllerConfiguration _videoConfig() =>
      _direct ? const VideoControllerConfiguration(vo: 'mediacodec_embed', hwdec: 'mediacodec') : const VideoControllerConfiguration();
  late final AppState _s = AppScope.read(context);

  // ---------------------------------------------------------------- ExoPlayer (Android, films et séries)
  // mpv recopie chaque image décodée avant de l'afficher : en 4K / HDR, les puces des TV ne suivent pas
  // (images figées). ExoPlayer, le lecteur natif d'Android, envoie l'image de la puce vidéo directement à l'écran.
  ExoCtl? _exo;
  bool _exoOff = false; // ExoPlayer ne lit pas ce contenu : repli sur mpv
  bool _exoEnded = false;
  int _exoNetTries = 0;
  bool get _useExo {
    if (!Platform.isAndroid || _exoOff) return false;
    final e = '${_s.pset['engine2'] ?? 'exo'}';
    if (e == 'mpv') return false;
    return e == 'all' || !_live;
  }

  void _exoTick() {
    final c = _exo;
    if (c == null || !mounted) return;
    if (_error.isNotEmpty && c.pos > _errAt + const Duration(milliseconds: 800)) _error = '';
    setState(() {
      _pos = c.pos;
      _dur = c.dur;
      _playing = c.playing;
      _buffering = c.buffering;
      _buf = c.buf;
    });
    if (c.ended && !_exoEnded) {
      _exoEnded = true;
      _onEnded();
    }
  }

  /// Contenu illisible par ExoPlayer sur cet appareil : on continue avec mpv, au même endroit.
  void _exoFallback(String why) {
    if (!mounted || _exo == null) return;
    // Jellyfin : le serveur convertit ce que la TV ne sait pas lire, et on reste sur ExoPlayer
    final v = _variants[_vidx];
    if (jellyfinIsDirect(v.url) && _jfAltFor != v.url) {
      final audioOnly = why.contains('son');
      _s.log('Jellyfin : $why — conversion ${audioOnly ? 'du son' : 'complète'} par le serveur (ExoPlayer)');
      _jfAltFor = v.url;
      _jfAlt = jellyfinTranscodeUrl(v.url, keepVideo: audioOnly);
      _resumeAt = _pos;
      unawaited(_openUrl());
      return;
    }
    _s.log('ExoPlayer : $why — lecture reprise avec mpv');
    _exoOff = true;
    _resumeAt = _pos;
    unawaited(_openUrl());
  }

  Future<void> _closeExo() async {
    final c = _exo;
    if (c == null) return;
    _exo = null;
    c.removeListener(_exoTick);
    try {
      await c.stop();
    } catch (_) {}
    c.dispose();
    if (mounted) setState(() {});
  }

  Future<void> _seek(Duration d) async {
    if (_exo != null) {
      await _exo!.seek(d);
    } else {
      await _player.seek(d);
    }
  }

  void _playPause() {
    if (_exo != null) {
      _exo!.playOrPause();
    } else {
      _player.playOrPause();
    }
  }

  Future<void> _openExo(String url, Map<String, String> headers, String? local) async {
    var c = _exo;
    if (c == null) {
      c = ExoCtl()
        ..onError = (e) {
          if (_live) {
            _hadError = true; // la surveillance relance ou change de flux
          } else if (e.contains('ERROR_CODE_IO') && _exoNetTries < 3) {
            // simple coupure réseau : on reprend au même endroit dans ExoPlayer
            _exoNetTries++;
            _s.log('ExoPlayer : coupure réseau, reprise (essai $_exoNetTries/3)');
            _resumeAt = _pos;
            Future.delayed(Duration(seconds: 2 * _exoNetTries), () {
              if (mounted && _exo != null) unawaited(_openUrl());
            });
          } else {
            _exoFallback(e);
          }
        }
        ..onUnsupported = (what) => _exoFallback(
            what == 'son' ? "format du son non pris en charge par l'appareil" : "format d'image non pris en charge par l'appareil");
      c.addListener(_exoTick);
      setState(() => _exo = c); // la vue vidéo native est créée, puis on ouvre le lien
    }
    final st = _s.pset;
    final a = '${st['a_lang'] ?? 'fr'}';
    final sl = '${st['s_lang'] ?? 'off'}';
    final mins = _s.bufferMin;
    final ra = _resumeAt;
    _resumeAt = null;
    _exoEnded = false;
    await c.open(local != null ? Uri.file(local).toString() : url,
        headers: headers,
        start: ra != null && ra.inSeconds > 2 ? ra : Duration.zero,
        aLang: a,
        sLang: sl == 'off' ? null : (sl == 'auto' ? a : sl),
        bufferSec: mins > 0 ? mins * 60 : (_live ? _s.prof.liveCache.clamp(15, 120).toInt() : 120),
        maxMb: (_s.hwTier == 'low' || _s.sys.lowRam || (_s.sys.totalMb > 0 && _s.sys.totalMb < 2600)) ? 96 : 200);
    final asp = '${st['aspect'] ?? 'auto'}';
    if (asp == 'fill' || asp == 'stretch') unawaited(c.resize(asp));
  }

  final FocusNode _focus = FocusNode();
  final List<StreamSubscription> _subs = [];
  late int _index = widget.index;
  bool _showUi = true;
  bool _showList = false;
  Timer? _hideT;
  Timer? _saveT;
  Duration _pos = Duration.zero;
  Duration _dur = Duration.zero;
  Duration _buf = Duration.zero;
  bool _localFile = false;
  bool _playing = false;
  bool _buffering = true;
  String _error = '';
  Duration _errAt = Duration.zero;
  Timer? _errT;
  String _epg = '';
  double? _dragValue;
  bool _endedHandled = false;
  // flux en cours (qualité, reconnexions, diagnostic)
  List<Variant> _variants = [];
  int _vidx = 0;
  String _url = '';
  final Set<String> _failed = {};
  int _retries = 0, _reconnects = 0, _stalls = 0;
  DateTime _lastProgress = DateTime.now(), _openTs = DateTime.now(), _lastRecover = DateTime(2000);
  DateTime _stableSince = DateTime.now(), _upgradeTry = DateTime(2000), _upgradeBlock = DateTime(2000);
  Duration _posPrev = Duration.zero;
  int? _zapMs;
  bool _okNoted = false, _gaveUp = false, _hadError = false, _showDiag = false;
  String _status = '';
  Timer? _dogT;
  Map<String, String> _mpv = {};
  (int, double)? _cpuPrev;
  double? _cpuPct;

  bool _wasFullScreen = false;

  PlayItem get _cur => widget.items[_index];
  bool get _live => _cur.kind == 'live';

  @override
  void initState() {
    super.initState();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    if (isDesktop) {
      // ordinateur : la vidéo passe en plein écran (réglable), la fenêtre est rendue telle quelle à la sortie
      _wasFullScreen = Desktop.isFullScreen;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _s.pset['pc_fullscreen'] != false) Desktop.setFullScreen(true);
      });
    }
    _subs.addAll([
      _player.stream.position.listen((p) {
        if (_exo != null) return;
        // la vidéo avance : un message d'erreur éventuel n'était qu'un avertissement
        if (_error.isNotEmpty && p > _errAt + const Duration(milliseconds: 800)) _error = '';
        setState(() => _pos = p);
      }),
      _player.stream.duration.listen((d) => _exo == null ? setState(() => _dur = d) : null),
      _player.stream.buffer.listen((b) => _exo == null ? _buf = b : null),
      _player.stream.playing.listen((p) => _exo == null ? setState(() => _playing = p) : null),
      _player.stream.buffering.listen((b) => _exo == null ? setState(() => _buffering = b) : null),
      _player.stream.error.listen((e) => _exo == null ? _onError(e) : null),
      _player.stream.completed.listen((c) {
        if (c && _exo == null) _onEnded();
      }),
    ]);
    _saveT = Timer.periodic(const Duration(seconds: 5), (_) => _saveProgress());
    _dogT = Timer.periodic(const Duration(seconds: 1), (_) => _watchdog());
    _s.playing = true;
    _s.diag = _diagData;
    _open(_index, resume: widget.resume);
    _poke();
  }

  /// mpv signale aussi de simples avertissements (ex. « force-seekable » sur une chaîne en direct) alors que
  /// la vidéo tourne : on n'affiche l'erreur que si la lecture n'avance plus 4 secondes après.
  void _onError(String e) {
    if (e.trim().isEmpty || e.contains('force-seekable') || e.toLowerCase().contains('seek')) return;
    if (_live) {
      _hadError = true; // la surveillance relance ou change de flux
      return;
    }
    final at = _pos;
    _errT?.cancel();
    _errT = Timer(const Duration(seconds: 4), () {
      if (!mounted) return;
      final stuck = _pos <= at + const Duration(milliseconds: 500);
      final v = _variants[_vidx];
      if (stuck && _jfAltFor != v.url && jellyfinIsDirect(v.url)) {
        // format non lu par l'appareil : on redemande le fichier converti par Jellyfin, au même endroit
        _s.log('Jellyfin : lecture directe impossible sur cet appareil ($e) — conversion par le serveur');
        _jfAltFor = v.url;
        _jfAlt = jellyfinTranscodeUrl(v.url);
        _resumeAt = _pos;
        unawaited(_openUrl());
        return;
      }
      if (stuck) {
        setState(() {
          _errAt = _pos;
          _error = e;
        });
      }
    });
  }

  Map<String, String> _headers(PlayItem it) {
    final h = <String, String>{'User-Agent': kUserAgent};
    for (final o in it.opts) {
      final i = o.indexOf('=');
      if (i < 0) continue;
      final k = o.substring(0, i).toLowerCase(), v = o.substring(i + 1);
      if (k == 'http-user-agent') h['User-Agent'] = v;
      if (k == 'http-referrer' || k == 'http-referer') h['Referer'] = v;
      if (k == 'http-origin') h['Origin'] = v;
    }
    return h;
  }

  Future<void> _open(int i, {bool resume = true}) async {
    _saveProgress();
    setState(() {
      _index = i;
      _errT?.cancel();
      _error = '';
      _epg = '';
      _status = '';
      _pos = Duration.zero;
      _dur = Duration.zero;
      _endedHandled = false;
      _exoOff = false; // un nouveau titre retente ExoPlayer, même si le précédent était illisible
      _exoNetTries = 0;
    });
    final it = _cur;
    _s.noteLive(it);
    _failed.clear();
    _retries = _reconnects = _stalls = 0;
    _gaveUp = false;
    _upgradeTry = DateTime(2000);
    _variants = it.variants.isNotEmpty ? it.variants : [Variant(url: it.url, name: it.name, q: qualityOf(it.name, it.group), opts: it.opts)];
    _vidx = _live ? _choose() : 0;
    await _openUrl();
    final pr = _s.progressOf(it.url);
    if (resume && !_live && pr != null && pr['done'] != true && ((pr['pos'] as num?) ?? 0) > 30000) {
      final target = Duration(milliseconds: (pr['pos'] as num).toInt());
      try {
        if (_exo == null) await _player.stream.duration.firstWhere((d) => d > Duration.zero).timeout(const Duration(seconds: 25));
        await _seek(target);
      } catch (_) {}
    }
    if (_live) {
      final progs = await _s.epgFor(it);
      if (mounted && progs.isNotEmpty && _cur.url == it.url) {
        String hm(dynamic ts) => ts is int ? fmtHm(DateTime.fromMillisecondsSinceEpoch(ts * 1000)) : '';
        final now = progs.first;
        var t = 'Maintenant : ${now['title']}  (${hm(now['start_ts'])}–${hm(now['stop_ts'])})';
        if (progs.length > 1) t += '   ·   Ensuite : ${progs[1]['title']} (${hm(progs[1]['start_ts'])})';
        setState(() => _epg = t);
      }
    }
  }

  // ---------------------------------------------------------------- qualité et flux
  String get _ckey => _cur.ckey.isNotEmpty ? _cur.ckey : _cur.url;

  int _cap({bool withDegrade = true}) {
    final mr = '${_s.pset['max_res'] ?? 'auto'}';
    int cap;
    if (kQCodes.containsKey(mr)) {
      cap = kQCodes[mr]!;
    } else {
      final v = View.of(context);
      final px = v.physicalSize.shortestSide;
      cap = px >= 1800 ? 4 : 3;
    }
    if (_s.hwTier == 'low') cap = cap > 3 ? 3 : cap;
    final nc = networkCap((_s.cfg['bw_peak'] as num?) ?? 0);
    if (nc != null) cap = cap < (nc < 2 ? 2 : nc) ? cap : (nc < 2 ? 2 : nc);
    final d = withDegrade ? _s.degraded[_ckey] : null;
    if (d != null && DateTime.now().difference(d.$2).inMinutes < 15) cap = cap < d.$1 ? cap : d.$1;
    return cap;
  }

  int _choose({int? below}) {
    final pref = '${(_s.cfg['ch_quality'] as Map)[_ckey] ?? _s.pset['quality'] ?? 'auto'}';
    return pickVariant(_variants, pref: pref, cap: _cap(), stats: _s.stats, exclude: _failed, below: below);
  }

  // lien converti utilisé à la place du lien direct (pour ce lien-là seulement) et position de reprise
  String? _jfAlt, _jfAltFor;
  Duration? _resumeAt;

  Future<void> _openUrl() async {
    final it = _cur;
    final v = _variants[_vidx];
    final useAlt = _jfAlt != null && _jfAltFor == v.url;
    final playUrl = useAlt ? _jfAlt! : v.url;
    _url = v.url;
    _okNoted = false;
    _hadError = false;
    _zapMs = null;
    _openTs = _lastProgress = DateTime.now();
    _posPrev = Duration.zero;
    final local = _live ? null : _s.downloads.localFile(it.url);
    _localFile = local != null;
    final probe = PlayItem(name: it.name, url: v.url, kind: it.kind, opts: v.opts);
    if (_useExo) {
      await _player.stop();
      await _openExo(playUrl, _headers(probe), local);
      if (mounted) setState(() {});
      return;
    }
    await _closeExo();
    await _applyProps(local != null, jellyfin: local == null && (jellyfinIsDirect(v.url) || useAlt));
    await _player.open(local != null ? Media(local) : Media(playUrl, httpHeaders: _headers(probe)), play: true);
    if (mounted) setState(() {});
  }

  /// Réglages mpv : mémoire tampon du profil, image, son, désentrelacement, HDR.
  Future<void> _applyProps(bool local, {bool jellyfin = false}) async {
    final p = _player.platform as dynamic;
    Future<void> set(String k, String v) async {
      try {
        await p.setProperty(k, v);
      } catch (_) {}
    }

    final st = _s.pset;
    final prof = _s.prof;
    await set('hwdec', st['hwdec'] == false ? 'no' : (_direct ? 'mediacodec' : 'auto-safe'));
    await set('deinterlace', {'on': 'yes', 'off': 'no'}[st['deinterlace']] ?? 'auto');
    await set('target-colorspace-hint', st['hdr'] == 'sdr' ? 'no' : 'yes');
    if (st['hdr'] == 'sdr') await set('tone-mapping', 'auto');
    await set('video-sync', st['refresh'] == 'auto' && !_direct ? 'display-resample' : 'audio');
    final a = '${st['a_lang'] ?? 'fr'}';
    if (kLang3.containsKey(a)) await set('alang', kLang3[a]!);
    final sl = '${st['s_lang'] ?? 'off'}';
    if (sl == 'off') {
      await set('sid', 'no');
    } else {
      await set('slang', kLang3[sl == 'auto' ? a : sl] ?? 'fr');
      await set('sid', 'auto');
    }
    if (Platform.isAndroid && !_direct) {
      // Rendu allégé (équivalent du profil « fast » de mpv) : en 4K / HDR, les filtres de qualité de mpv
      // (mesure de crête HDR, mise à l'échelle avancée, lissage) coûtent trop cher aux puces des TV → saccades.
      for (final e in const {
        'hdr-compute-peak': 'no', 'scale': 'bilinear', 'dscale': 'bilinear', 'cscale': 'bilinear',
        'interpolation': 'no', 'deband': 'no', 'correct-downscaling': 'no', 'linear-downscaling': 'no',
        'sigmoid-upscaling': 'no', 'dither-depth': 'no', 'vd-lavc-dr': 'yes',
      }.entries) {
        await set(e.key, e.value);
      }
    }
    await set('af', st['normalize'] == true ? 'lavfi=[dynaudnorm=f=250:g=15]' : '');
    await set('audio-spdif', st['passthrough'] == true ? 'ac3,eac3,dts,dts-hd,truehd' : '');
    if (st['max_res'] == 'sd') await set('hls-bitrate', 'min');
    await _applyLive();
    // reprise au même endroit après un changement de lien (repli Jellyfin), sinon début normal
    final ra = _resumeAt;
    _resumeAt = null;
    await set('start', ra != null && ra.inSeconds > 2 ? '${ra.inSeconds}' : 'none');
    if (local) {
      await set('cache', 'no');
      await set('cache-pause-initial', 'no');
      return;
    }
    await set('cache', 'yes');
    // autorise l'avance / le retour dans la mémoire tampon, même sur les flux qui ne le déclarent pas
    await set('force-seekable', 'yes');
    await set('network-timeout', '${prof.stallTimeout + 5}');
    await set('stream-lavf-o', 'reconnect=1,reconnect_streamed=1,reconnect_delay_max=4');
    if (jellyfin) {
      // Jellyfin (réseau local) : grosse réserve sur disque remplie à pleine vitesse du réseau maison,
      // démarrage après 3 s seulement — plus de saccades même sur les fichiers 4K à fort débit.
      final low = _s.hwTier == 'low' || (_s.sys.totalMb > 0 && _s.sys.totalMb < 2500);
      await set('cache-on-disk', 'yes');
      await set('cache-dir', (await _cacheDir()).path);
      await set('cache-secs', '900');
      await set('demuxer-readahead-secs', '900');
      await set('demuxer-max-bytes', low ? '512MiB' : '1024MiB');
      await set('demuxer-max-back-bytes', low ? '64MiB' : '160MiB');
      await set('stream-buffer-size', '4MiB');
      await set('network-timeout', '30');
      await set('cache-pause-initial', 'yes');
      await set('cache-pause-wait', '3');
      return;
    }
    if (_live) {
      final secs = prof.liveCache;
      await set('cache-on-disk', 'no');
      await set('cache-secs', '$secs');
      await set('demuxer-readahead-secs', '$secs');
      await set('demuxer-max-bytes', '120MiB');
      await set('cache-pause-initial', secs > 3 ? 'yes' : 'no');
      await set('cache-pause-wait', '${secs > 3 ? secs : 1}');
      return;
    }
    final mins = _s.bufferMin;
    if (mins > 0) {
      await set('cache-on-disk', 'yes');
      await set('cache-dir', (await _cacheDir()).path);
      await set('cache-secs', '${mins * 60}');
      await set('demuxer-readahead-secs', '${mins * 60}');
      await set('demuxer-max-bytes', '${mins * 160}MiB');
      await set('demuxer-max-back-bytes', '60MiB');
      await set('cache-pause-initial', 'yes');
      await set('cache-pause-wait', '${mins * 60 < 60 ? mins * 60 : 60}');
    } else {
      await set('cache-on-disk', 'no');
      await set('cache-secs', '${prof.vodCache}');
      await set('demuxer-readahead-secs', '${prof.vodCache}');
      await set('demuxer-max-bytes', '150MiB');
      await set('cache-pause-initial', 'no');
      await set('cache-pause-wait', '1');
    }
  }

  /// Réglages applicables en direct (image, format, synchronisation du son).
  Future<void> _applyLive() async {
    final p = _player.platform as dynamic;
    Future<void> set(String k, String v) async {
      try {
        await p.setProperty(k, v);
      } catch (_) {}
    }

    final st = _s.pset;
    for (final k in ['brightness', 'contrast', 'saturation']) {
      await set(k, '${(st[k] as num? ?? 0).toInt()}');
    }
    final sharp = _direct ? 0 : (st['sharpness'] as num? ?? 0).toInt(); // pas de filtre d'image en rendu direct
    await set('vf', sharp > 0 ? 'lavfi=[unsharp=5:5:${(sharp / 50).toStringAsFixed(2)}]' : '');
    final asp = '${st['aspect'] ?? 'auto'}';
    await set('keepaspect', asp == 'stretch' ? 'no' : 'yes');
    await set('panscan', asp == 'fill' ? '1.0' : '0.0');
    await set('video-aspect-override', ['16:9', '4:3', '21:9'].contains(asp) ? asp : '-1');
    await set('audio-delay', ((st['av_delay'] as num? ?? 0) / 1000).toStringAsFixed(3));
  }

  // ---------------------------------------------------------------- anti-freeze
  void _watchdog() {
    if (!mounted || _url.isEmpty || _gaveUp) return;
    final now = DateTime.now();
    final moving = _pos != _posPrev && _pos > Duration.zero;
    _posPrev = _pos;
    if (moving) {
      if (_zapMs == null) {
        _zapMs = now.difference(_openTs).inMilliseconds;
        _stableSince = now;
      }
      _lastProgress = now;
      if (!_okNoted && now.difference(_openTs).inSeconds > 20) {
        _okNoted = true;
        _retries = 0;
        _s.stats.ok(_url);
      }
    }
    if (_showDiag || _s.admin?.running == true) _pollDiag();
    if (!_live) return;
    if (!_playing && !_buffering && !_hadError) {
      _lastProgress = now; // pause volontaire
      return;
    }
    final prof = _s.prof;
    final stuck = _hadError || now.difference(_lastProgress).inSeconds > prof.stallTimeout;
    if (stuck && now.difference(_lastRecover).inSeconds > 3) {
      _recover(_hadError ? 'erreur' : 'blocage', prof);
      return;
    }
    // retour à une meilleure qualité après 5 minutes stables
    final manual = (_s.cfg['ch_quality'] as Map)[_ckey] != null;
    if (_s.pset['upgrade'] != false && _variants.length > 1 && moving && !manual && _s.pset['quality'] == 'auto' &&
        now.isAfter(_upgradeBlock) && now.difference(_stableSince).inSeconds > 300 && now.difference(_lastRecover).inSeconds > 300) {
      final best = pickVariant(_variants, cap: _cap(withDegrade: false), stats: _s.stats, exclude: _failed);
      int eff(int i) => _variants[i].q == 0 ? 2 : _variants[i].q;
      if (eff(best) > eff(_vidx)) {
        _s.degraded.remove(_ckey);
        _upgradeTry = now;
        _stableSince = now;
        _s.log('Connexion stable : retour en ${kQLabels[_variants[best].q]} sur ${_cur.name}');
        _vidx = best;
        _openUrl();
      }
    }
  }

  void _recover(String why, Prof prof) {
    final now = DateTime.now();
    _lastRecover = now;
    _stalls++;
    if (why == 'erreur') {
      _s.stats.fail(_url);
    } else {
      _s.stats.stall(_url);
      if (prof.mode == 'auto') _s.log('Profil AUTO : mémoire tampon portée à ${autoCacheAfterStall(_s.cfg)} s');
    }
    final upgradedRecently = now.difference(_upgradeTry).inSeconds < 45;
    if (upgradedRecently) {
      _upgradeBlock = now.add(const Duration(minutes: 15));
      _upgradeTry = DateTime(2000);
    }
    if (_retries < prof.maxRetries && !upgradedRecently) {
      _retries++;
      _reconnects++;
      setState(() => _status = '⟳ Reconnexion ($_retries/${prof.maxRetries})…');
      _s.log('${why[0].toUpperCase()}${why.substring(1)} sur ${_cur.name} : reconnexion $_retries');
      _openUrl();
      return;
    }
    if (prof.fallback && _variants.length > 1) {
      _failed.add(_url);
      final curq = _variants[_vidx].q == 0 ? 2 : _variants[_vidx].q;
      final nxt = pickVariant(_variants, stats: _s.stats, exclude: _failed, below: why == 'blocage' ? curq : null);
      if (!_failed.contains(_variants[nxt].url)) {
        _s.degraded[_ckey] = (_variants[nxt].q == 0 ? 1 : _variants[nxt].q, now);
        _vidx = nxt;
        _retries = 0;
        final lab = (kQLabels[_variants[nxt].q] ?? '').isEmpty ? 'autre flux' : kQLabels[_variants[nxt].q]!;
        setState(() => _status = '⇩ Bascule vers $lab (flux ${nxt + 1}/${_variants.length})');
        _s.log('${why[0].toUpperCase()}${why.substring(1)} sur ${_cur.name} : bascule vers $lab');
        _openUrl();
        return;
      }
    }
    _gaveUp = true;
    setState(() => _status = '⚠ Chaîne indisponible pour le moment (tous les flux ont échoué).');
    _s.log('${_cur.name} : tous les flux ont échoué');
  }

  // ---------------------------------------------------------------- diagnostic
  Future<void> _pollDiag() async {
    if (_exo != null) {
      final c = _exo!;
      _mpv = {
        'video-params/w': '${c.w}', 'video-params/h': '${c.h}', 'video-codec': c.codec,
        'estimated-vf-fps': c.fps.toStringAsFixed(2), 'hwdec-current': 'ExoPlayer${c.hdr ? ' · HDR' : ''}',
        'demuxer-cache-duration': '${(c.buf - c.pos).inMilliseconds / 1000}',
      };
      return;
    }
    final p = _player.platform as dynamic;
    final out = <String, String>{};
    for (final k in [
      'video-params/w', 'video-params/h', 'video-codec', 'audio-codec-name', 'estimated-vf-fps', 'container-fps',
      'video-bitrate', 'demuxer-cache-duration', 'cache-speed', 'frame-drop-count', 'decoder-frame-drop-count',
      'hwdec-current', 'video-params/gamma',
    ]) {
      try {
        out[k] = '${await p.getProperty(k)}';
      } catch (_) {}
    }
    final speed = double.tryParse(out['cache-speed'] ?? '') ?? 0;
    final peak = (_s.cfg['bw_peak'] as num?)?.toDouble() ?? 0;
    if (speed > 0 && (speed > peak * 0.98 || DateTime.now().difference(_openTs).inSeconds < 8)) {
      _s.cfg['bw_peak'] = DateTime.now().difference(_openTs).inSeconds < 8 ? (speed > peak * 0.9 ? speed : peak * 0.9).round() : speed.round();
    }
    try {
      if (Platform.isAndroid || Platform.isLinux) {
        final f = File('/proc/self/stat').readAsStringSync();
        final parts = f.substring(f.lastIndexOf(')') + 2).split(' ');
        final ticks = int.parse(parts[11]) + int.parse(parts[12]);
        final t = DateTime.now().millisecondsSinceEpoch / 1000;
        if (_cpuPrev != null) {
          _cpuPct = (ticks - _cpuPrev!.$1) / 100 / (t - _cpuPrev!.$2) / Platform.numberOfProcessors * 100;
        }
        _cpuPrev = (ticks, t);
      }
    } catch (_) {}
    _mpv = out;
    if (_showDiag && mounted) setState(() {});
  }

  Map<String, dynamic> _diagData() {
    final m = _mpv;
    final v = _variants.isEmpty ? null : _variants[_vidx];
    final prof = _s.prof;
    double n(String k) => double.tryParse(m[k] ?? '') ?? 0;
    final w = m['video-params/w'] ?? '', h = m['video-params/h'] ?? '';
    final fps = n('estimated-vf-fps') > 0 ? n('estimated-vf-fps') : n('container-fps');
    final gamma = m['video-params/gamma'] ?? '';
    final avail = _variants.map((x) => (kQLabels[x.q] ?? '').isEmpty ? 'std' : kQLabels[x.q]!).toSet().join(' / ');
    final row = _s.stats.row(_url);
    final peak = (_s.cfg['bw_peak'] as num?)?.toDouble() ?? 0;
    return {
      'état': _gaveUp ? 'indisponible' : _buffering ? 'mise en mémoire' : _playing ? 'lecture' : 'pause',
      'chaîne': _cur.name,
      'résolution': w.isNotEmpty && w != 'null' ? '$w × $h' : '—',
      'qualité': '${(kQLabels[v?.q] ?? '').isEmpty ? 'standard' : kQLabels[v?.q]}${_variants.length > 1 ? '  (disponibles : $avail)' : ''}',
      'codecs': 'vidéo ${m['video-codec'] ?? '—'} · audio ${m['audio-codec-name'] ?? '—'}',
      'images/s': fps > 0 ? fps.toStringAsFixed(2) : '—',
      'HDR': gamma == 'pq' || gamma == 'hlg' ? 'oui ($gamma)' : 'non',
      'décodage': (m['hwdec-current'] ?? '').isEmpty || m['hwdec-current'] == 'no' ? 'logiciel' : 'matériel (${m['hwdec-current']})',
      'débit': n('video-bitrate') > 0 ? '${(n('video-bitrate') / 1e6).toStringAsFixed(2)} Mbit/s' : '—',
      'connexion (pointe)': peak > 0 ? '${(peak * 8 / 1e6).toStringAsFixed(1)} Mbit/s' : '—',
      'mémoire tampon': '${n('demuxer-cache-duration').toStringAsFixed(1)} s / ${_live ? prof.liveCache : prof.vodCache} s (profil ${prof.mode})',
      'latence de zapping': _zapMs == null ? '…' : '$_zapMs ms',
      'images perdues': '${m['frame-drop-count'] ?? '0'} (décodeur ${m['decoder-frame-drop-count'] ?? '0'})',
      'processeur': _cpuPct == null ? '—' : '${_cpuPct!.toStringAsFixed(0)} %',
      'mémoire': '${(ProcessInfo.currentRss / 1048576).toStringAsFixed(0)} Mo',
      'coupures / reconnexions': '$_stalls / $_reconnects',
      'flux': '${_vidx + 1}/${_variants.length} · ${Uri.tryParse(_url)?.host ?? ''} · fiabilité ${row[0]} ok / ${row[1]} échecs / ${row[2]} coupures',
      if (_failed.isNotEmpty) 'flux en échec': '${_failed.length}',
    };
  }

  // ---------------------------------------------------------------- menus
  Future<void> _pickQuality() async {
    final cur = (_s.cfg['ch_quality'] as Map)[_ckey];
    await showModalBottomSheet(
      context: context,
      backgroundColor: kPanel,
      builder: (c) => SafeArea(
        child: ListView(shrinkWrap: true, children: [
          const Padding(
            padding: EdgeInsets.all(16),
            child: Text('Qualité', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
          ),
          ListTile(
            autofocus: true,
            selected: cur == null,
            selectedColor: kAccent,
            title: const Text('AUTO (meilleure qualité possible)'),
            onTap: () {
              Navigator.pop(c);
              (_s.cfg['ch_quality'] as Map).remove(_ckey);
              _s.degraded.remove(_ckey);
              _s.save();
              _vidx = _choose();
              _openUrl();
            },
          ),
          for (var i = 0; i < _variants.length; i++)
            ListTile(
              selected: i == _vidx,
              selectedColor: kAccent,
              title: Text('${(kQLabels[_variants[i].q] ?? '').isEmpty ? 'Standard' : kQLabels[_variants[i].q]}'
                  '${_s.stats.dead(_variants[i].url) ? '  · indisponible' : ''}'),
              subtitle: Text(Uri.tryParse(_variants[i].url)?.host ?? '', style: TextStyle(color: kMuted)),
              onTap: () {
                Navigator.pop(c);
                final code = kQCodes.entries.where((e) => e.value == _variants[i].q).firstOrNull?.key;
                if (code != null) (_s.cfg['ch_quality'] as Map)[_ckey] = code;
                _failed.remove(_variants[i].url);
                _gaveUp = false;
                _s.save();
                _vidx = i;
                _openUrl();
              },
            ),
          if (_variants.length <= 1)
            const ListTile(enabled: false, title: Text('Une seule qualité disponible pour cette chaîne')),
        ]),
      ),
    );
  }

  Future<void> _tune() async {
    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: kPanel,
      builder: (c) => StatefulBuilder(builder: (c, setSt) {
        void put(String k, dynamic v) {
          _s.setSetting(k, v);
          setSt(() {});
          if (_exo != null) {
            if (k == 'aspect') _exo!.resize('$v');
          } else {
            _applyLive();
          }
        }

        Widget slider(String k) {
          final st = kSettingByKey[k]!;
          return Row(children: [
            SizedBox(width: 110, child: Text(st.label)),
            Expanded(
              child: TvSlider(
                min: st.lo.toDouble(), max: st.hi.toDouble(), divisions: (st.hi - st.lo).toInt() ~/ 5,
                value: ((_s.pset[k] as num?) ?? 0).toDouble().clamp(st.lo.toDouble(), st.hi.toDouble()),
                label: '${_s.pset[k]}',
                onChanged: (v) => put(k, v.round()),
              ),
            ),
          ]);
        }

        Widget choice(String k) {
          final st = kSettingByKey[k]!;
          return Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(st.label, style: TextStyle(color: kMuted)),
              const SizedBox(height: 6),
              Wrap(spacing: 8, runSpacing: 8, children: [
                for (final (code, lab) in st.choices)
                  OptChip(
                    label: Text(lab),
                    selected: _s.pset[k] == code,
                    showCheckmark: false,
                    onSelected: (_) => put(k, code),
                  ),
              ]),
            ]),
          );
        }

        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(18, 14, 18, 18),
            child: SingleChildScrollView(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Text('Image et son', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                const SizedBox(height: 8),
                if (_exo == null)
                  for (final k in ['brightness', 'contrast', 'saturation', 'sharpness']) slider(k)
                else
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Text('Luminosité, contraste et netteté : réglez-les sur la TV (lecteur ExoPlayer, image directe).',
                        style: TextStyle(color: kMuted)),
                  ),
                choice('aspect'),
                choice('deinterlace'),
                Row(children: [
                  const SizedBox(width: 110, child: Text('Décalage du son')),
                  IconButton(onPressed: () => put('av_delay', ((_s.pset['av_delay'] as num?) ?? 0) - 50), icon: const Icon(Icons.remove)),
                  Text('${_s.pset['av_delay']} ms'),
                  IconButton(onPressed: () => put('av_delay', ((_s.pset['av_delay'] as num?) ?? 0) + 50), icon: const Icon(Icons.add)),
                ]),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Normaliser le volume'),
                  value: _s.pset['normalize'] == true,
                  onChanged: (v) {
                    put('normalize', v);
                    _applyProps(_localFile);
                  },
                ),
                const SizedBox(height: 6),
                Row(children: [
                  TextButton(
                    onPressed: () {
                      for (final k in ['brightness', 'contrast', 'saturation', 'sharpness', 'av_delay']) {
                        _s.pset[k] = 0;
                      }
                      _s.pset['aspect'] = 'auto';
                      _s.save();
                      setSt(() {});
                      _applyLive();
                    },
                    child: const Text('Réinitialiser'),
                  ),
                  const Spacer(),
                  FilledButton(onPressed: () => Navigator.pop(c), child: const Text('Fermer')),
                ]),
              ]),
            ),
          ),
        );
      }),
    );
  }

  Future<Directory> _cacheDir() async {
    final d = Directory('${_s.dataDir.path}/tampon');
    await d.create(recursive: true);
    return d;
  }

  String get _bufText {
    if (_localFile) return '✓ Fichier téléchargé (hors ligne)';
    if (_live || _s.bufferMin == 0 || _dur <= Duration.zero) return '';
    final ahead = _buf - _pos;
    if (_buf >= _dur - const Duration(seconds: 2)) return '⬇ Entièrement chargé';
    return ahead > Duration.zero ? "⬇ ${fmtMs(ahead.inMilliseconds)} d'avance" : '';
  }

  void _saveProgress() {
    if (_live || _dur <= Duration.zero || _pos <= Duration.zero) return;
    _s.saveProgress(_cur, _pos.inMilliseconds, _dur.inMilliseconds);
  }

  void _onEnded() {
    if (_endedHandled || _live) return;
    _endedHandled = true;
    if (_dur > Duration.zero) _s.saveProgress(_cur, _dur.inMilliseconds, _dur.inMilliseconds);
    if (_index < widget.items.length - 1) {
      Future.delayed(const Duration(milliseconds: 800), () {
        if (mounted) _open(_index + 1);
      });
    }
  }

  final FocusNode _playFocus = FocusNode();

  void _poke() {
    final wasHidden = !_showUi;
    setState(() => _showUi = true);
    // le panneau réapparaît : la télécommande est placée sur Lecture/Pause
    if (wasHidden) WidgetsBinding.instance.addPostFrameCallback((_) => _playFocus.requestFocus());
    _hideT?.cancel();
    _hideT = Timer(const Duration(seconds: 6), () {
      if (mounted && _playing && !_showList) {
        setState(() => _showUi = false);
        // panneau caché : la télécommande revient au lecteur (← → pour se déplacer, OK pour pause)
        _focus.requestFocus();
      }
    });
  }

  // Déplacement dans la vidéo : les appuis rapprochés s'additionnent (la position du lecteur arrive en retard),
  // et un bandeau au centre indique le saut et l'heure d'arrivée.
  Duration? _seekTo;
  DateTime _seekAt = DateTime(0);
  String _osd = '';
  Timer? _osdT, _seekT;
  int _osdSum = 0;

  void _seekRel(int secs, {bool showUi = true}) {
    if (_live || _dur <= Duration.zero) return;
    final now = DateTime.now();
    final chain = _seekTo != null && now.difference(_seekAt) < const Duration(milliseconds: 1500);
    var t = (chain ? _seekTo! : _pos) + Duration(seconds: secs);
    if (t < Duration.zero) t = Duration.zero;
    if (t > _dur - const Duration(seconds: 3)) t = _dur - const Duration(seconds: 3);
    _osdSum = chain ? _osdSum + secs : secs;
    _seekTo = t;
    _seekAt = now;
    // le vrai saut est envoyé quand les appuis s'arrêtent (pas de rafale de requêtes au serveur)
    _seekT?.cancel();
    _seekT = Timer(const Duration(milliseconds: 350), () => _seek(_seekTo!));
    final a = _osdSum.abs();
    final amount = a >= 60 ? '${a ~/ 60} min${a % 60 > 0 ? ' ${a % 60} s' : ''}' : '$a s';
    setState(() => _osd = '${_osdSum < 0 ? '⏪  −' : '⏩  +'}$amount   →   ${fmtMs(t.inMilliseconds)}');
    _osdT?.cancel();
    _osdT = Timer(const Duration(milliseconds: 1600), () {
      if (mounted) setState(() => _osd = '');
    });
    if (showUi) _poke();
  }

  void _togglePause() {
    _playPause();
    setState(() => _osd = _playing ? '❚❚  Pause' : '▶  Lecture');
    _osdT?.cancel();
    _osdT = Timer(const Duration(milliseconds: 1200), () {
      if (mounted) setState(() => _osd = '');
    });
    _poke();
  }

  /// Pas de saut selon la durée d'appui (flèche maintenue) : 10 s, puis 30 s, puis 1 min, puis 10 min.
  int _holdStep(KeyEvent e) {
    if (e is! KeyRepeatEvent) {
      _repeats = 0;
      return 10;
    }
    _repeats++;
    return _repeats < 6 ? 10 : _repeats < 14 ? 30 : _repeats < 26 ? 60 : 600;
  }

  int _repeats = 0;

  void _prev() {
    if (_index > 0) _open(_index - 1);
  }

  void _next() {
    if (_index < widget.items.length - 1) _open(_index + 1);
  }

  KeyEventResult _onKey(FocusNode n, KeyEvent e) {
    if (e is! KeyDownEvent && e is! KeyRepeatEvent) return KeyEventResult.ignored;
    final k = e.logicalKey;
    if (isDesktop && e is KeyDownEvent && k == LogicalKeyboardKey.keyF) {
      Desktop.toggleFullScreen();
      return KeyEventResult.handled;
    }
    if (!_showUi && k != LogicalKeyboardKey.goBack && k != LogicalKeyboardKey.escape) {
      if (_live && (k == LogicalKeyboardKey.arrowUp || k == LogicalKeyboardKey.channelUp)) {
        _prev();
        return KeyEventResult.handled;
      }
      if (_live && (k == LogicalKeyboardKey.arrowDown || k == LogicalKeyboardKey.channelDown)) {
        _next();
        return KeyEventResult.handled;
      }
      // commandes sans afficher le panneau : ← → reculer / avancer (maintenir = sauts plus grands), OK = pause
      if (!_live && k == LogicalKeyboardKey.arrowLeft) {
        _seekRel(-_holdStep(e), showUi: false);
        return KeyEventResult.handled;
      }
      if (!_live && k == LogicalKeyboardKey.arrowRight) {
        _seekRel(_holdStep(e), showUi: false);
        return KeyEventResult.handled;
      }
      if (!_live && e is KeyDownEvent &&
          (k == LogicalKeyboardKey.select || k == LogicalKeyboardKey.enter || k == LogicalKeyboardKey.numpadEnter ||
              k == LogicalKeyboardKey.gameButtonA)) {
        _togglePause();
        return KeyEventResult.handled;
      }
      _poke();
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.mediaPlayPause || k == LogicalKeyboardKey.space ||
        k == LogicalKeyboardKey.mediaPlay || k == LogicalKeyboardKey.mediaPause) {
      _togglePause();
      return KeyEventResult.handled;
    }
    if (!_live && (k == LogicalKeyboardKey.mediaFastForward || k == LogicalKeyboardKey.mediaRewind)) {
      _seekRel(k == LogicalKeyboardKey.mediaRewind ? -30 : 30);
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.channelUp) {
      _prev();
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.info || k == LogicalKeyboardKey.keyI) {
      setState(() => _showDiag = !_showDiag);
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.channelDown) {
      _next();
      return KeyEventResult.handled;
    }
    _poke();
    return KeyEventResult.ignored;
  }

  Future<void> _pickTrackExo(bool audio) async {
    final c = _exo!;
    List<ExoTrack> all = const [];
    try {
      all = await c.tracks();
    } catch (_) {}
    if (!mounted) return;
    final list = all.where((t) => t.audio == audio).toList();
    final anySel = list.any((t) => t.selected);
    await showModalBottomSheet(
      context: context,
      backgroundColor: kPanel,
      builder: (bc) => SafeArea(
        child: ListView(shrinkWrap: true, children: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text(audio ? 'Langue audio' : 'Sous-titres', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
          ),
          if (!audio)
            ListTile(
              autofocus: !anySel,
              selected: !anySel,
              selectedColor: kAccent,
              title: const Text('Désactivés'),
              onTap: () {
                c.textOff();
                Navigator.pop(bc);
              },
            ),
          if (list.isEmpty) ListTile(title: Text(audio ? 'Une seule piste audio' : 'Aucun sous-titre dans ce fichier')),
          for (final t in list)
            ListTile(
              autofocus: t.selected,
              selected: t.selected,
              enabled: t.supported,
              selectedColor: kAccent,
              title: Text(_exoTrackName(t)),
              subtitle: t.supported ? null : const Text('non lisible par cet appareil'),
              onTap: () {
                c.select(t);
                Navigator.pop(bc);
              },
            ),
        ]),
      ),
    );
  }

  String _exoTrackName(ExoTrack t) {
    const names = {
      'fr': 'Français', 'fre': 'Français', 'fra': 'Français', 'en': 'Anglais', 'eng': 'Anglais', 'es': 'Espagnol',
      'spa': 'Espagnol', 'de': 'Allemand', 'ger': 'Allemand', 'deu': 'Allemand', 'it': 'Italien', 'ita': 'Italien',
      'pt': 'Portugais', 'por': 'Portugais', 'ar': 'Arabe', 'ara': 'Arabe', 'nl': 'Néerlandais', 'dut': 'Néerlandais',
      'ja': 'Japonais', 'jpn': 'Japonais', 'tr': 'Turc', 'tur': 'Turc',
    };
    final lang = names[t.lang.toLowerCase()] ?? t.lang;
    final ch = t.channels == 6 ? '5.1' : t.channels == 8 ? '7.1' : t.channels == 2 ? 'stéréo' : '';
    final codec = t.codec.split('/').last.toUpperCase().replaceAll('X-', '');
    final parts = [
      if (t.label.isNotEmpty) t.label,
      if (lang.isNotEmpty && !t.label.toLowerCase().contains(lang.toLowerCase())) lang,
      if (t.audio && ch.isNotEmpty) ch,
      if (codec.isNotEmpty) codec,
      if (t.forced) 'forcés',
    ];
    return parts.isEmpty ? 'Piste ${t.i + 1}' : parts.join(' · ');
  }

  Future<void> _pickTrack(bool audio) async {
    if (_exo != null) return _pickTrackExo(audio);
    final tracks = _player.state.tracks;
    final cur = _player.state.track;
    final list = audio ? tracks.audio : tracks.subtitle;
    await showModalBottomSheet(
      context: context,
      backgroundColor: kPanel,
      builder: (c) => SafeArea(
        child: ListView(shrinkWrap: true, children: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text(audio ? 'Langue audio' : 'Sous-titres', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
          ),
          for (final t in list)
            ListTile(
              selected: audio ? t == cur.audio : t == cur.subtitle,
              selectedColor: kAccent,
              title: Text(_trackName(t)),
              onTap: () {
                if (t is AudioTrack) _player.setAudioTrack(t);
                if (t is SubtitleTrack) _player.setSubtitleTrack(t);
                Navigator.pop(c);
              },
            ),
        ]),
      ),
    );
  }

  String _trackName(dynamic t) {
    final id = '${t.id}';
    if (id == 'auto') return 'Automatique';
    if (id == 'no') return 'Désactivés';
    final parts = ['${t.title ?? ''}', '${t.language ?? ''}'].where((e) => e.isNotEmpty && e != 'null').toList();
    return parts.isEmpty ? 'Piste $id' : parts.join(' · ');
  }

  @override
  void dispose() {
    _saveProgress();
    _hideT?.cancel();
    _osdT?.cancel();
    _seekT?.cancel();
    _playFocus.dispose();
    _saveT?.cancel();
    _errT?.cancel();
    _dogT?.cancel();
    _s.playing = false;
    _s.diag = null;
    for (final s in _subs) {
      s.cancel();
    }
    unawaited(_closeExo());
    _player.dispose();
    _focus.dispose();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    if (isDesktop && !_wasFullScreen) Desktop.setFullScreen(false);
    WidgetsBinding.instance.addPostFrameCallback((_) => _s.touch());
    super.dispose();
  }

  Widget _btn(IconData icon, VoidCallback? onTap, {double size = 30, String? tip}) => IconButton(
        tooltip: tip,
        iconSize: size,
        color: Colors.white,
        disabledColor: Colors.white24,
        focusColor: kAccent.withValues(alpha: .35),
        onPressed: onTap == null
            ? null
            : () {
                onTap();
                _poke();
              },
        icon: Icon(icon),
      );

  @override
  Widget build(BuildContext context) {
    final it = _cur;
    final s = it.series;
    final title = it.name;
    final subtitle = _status.isNotEmpty
        ? _status
        : _epg.isNotEmpty ? _epg : (s != null ? 'Saison ${s['season']} · Épisode ${s['num']}' : prettyGroup(it.group));
    final durMs = _dur.inMilliseconds;
    final posMs = _pos.inMilliseconds < 0 ? 0 : (_pos.inMilliseconds > durMs && durMs > 0 ? durMs : _pos.inMilliseconds);
    return Focus(
      focusNode: _focus,
      autofocus: true,
      onKeyEvent: _onKey,
      child: Scaffold(
        backgroundColor: Colors.black,
        body: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => _showUi ? setState(() => _showUi = false) : _poke(),
          onDoubleTapDown: (d) {
            // souris : double-clic = plein écran, comme dans les lecteurs vidéo d'ordinateur
            if (isDesktop && d.kind == PointerDeviceKind.mouse) {
              Desktop.toggleFullScreen();
              return;
            }
            if (_live) return;
            final w = MediaQuery.sizeOf(context).width;
            _seekRel(d.localPosition.dx < w / 2 ? -10 : 10);
          },
          child: Stack(fit: StackFit.expand, children: [
            if (_exo != null)
              // la vue vidéo native ne doit jamais prendre la télécommande (sinon on reste bloqué dans l'image)
              ExcludeFocus(child: ExoVideo(ctl: _exo!))
            else
              Video(controller: _ctrl, controls: NoVideoControls, fill: Colors.black),
            if (_buffering && _error.isEmpty) Center(child: CircularProgressIndicator(color: kAccent)),
            if (_osd.isNotEmpty)
              Align(
                alignment: const Alignment(0, -.55),
                child: IgnorePointer(
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 12),
                    decoration: BoxDecoration(color: const Color(0xCC0B0E14), borderRadius: BorderRadius.circular(14)),
                    child: Text(_osd, style: const TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w800)),
                  ),
                ),
              ),
            if (_error.isNotEmpty)
              Center(
                child: Container(
                  padding: const EdgeInsets.all(16),
                  margin: const EdgeInsets.all(30),
                  decoration: BoxDecoration(color: const Color(0xCC161A23), borderRadius: BorderRadius.circular(12)),
                  child: Text('⚠  Impossible de lire ce flux.\n$_error', textAlign: TextAlign.center),
                ),
              ),
            AnimatedOpacity(
              opacity: _showUi ? 1 : 0,
              duration: const Duration(milliseconds: 220),
              child: IgnorePointer(
                ignoring: !_showUi,
                child: ExcludeFocus(
                excluding: !_showUi,
                child: Stack(fit: StackFit.expand, children: [
                  const DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter, end: Alignment.bottomCenter,
                        colors: [Color(0xCC000000), Color(0x00000000), Color(0x00000000), Color(0xDD000000)],
                        stops: [0, .25, .65, 1],
                      ),
                    ),
                  ),
                  SafeArea(
                    child: Column(children: [
                      Row(children: [
                        _btn(Icons.arrow_back, () => Navigator.of(context).maybePop(), size: 26, tip: 'Retour'),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text(title, maxLines: 1, overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                            Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: kMuted, fontSize: 13)),
                          ]),
                        ),
                        if (_live) const Padding(padding: EdgeInsets.symmetric(horizontal: 8), child: Text('● EN DIRECT',
                            style: TextStyle(color: Color(0xFFFF4D5E), fontWeight: FontWeight.w900, fontSize: 12))),
                        if (widget.items.length > 1)
                          _btn(Icons.list, () => setState(() => _showList = !_showList), size: 26,
                              tip: _live ? 'Chaînes' : 'Épisodes'),
                      ]),
                      const Spacer(),
                      Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                        _btn(Icons.skip_previous, _index > 0 ? _prev : null, size: 34, tip: 'Précédent'),
                        if (!_live) _btn(Icons.replay_10, () => _seekRel(-10), size: 34, tip: 'Reculer de 10 s'),
                        const SizedBox(width: 10),
                        Container(
                          decoration: const BoxDecoration(color: Colors.white, shape: BoxShape.circle),
                          child: IconButton(
                            autofocus: true,
                            focusNode: _playFocus,
                            iconSize: 38,
                            color: kBg,
                            onPressed: _togglePause,
                            icon: Icon(_playing ? Icons.pause : Icons.play_arrow),
                          ),
                        ),
                        const SizedBox(width: 10),
                        if (!_live) _btn(Icons.forward_10, () => _seekRel(10), size: 34, tip: 'Avancer de 10 s'),
                        _btn(Icons.skip_next, _index < widget.items.length - 1 ? _next : null, size: 34, tip: 'Suivant'),
                      ]),
                      const Spacer(),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        child: Row(children: [
                          if (!_live && durMs > 0) ...[
                            Text(fmtMs(_dragValue?.toInt() ?? posMs), style: const TextStyle(fontSize: 12)),
                            Expanded(
                              child: ExcludeFocus(
                                child: SliderTheme(
                                data: SliderTheme.of(context).copyWith(
                                  activeTrackColor: kAccent, inactiveTrackColor: Colors.white24, thumbColor: Colors.white,
                                  trackHeight: 3, overlayShape: SliderComponentShape.noOverlay,
                                ),
                                child: Slider(
                                  min: 0,
                                  max: durMs.toDouble(),
                                  value: clampD(_dragValue ?? posMs.toDouble(), 0, durMs.toDouble()),
                                  onChanged: (v) => setState(() => _dragValue = v),
                                  onChangeEnd: (v) {
                                    _seek(Duration(milliseconds: v.toInt()));
                                    setState(() => _dragValue = null);
                                    _poke();
                                  },
                                ),
                              ),
                              ),
                            ),
                            Text(fmtMs(durMs), style: const TextStyle(fontSize: 12)),
                          ] else
                            const Spacer(),
                          if (_bufText.isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 8),
                              child: Text(_bufText, style: const TextStyle(color: Color(0xFFB9C6DA), fontSize: 12, fontWeight: FontWeight.w600)),
                            ),
                          if (_live)
                            TextButton.icon(
                              onPressed: () {
                                _pickQuality();
                                _poke();
                              },
                              icon: const Icon(Icons.hd_outlined, color: Colors.white),
                              label: Text(
                                  (kQLabels[_variants.isEmpty ? 0 : _variants[_vidx].q] ?? '').isEmpty
                                      ? 'Qualité'
                                      : kQLabels[_variants[_vidx].q]!,
                                  style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
                            ),
                          _btn(Icons.audiotrack, () => _pickTrack(true), size: 24, tip: 'Audio'),
                          _btn(Icons.subtitles, () => _pickTrack(false), size: 24, tip: 'Sous-titres'),
                          _btn(Icons.tune, _tune, size: 24, tip: 'Image et son'),
                          _btn(Icons.insights, () => setState(() => _showDiag = !_showDiag), size: 24, tip: 'Diagnostic'),
                          if (isDesktop)
                            _btn(Desktop.isFullScreen ? Icons.fullscreen_exit : Icons.fullscreen, () {
                              Desktop.toggleFullScreen();
                              setState(() {});
                            }, size: 24, tip: 'Plein écran (F)'),
                        ]),
                      ),
                      const SizedBox(height: 6),
                    ]),
                  ),
                ]),
                ),
              ),
            ),
            if (_showDiag)
              Positioned(
                left: 12, top: 70,
                child: IgnorePointer(
                  child: Container(
                    width: 330,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(color: const Color(0xD90B0E14), borderRadius: BorderRadius.circular(12)),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      const Text('Diagnostic', style: TextStyle(fontWeight: FontWeight.w800)),
                      const SizedBox(height: 6),
                      for (final e in _diagData().entries)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 1),
                          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            SizedBox(width: 120, child: Text(e.key, style: TextStyle(color: kMuted, fontSize: 11.5))),
                            Expanded(child: Text('${e.value}', style: const TextStyle(fontSize: 11.5))),
                          ]),
                        ),
                    ]),
                  ),
                ),
              ),
            if (_showList)
              Positioned(
                right: 0, top: 0, bottom: 0,
                width: 320,
                child: Container(
                  color: const Color(0xEE0B0C10),
                  child: SafeArea(
                    left: false,
                    child: ListView.builder(
                      itemCount: widget.items.length,
                      itemBuilder: (c, i) => ListTile(
                        autofocus: i == _index,
                        selected: i == _index,
                        selectedColor: kAccent,
                        title: Text(widget.items[i].name, maxLines: 1, overflow: TextOverflow.ellipsis),
                        onTap: () {
                          setState(() => _showList = false);
                          _open(i);
                        },
                      ),
                    ),
                  ),
                ),
              ),
          ]),
        ),
      ),
    );
  }
}
