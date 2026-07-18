package io.paratek.tunergrid.ui.player

import android.content.Context
import android.net.Uri
import org.videolan.libvlc.LibVLC
import org.videolan.libvlc.Media
import org.videolan.libvlc.MediaPlayer
import org.videolan.libvlc.util.VLCVideoLayout

/** Coarse playback state surfaced to the UI. */
enum class PlaybackEvent { Opening, Buffering, Playing, Ended, Error }

/**
 * Wraps a single reused [LibVLC] + [MediaPlayer], mirroring the shared VLC
 * session in the Apple `PlayerView`. Media options are ported from
 * `VLCPlaybackConfiguration.mediaOptions()`.
 */
class VlcPlayerController(context: Context) {

    private val libVlc = LibVLC(
        context,
        arrayListOf("--no-drop-late-frames", "--no-skip-frames"),
    )
    private val mediaPlayer = MediaPlayer(libVlc)

    var onEvent: ((PlaybackEvent) -> Unit)? = null

    init {
        mediaPlayer.setEventListener { event ->
            when (event.type) {
                MediaPlayer.Event.Opening -> onEvent?.invoke(PlaybackEvent.Opening)
                MediaPlayer.Event.Buffering -> onEvent?.invoke(PlaybackEvent.Buffering)
                MediaPlayer.Event.Playing -> onEvent?.invoke(PlaybackEvent.Playing)
                MediaPlayer.Event.EndReached -> onEvent?.invoke(PlaybackEvent.Ended)
                MediaPlayer.Event.EncounteredError -> onEvent?.invoke(PlaybackEvent.Error)
            }
        }
    }

    fun attach(layout: VLCVideoLayout) {
        mediaPlayer.attachViews(layout, null, false, false)
    }

    fun play(url: String) {
        if (mediaPlayer.hasMedia()) {
            mediaPlayer.stop()
        }
        val media = Media(libVlc, Uri.parse(url)).apply {
            addOption(":network-caching=1500")
            addOption(":clock-jitter=0")
            addOption(":clock-synchro=0")
            addOption(":http-reconnect")
            addOption(":http-continuous")
        }
        mediaPlayer.media = media
        media.release()
        mediaPlayer.play()
    }

    fun release() {
        mediaPlayer.setEventListener(null)
        runCatching { mediaPlayer.stop() }
        runCatching { mediaPlayer.detachViews() }
        mediaPlayer.release()
        libVlc.release()
    }
}
