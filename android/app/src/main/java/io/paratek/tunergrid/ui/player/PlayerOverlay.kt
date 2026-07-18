package io.paratek.tunergrid.ui.player

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.focusable
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.tv.material3.Text
import io.paratek.tunergrid.data.model.Channel
import io.paratek.tunergrid.data.remote.DispatcharrClient
import io.paratek.tunergrid.ui.components.LoadingView
import io.paratek.tunergrid.ui.guide.ChannelVisuals
import io.paratek.tunergrid.ui.theme.Tv
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import okhttp3.HttpUrl
import org.videolan.libvlc.util.VLCVideoLayout

private const val MAX_STARTUP_RETRIES = 2

/**
 * Full-screen libVLC player. D-pad up/down change channel (wrapping), Back
 * returns to the guide. Mirrors the channel navigation + startup-retry behavior
 * of the Apple `VLCPlayerViewController`.
 */
@Composable
fun PlayerOverlay(
    channels: List<Channel>,
    initialChannel: Channel,
    serverUrl: HttpUrl,
    client: DispatcharrClient,
    modifier: Modifier = Modifier,
    onBackToGuide: () -> Unit,
) {
    if (channels.isEmpty()) return
    val context = androidx.compose.ui.platform.LocalContext.current
    val scope = rememberCoroutineScope()

    var index by remember {
        mutableIntStateOf(channels.indexOfFirst { it.id == initialChannel.id }.coerceAtLeast(0))
    }
    var state by remember { mutableStateOf(PlaybackEvent.Opening) }
    var hasStarted by remember { mutableStateOf(false) }
    var attempts by remember { mutableIntStateOf(0) }
    var hudVisible by remember { mutableStateOf(true) }

    val controller = remember { VlcPlayerController(context) }
    val videoLayout = remember { VLCVideoLayout(context) }
    val focusRequester = remember { FocusRequester() }

    fun startPlayback(i: Int) {
        hasStarted = false
        state = PlaybackEvent.Opening
        val channel = channels[i]
        controller.play(client.tsStreamUrl(channel.uuid, serverUrl).toString())
    }

    // Reassigned each recomposition so the callback captures the current index.
    controller.onEvent = onEvent@{ event ->
        when (event) {
            PlaybackEvent.Playing -> {
                hasStarted = true
                attempts = 0
                state = PlaybackEvent.Playing
            }
            PlaybackEvent.Opening, PlaybackEvent.Buffering ->
                if (!hasStarted) state = event
            PlaybackEvent.Ended -> state = PlaybackEvent.Ended
            PlaybackEvent.Error -> {
                if (!hasStarted && attempts < MAX_STARTUP_RETRIES) {
                    attempts += 1
                    val retry = attempts
                    scope.launch {
                        delay(retry * 1000L)
                        if (!hasStarted) startPlayback(index)
                    }
                } else {
                    state = PlaybackEvent.Error
                }
            }
        }
    }

    DisposableEffect(Unit) {
        controller.attach(videoLayout)
        onDispose { controller.release() }
    }

    // (Re)tune whenever the channel index changes.
    LaunchedEffect(index) {
        attempts = 0
        startPlayback(index)
        hudVisible = true
        delay(3500)
        hudVisible = false
    }

    LaunchedEffect(Unit) { runCatching { focusRequester.requestFocus() } }

    BackHandler { onBackToGuide() }

    Box(
        modifier
            .background(Color.Black)
            .focusRequester(focusRequester)
            .focusable()
            .onPreviewKeyEvent { e ->
                if (e.type != KeyEventType.KeyDown) return@onPreviewKeyEvent false
                val count = channels.size
                when (e.key) {
                    Key.DirectionUp -> {
                        index = (index - 1 + count) % count
                        true
                    }
                    Key.DirectionDown -> {
                        index = (index + 1) % count
                        true
                    }
                    // Swallow the remaining D-pad keys so focus can't escape to
                    // the guide still composed behind the player.
                    Key.DirectionLeft, Key.DirectionRight,
                    Key.DirectionCenter, Key.Enter -> true
                    else -> false
                }
            },
    ) {
        AndroidView(factory = { videoLayout }, modifier = Modifier.fillMaxSize())

        if (!hasStarted && state != PlaybackEvent.Error) {
            LoadingView()
        }
        if (state == PlaybackEvent.Error) {
            Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                Text(text = "Unable to play this stream.", color = Color.White, fontSize = 28.sp)
            }
        }
        if (state == PlaybackEvent.Ended) {
            Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                Text(text = "Playback ended", color = Color.White, fontSize = 28.sp)
            }
        }

        if (hudVisible) {
            ChannelHud(
                channel = channels[index],
                modifier = Modifier.align(Alignment.BottomStart).padding(48.dp),
            )
        }
    }
}

@Composable
private fun ChannelHud(channel: Channel, modifier: Modifier = Modifier) {
    Row(
        modifier
            .clip(RoundedCornerShape(10.dp))
            .background(Tv.Bg.copy(alpha = 0.85f))
            .padding(horizontal = 24.dp, vertical = 16.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        channel.channelNumber?.let {
            Text(
                text = ChannelVisuals.numberLabel(it),
                color = Tv.Accent,
                fontSize = 26.sp,
                fontWeight = FontWeight.Bold,
            )
            androidx.compose.foundation.layout.Spacer(Modifier.padding(horizontal = 8.dp))
        }
        Text(text = channel.name, color = Tv.Ink, fontSize = 26.sp, fontWeight = FontWeight.SemiBold)
    }
}
