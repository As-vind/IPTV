package __PKG__

// Lecteur vidéo natif (ExoPlayer / Media3) affiché dans l'interface Flutter.
// L'image va directement de la puce vidéo à l'écran (SurfaceView) : 4K, HDR et Dolby Vision fluides.
// Sous-titres intégrés (SRT, ASS, PGS, WebVTT…) dessinés par ExoPlayer, pistes audio / sous-titres au choix.

import android.content.Context
import android.graphics.Color
import android.os.Handler
import android.os.Looper
import android.view.View
import android.view.ViewGroup
import androidx.annotation.OptIn
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.MimeTypes
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.TrackSelectionOverride
import androidx.media3.common.Tracks
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DefaultDataSource
import androidx.media3.datasource.DefaultHttpDataSource
import androidx.media3.exoplayer.DefaultLoadControl
import androidx.media3.exoplayer.DefaultRenderersFactory
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import androidx.media3.ui.AspectRatioFrameLayout
import androidx.media3.ui.CaptionStyleCompat
import androidx.media3.ui.PlayerView
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMessageCodec
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory

class ExoFactory(private val messenger: BinaryMessenger) : PlatformViewFactory(StandardMessageCodec.INSTANCE) {
    override fun create(context: Context, viewId: Int, args: Any?): PlatformView = ExoPlatformView(context, viewId, messenger)
}

@OptIn(UnstableApi::class)
class ExoPlatformView(private val ctx: Context, id: Int, messenger: BinaryMessenger) :
    PlatformView, MethodChannel.MethodCallHandler {
    private val channel = MethodChannel(messenger, "asvind/exo_$id")
    private val view = PlayerView(ctx)
    private val handler = Handler(Looper.getMainLooper())
    private var player: ExoPlayer? = null
    private var unsupportedSent = false
    private val tick = object : Runnable {
        override fun run() {
            sendState()
            handler.postDelayed(this, 250)
        }
    }

    init {
        view.useController = false
        view.setShutterBackgroundColor(Color.BLACK)
        view.setBackgroundColor(Color.BLACK)
        view.resizeMode = AspectRatioFrameLayout.RESIZE_MODE_FIT
        // la télécommande reste à l'interface Flutter (jamais de focus dans la vidéo)
        view.isFocusable = false
        view.isFocusableInTouchMode = false
        view.descendantFocusability = ViewGroup.FOCUS_BLOCK_DESCENDANTS
        view.subtitleView?.setStyle(
            CaptionStyleCompat(Color.WHITE, Color.TRANSPARENT, Color.TRANSPARENT,
                CaptionStyleCompat.EDGE_TYPE_OUTLINE, Color.BLACK, null))
        view.subtitleView?.setFractionalTextSize(0.0533f * 1.15f)
        channel.setMethodCallHandler(this)
    }

    override fun getView(): View = view

    override fun dispose() {
        handler.removeCallbacks(tick)
        channel.setMethodCallHandler(null)
        view.player = null
        player?.release()
        player = null
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        try {
            when (call.method) {
                "open" -> { open(call); result.success(null) }
                "play" -> { player?.play(); sendState(); result.success(null) }
                "pause" -> { player?.pause(); sendState(); result.success(null) }
                "seek" -> { player?.seekTo((call.argument<Number>("ms") ?: 0).toLong()); sendState(); result.success(null) }
                "stop" -> { player?.stop(); result.success(null) }
                "tracks" -> result.success(tracks())
                "select" -> { select(call); result.success(null) }
                "textOff" -> {
                    player?.let { p ->
                        p.trackSelectionParameters = p.trackSelectionParameters.buildUpon()
                            .setTrackTypeDisabled(C.TRACK_TYPE_TEXT, true).build()
                    }
                    result.success(null)
                }
                "resize" -> {
                    view.resizeMode = when (call.argument<String>("mode")) {
                        "fill" -> AspectRatioFrameLayout.RESIZE_MODE_ZOOM
                        "stretch" -> AspectRatioFrameLayout.RESIZE_MODE_FILL
                        else -> AspectRatioFrameLayout.RESIZE_MODE_FIT
                    }
                    result.success(null)
                }
                "subSize" -> {
                    val f = (call.argument<Number>("scale") ?: 1.0).toFloat()
                    view.subtitleView?.setFractionalTextSize(0.0533f * f)
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        } catch (e: Throwable) {
            result.error("exo", e.message ?: e.toString(), null)
        }
    }

    private fun open(call: MethodCall) {
        val url = call.argument<String>("url") ?: return
        val headers = HashMap(call.argument<Map<String, String>>("headers") ?: emptyMap())
        val start = (call.argument<Number>("start") ?: 0).toLong()
        val aLang = call.argument<String>("aLang")
        val sLang = call.argument<String>("sLang")
        val bufSec = (call.argument<Number>("bufferSec") ?: 50).toInt().coerceIn(15, 600)
        // plafond en mémoire : en 4K à fort débit, quelques dizaines de secondes pèsent déjà des centaines de Mo
        val maxMb = (call.argument<Number>("maxMb") ?: 160).toInt().coerceIn(48, 512)
        handler.removeCallbacks(tick)
        player?.release()
        unsupportedSent = false

        val ua = headers.remove("User-Agent") ?: "Mozilla/5.0"
        val http = DefaultHttpDataSource.Factory()
            .setUserAgent(ua)
            .setDefaultRequestProperties(headers)
            .setAllowCrossProtocolRedirects(true)
            .setConnectTimeoutMs(20000)
            .setReadTimeoutMs(30000)
        val data = DefaultDataSource.Factory(ctx, http)
        val renderers = DefaultRenderersFactory(ctx).setEnableDecoderFallback(true)
        val load = DefaultLoadControl.Builder()
            .setBufferDurationsMs(15000, bufSec * 1000, 2000, 4000)
            .setTargetBufferBytes(maxMb * 1024 * 1024)
            .setPrioritizeTimeOverSizeThresholds(false)
            .setBackBuffer(30000, true)
            .build()
        val p = ExoPlayer.Builder(ctx, renderers)
            .setMediaSourceFactory(DefaultMediaSourceFactory(data))
            .setLoadControl(load)
            // son de film : pause si une autre appli prend le son, ou si le casque / l'enceinte se déconnecte
            .setAudioAttributes(AudioAttributes.Builder()
                .setUsage(C.USAGE_MEDIA).setContentType(C.AUDIO_CONTENT_TYPE_MOVIE).build(), true)
            .setHandleAudioBecomingNoisy(true)
            .build()
        val params = p.trackSelectionParameters.buildUpon()
        if (!aLang.isNullOrEmpty()) params.setPreferredAudioLanguage(aLang)
        if (sLang.isNullOrEmpty()) {
            params.setTrackTypeDisabled(C.TRACK_TYPE_TEXT, true)
        } else {
            params.setTrackTypeDisabled(C.TRACK_TYPE_TEXT, false).setPreferredTextLanguage(sLang)
        }
        p.trackSelectionParameters = params.build()
        p.addListener(object : Player.Listener {
            override fun onPlayerError(error: PlaybackException) {
                channel.invokeMethod("error", "${error.errorCodeName} : ${error.message ?: ""}")
            }
            override fun onTracksChanged(tracks: Tracks) {
                checkSupport(tracks)
                channel.invokeMethod("tracks", null)
            }
        })
        view.player = p
        player = p
        val item = MediaItem.Builder().setUri(url)
        val low = url.lowercase()
        if (low.contains(".m3u8")) item.setMimeType(MimeTypes.APPLICATION_M3U8)
        if (low.contains(".mpd")) item.setMimeType(MimeTypes.APPLICATION_MPD)
        p.setMediaItem(item.build(), start)
        p.playWhenReady = true
        p.prepare()
        handler.post(tick)
    }

    /// Image ou son illisibles par cet appareil (ex. son DTS sans décodeur) : Flutter repasse sur mpv.
    private fun checkSupport(tracks: Tracks) {
        if (unsupportedSent || tracks.groups.isEmpty()) return
        fun bad(type: Int): Boolean {
            val g = tracks.groups.filter { it.type == type }
            return g.isNotEmpty() && g.none { it.isSupported }
        }
        val why = when {
            bad(C.TRACK_TYPE_VIDEO) -> "image"
            bad(C.TRACK_TYPE_AUDIO) -> "son"
            else -> null
        }
        if (why != null) {
            unsupportedSent = true
            channel.invokeMethod("unsupported", why)
        }
    }

    private fun tracks(): List<Map<String, Any?>> {
        val p = player ?: return emptyList()
        val out = ArrayList<Map<String, Any?>>()
        p.currentTracks.groups.forEachIndexed { gi, g ->
            if (g.type != C.TRACK_TYPE_AUDIO && g.type != C.TRACK_TYPE_TEXT) return@forEachIndexed
            for (i in 0 until g.length) {
                val f = g.getTrackFormat(i)
                out.add(mapOf(
                    "type" to if (g.type == C.TRACK_TYPE_AUDIO) "audio" else "text",
                    "g" to gi, "i" to i,
                    "lang" to (f.language ?: ""), "label" to (f.label ?: ""),
                    "codec" to (f.sampleMimeType ?: f.codecs ?: ""),
                    "ch" to f.channelCount,
                    "forced" to ((f.selectionFlags and C.SELECTION_FLAG_FORCED) != 0),
                    "sel" to g.isTrackSelected(i), "ok" to g.isTrackSupported(i)))
            }
        }
        return out
    }

    private fun select(call: MethodCall) {
        val p = player ?: return
        val gi = (call.argument<Number>("g") ?: 0).toInt()
        val i = (call.argument<Number>("i") ?: 0).toInt()
        val g = p.currentTracks.groups.getOrNull(gi) ?: return
        p.trackSelectionParameters = p.trackSelectionParameters.buildUpon()
            .setTrackTypeDisabled(g.type, false)
            .setOverrideForType(TrackSelectionOverride(g.mediaTrackGroup, i))
            .build()
    }

    private fun sendState() {
        val p = player ?: return
        val dur = p.duration
        val vf = p.videoFormat
        channel.invokeMethod("state", mapOf(
            "pos" to p.currentPosition,
            "dur" to if (dur == C.TIME_UNSET) -1L else dur,
            "buf" to p.bufferedPosition,
            "playing" to p.isPlaying, "want" to p.playWhenReady,
            "buffering" to (p.playbackState == Player.STATE_BUFFERING || p.playbackState == Player.STATE_IDLE),
            "ended" to (p.playbackState == Player.STATE_ENDED),
            "w" to (vf?.width ?: 0), "h" to (vf?.height ?: 0),
            "codec" to (vf?.sampleMimeType ?: ""),
            "fps" to (vf?.frameRate ?: 0f).toDouble(),
            "hdr" to (vf?.colorInfo?.colorTransfer == C.COLOR_TRANSFER_ST2084 || vf?.colorInfo?.colorTransfer == C.COLOR_TRANSFER_HLG),
            "drops" to 0))
    }
}
