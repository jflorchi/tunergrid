package io.paratek.tunergrid.ui.guide

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsFocusedAsState
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEvent
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.nativeKeyCode
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import coil.compose.AsyncImage
import io.paratek.tunergrid.data.auth.AuthManager
import io.paratek.tunergrid.data.model.Channel
import io.paratek.tunergrid.data.remote.DispatcharrClient
import io.paratek.tunergrid.data.settings.SettingsManager
import io.paratek.tunergrid.ui.settings.SettingsOverlay
import io.paratek.tunergrid.domain.ChannelGuideRow
import io.paratek.tunergrid.domain.EpgSchedule
import io.paratek.tunergrid.domain.ProgramSlot
import io.paratek.tunergrid.ui.TimeFormatting
import io.paratek.tunergrid.ui.components.ErrorView
import io.paratek.tunergrid.ui.components.LoadingView
import io.paratek.tunergrid.ui.player.PlayerOverlay
import io.paratek.tunergrid.ui.theme.Tv
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import java.time.Instant

/**
 * True for the various "menu" buttons Android TV remotes emit — Compose's [Key.Menu]
 * plus the raw `KEYCODE_MENU` (82) and `KEYCODE_TV_CONTENTS_MENU` (256) some remotes send.
 */
private fun KeyEvent.isMenu(): Boolean =
    key == Key.Menu || key.nativeKeyCode == 82 || key.nativeKeyCode == 256

@Composable
fun GuideScreen(
    authManager: AuthManager,
    client: DispatcharrClient,
    settingsManager: SettingsManager,
    modifier: Modifier = Modifier,
) {
    val vm = remember { GuideViewModel(client, authManager) }
    val scope = rememberCoroutineScope()

    var now by remember { mutableStateOf(Instant.now()) }
    val windowStart = EpgSchedule.windowStart(now)
    val windowEnd = EpgSchedule.windowEnd(windowStart)

    var focusedSlot by remember { mutableStateOf<ProgramSlot?>(null) }
    var focusedChannelId by remember { mutableStateOf<Int?>(null) }
    var playing by remember { mutableStateOf<Channel?>(null) }
    var showSettings by remember { mutableStateOf(false) }

    // Clock/now ticker (also advances the "now" progress bar).
    LaunchedEffect(Unit) {
        while (true) {
            delay(30_000)
            now = Instant.now()
        }
    }
    // Reload whenever the 30-minute window bucket changes.
    LaunchedEffect(windowStart) { vm.load(windowStart, windowEnd) }

    Box(
        modifier
            .fillMaxSize()
            // Secondary shortcut: the remote's Menu button also toggles Display settings
            // (the primary path is the focusable "Text size" button, Up from the top row).
            // Only while the guide is on top — not over the player, which owns its keys.
            .onPreviewKeyEvent { event ->
                if (playing == null && event.type == KeyEventType.KeyDown && event.isMenu()) {
                    showSettings = !showSettings
                    true
                } else {
                    false
                }
            },
    ) {
        val rows = vm.snapshot.rows
        when {
            rows.isEmpty() && vm.isLoading -> LoadingView()
            rows.isEmpty() && vm.errorMessage != null ->
                ErrorView(message = vm.errorMessage!!) { scope.launch { vm.load(windowStart, windowEnd) } }
            else -> GuideContent(
                rows = rows,
                windowStart = windowStart,
                now = now,
                serverUrl = authManager.serverUrl,
                focusedSlot = focusedSlot,
                focusedChannelId = focusedChannelId,
                onFocus = { slot, channelId ->
                    focusedSlot = slot
                    focusedChannelId = channelId
                },
                onTune = { channel -> playing = channel },
                onOpenSettings = { showSettings = true },
            )
        }

        if (showSettings) {
            SettingsOverlay(
                settingsManager = settingsManager,
                onDismiss = { showSettings = false },
            )
        }

        val current = playing
        val serverUrl = authManager.serverUrl
        if (current != null && serverUrl != null) {
            PlayerOverlay(
                channels = vm.snapshot.channels,
                initialChannel = current,
                serverUrl = serverUrl,
                client = client,
                modifier = Modifier.fillMaxSize(),
                onBackToGuide = {
                    playing = null
                    now = Instant.now()
                },
            )
        }
    }
}

@Composable
private fun GuideContent(
    rows: List<ChannelGuideRow>,
    windowStart: Instant,
    now: Instant,
    serverUrl: okhttp3.HttpUrl?,
    focusedSlot: ProgramSlot?,
    focusedChannelId: Int?,
    onFocus: (ProgramSlot, Int) -> Unit,
    onTune: (Channel) -> Unit,
    onOpenSettings: () -> Unit,
) {
    val vScroll = rememberScrollState()
    val hScroll = rememberScrollState()

    // Header settings button, reachable by pressing Up from the top guide row.
    val settingsFocus = remember { FocusRequester() }

    // One FocusRequester per program tile, keyed by (channelId, slotId). All rows
    // are eagerly composed (verticalScroll isn't lazy), so every requester is
    // attached and safe to target from the key handler.
    val requesters = remember { mutableMapOf<Pair<Int, Long>, FocusRequester>() }
    fun requesterFor(channelId: Int, slotId: Long): FocusRequester =
        requesters.getOrPut(channelId to slotId) { FocusRequester() }
    fun focusTile(channelId: Int, slotId: Long) {
        runCatching { requesterFor(channelId, slotId).requestFocus() }
    }

    // Return focus from the header into the grid — to the tile the user was last on,
    // or the very first tile as a fallback.
    fun focusGuide() {
        val channelId = focusedChannelId
        val slotId = focusedSlot?.id
        if (channelId != null && slotId != null) {
            focusTile(channelId, slotId)
        } else {
            val first = rows.firstOrNull() ?: return
            val slot = first.slots.firstOrNull() ?: return
            focusTile(first.channel.id, slot.id)
        }
    }

    // The time column the user is on; preserved across vertical moves so up/down
    // lands on whatever program covers that instant in the next channel — instead
    // of Compose's spatial search, which skips full-width (single-tile) rows.
    var anchorTime by remember { mutableStateOf<Instant?>(null) }

    // Explicit D-pad handling. Returns true when the key is consumed. Center/Enter
    // fall through (return false) so the tile's clickable still tunes the channel.
    fun handleKey(rowIndex: Int, slotIndex: Int, event: KeyEvent): Boolean {
        if (event.type != KeyEventType.KeyDown) return false
        val row = rows[rowIndex]
        when (event.key) {
            Key.DirectionLeft -> {
                if (slotIndex <= 0) return false
                val target = row.slots[slotIndex - 1]
                anchorTime = target.start
                focusTile(row.channel.id, target.id)
                return true
            }
            Key.DirectionRight -> {
                if (slotIndex >= row.slots.lastIndex) return false
                val target = row.slots[slotIndex + 1]
                anchorTime = target.start
                focusTile(row.channel.id, target.id)
                return true
            }
            Key.DirectionUp, Key.DirectionDown -> {
                // Up from the top row jumps to the header settings button.
                if (event.key == Key.DirectionUp && rowIndex == 0) {
                    runCatching { settingsFocus.requestFocus() }
                    return true
                }
                val targetIndex = rowIndex + if (event.key == Key.DirectionUp) -1 else 1
                if (targetIndex !in rows.indices) return false
                val anchor = anchorTime ?: row.slots[slotIndex].start
                anchorTime = anchor
                val targetRow = rows[targetIndex]
                val target = targetRow.slots.firstOrNull { anchor >= it.start && anchor < it.end }
                    ?: targetRow.slots.firstOrNull() ?: return false
                focusTile(targetRow.channel.id, target.id)
                return true
            }
        }
        return false
    }

    // Focus the first tile once rows are available so the remote isn't "dead".
    LaunchedEffect(rows.firstOrNull()?.id) {
        val first = rows.firstOrNull() ?: return@LaunchedEffect
        val slot = first.slots.firstOrNull() ?: return@LaunchedEffect
        repeat(5) {
            if (runCatching { requesterFor(first.channel.id, slot.id).requestFocus() }.isSuccess) {
                return@LaunchedEffect
            }
            delay(50)
        }
    }

    Column(Modifier.fillMaxSize()) {
        DetailPane(
            focusedSlot = focusedSlot,
            now = now,
            settingsFocusRequester = settingsFocus,
            onOpenSettings = onOpenSettings,
            onLeaveToGuide = ::focusGuide,
        )

        Row(Modifier.fillMaxWidth().weight(1f)) {
            // Left channel rail (vertical scroll shared with the grid rows).
            Column(Modifier.width(Tv.RailWidth)) {
                Spacer(Modifier.height(Tv.TimeHeaderHeight))
                Column(Modifier.verticalScroll(vScroll)) {
                    rows.forEach { row ->
                        ChannelRailCell(
                            channel = row.channel,
                            focused = row.id == focusedChannelId,
                            serverUrl = serverUrl,
                        )
                        RowDivider(Modifier.width(Tv.RailWidth))
                    }
                }
            }

            // Program grid (horizontal scroll; rows share the vertical scroll).
            Column(Modifier.horizontalScroll(hScroll)) {
                TimelineHeader(windowStart)
                Column(Modifier.verticalScroll(vScroll)) {
                    rows.forEachIndexed { index, row ->
                        Spacer(Modifier.height(Tv.RowGap / 2))
                        ProgramRow(
                            row = row,
                            rowIndex = index,
                            now = now,
                            rowFocused = row.id == focusedChannelId,
                            onFocus = onFocus,
                            onTune = onTune,
                            requesterFor = ::requesterFor,
                            onKey = ::handleKey,
                        )
                        Spacer(Modifier.height(Tv.RowGap / 2))
                        RowDivider(Modifier.width(Tv.SlotWidth * EpgSchedule.TOTAL_SLOTS))
                    }
                }
            }
        }
    }
}

@Composable
private fun DetailPane(
    focusedSlot: ProgramSlot?,
    now: Instant,
    settingsFocusRequester: FocusRequester,
    onOpenSettings: () -> Unit,
    onLeaveToGuide: () -> Unit,
) {
    val timeRange = focusedSlot?.let { TimeFormatting.range(it.start, it.end) } ?: ""
    val description = focusedSlot?.description?.takeIf { it.isNotEmpty() }

    Column(
        Modifier
            .fillMaxWidth()
            // Fixed height so the info pane can't grow and crowd out guide rows.
            .height(Tv.DetailPaneHeight)
            .padding(start = 40.dp, end = 40.dp, top = 16.dp, bottom = 5.dp),
        verticalArrangement = Arrangement.spacedBy(2.dp),
    ) {
        // Brand + settings + clock
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
            androidx.tv.material3.Text("Tuner", color = Tv.Ink, fontSize = 20.sp, fontWeight = FontWeight.Bold)
            androidx.tv.material3.Text("Grid", color = Tv.Accent, fontSize = 20.sp, fontWeight = FontWeight.Bold)
            Spacer(Modifier.weight(1f))
            androidx.tv.material3.Text(
                text = TimeFormatting.clock(now),
                color = Tv.Ink3,
                fontSize = 15.sp,
                fontFamily = FontFamily.Monospace,
            )
            Spacer(Modifier.width(16.dp))
            // Focusable accessibility entry point: reachable by pressing Up from the top
            // guide row; Down returns to the grid; Center/Enter opens the size settings.
            SettingsButton(
                focusRequester = settingsFocusRequester,
                onOpen = onOpenSettings,
                onLeaveToGuide = onLeaveToGuide,
            )
        }

        // Breathing room between the brand and the program title.
        Spacer(Modifier.height(20.dp))

        androidx.tv.material3.Text(
            text = focusedSlot?.title ?: "No Program Selected",
            color = Tv.Ink,
            fontSize = 26.sp,
            fontWeight = FontWeight.Bold,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
        androidx.tv.material3.Text(
            text = timeRange,
            color = Tv.Ink3,
            fontSize = 13.sp,
            fontFamily = FontFamily.Monospace,
            maxLines = 1,
        )
        androidx.tv.material3.Text(
            text = description ?: "No description available",
            color = Tv.Ink2,
            fontSize = 14.sp,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
    }
}

@Composable
private fun SettingsButton(
    focusRequester: FocusRequester,
    onOpen: () -> Unit,
    onLeaveToGuide: () -> Unit,
) {
    val interaction = remember { MutableInteractionSource() }
    val focused by interaction.collectIsFocusedAsState()

    Box(
        Modifier
            .focusRequester(focusRequester)
            .onPreviewKeyEvent { event ->
                // Down drops back into the guide grid; the tile requesters own the
                // rest of navigation from there.
                if (event.type == KeyEventType.KeyDown && event.key == Key.DirectionDown) {
                    onLeaveToGuide()
                    true
                } else {
                    false
                }
            }
            // clickable makes the box focusable and handles Center/Enter to open.
            .clickable(interactionSource = interaction, indication = null) { onOpen() }
            .clip(RoundedCornerShape(6.dp))
            .background(if (focused) Tv.Accent.copy(alpha = 0.22f) else Tv.Panel2)
            .border(1.dp, if (focused) Tv.Accent else Tv.Line2, RoundedCornerShape(6.dp))
            .padding(6.dp),
        contentAlignment = Alignment.Center,
    ) {
        androidx.tv.material3.Text(
            text = "⚙",
            color = if (focused) Tv.Ink else Tv.Ink2,
            fontSize = 18.sp,
        )
    }
}

@Composable
private fun TimelineHeader(windowStart: Instant) {
    Row(
        Modifier
            .width(Tv.SlotWidth * EpgSchedule.TOTAL_SLOTS)
            .height(Tv.TimeHeaderHeight)
            .background(Tv.Bg),
    ) {
        // One label per hour (every two half-hour slots).
        for (i in 0 until EpgSchedule.TOTAL_SLOTS / 2) {
            val labelTime = windowStart.plusSeconds(i.toLong() * 2 * EpgSchedule.SLOT_MINUTES * 60)
            Box(
                Modifier.width(Tv.SlotWidth * 2).fillMaxHeight().padding(start = 14.dp),
                contentAlignment = Alignment.CenterStart,
            ) {
                androidx.tv.material3.Text(
                    text = TimeFormatting.header(labelTime),
                    color = Tv.Ink3,
                    fontSize = 14.sp,
                    fontFamily = FontFamily.Monospace,
                )
            }
        }
    }
}

@Composable
private fun ChannelRailCell(channel: Channel, focused: Boolean, serverUrl: okhttp3.HttpUrl?) {
    Column(
        Modifier
            .width(Tv.RailWidth)
            // Fill the whole row block (content + the inter-row gap) so the focus
            // highlight covers the padding too; content is inset to stay aligned
            // with the program grid rows.
            .height(Tv.RowHeight + Tv.RowGap)
            .background(if (focused) Tv.Panel2 else Tv.Bg)
            .padding(horizontal = 8.dp, vertical = Tv.RowGap / 2),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(3.dp),
    ) {
        // Logo takes the bulk of the cell, centered.
        Box(
            Modifier.fillMaxWidth().weight(1f),
            contentAlignment = Alignment.Center,
        ) {
            val logoId = channel.logoId
            if (logoId != null && serverUrl != null) {
                AsyncImage(
                    model = serverUrl.newBuilder().addPathSegments("api/channels/logos/$logoId/cache/").build().toString(),
                    contentDescription = channel.name,
                    modifier = Modifier.size(width = 72.dp, height = 35.dp),
                )
            } else {
                Monogram(channel)
            }
        }
        // Channel number, smaller, anchored at the bottom.
        androidx.tv.material3.Text(
            text = ChannelVisuals.railLabel(channel),
            color = if (focused) Tv.Ink else Tv.Ink3,
            fontSize = 11.sp,
            fontWeight = FontWeight.Bold,
            fontFamily = FontFamily.Monospace,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
    }
}

@Composable
private fun Monogram(channel: Channel) {
    Box(
        Modifier
            .size(width = 64.dp, height = 36.dp)
            .clip(RoundedCornerShape(6.dp))
            .background(ChannelVisuals.monogramColor(channel.name)),
        contentAlignment = Alignment.Center,
    ) {
        androidx.tv.material3.Text(
            text = ChannelVisuals.initials(channel.name),
            color = Color.White,
            fontSize = 14.sp,
            fontWeight = FontWeight.Black,
        )
    }
}

@Composable
private fun ProgramRow(
    row: ChannelGuideRow,
    rowIndex: Int,
    now: Instant,
    rowFocused: Boolean,
    onFocus: (ProgramSlot, Int) -> Unit,
    onTune: (Channel) -> Unit,
    requesterFor: (Int, Long) -> FocusRequester,
    onKey: (Int, Int, KeyEvent) -> Boolean,
) {
    Row(
        Modifier
            .width(Tv.SlotWidth * EpgSchedule.TOTAL_SLOTS)
            .height(Tv.RowHeight),
        horizontalArrangement = Arrangement.spacedBy(2.dp),
    ) {
        row.slots.forEachIndexed { index, slot ->
            ProgramTile(
                slot = slot,
                now = now,
                rowFocused = rowFocused,
                onFocus = { onFocus(slot, row.channel.id) },
                onTune = { onTune(row.channel) },
                focusRequester = requesterFor(row.channel.id, slot.id),
                onKey = { event -> onKey(rowIndex, index, event) },
            )
        }
    }
}

@Composable
private fun ProgramTile(
    slot: ProgramSlot,
    now: Instant,
    rowFocused: Boolean,
    onFocus: () -> Unit,
    onTune: () -> Unit,
    focusRequester: FocusRequester,
    onKey: (KeyEvent) -> Boolean,
) {
    val interaction = remember { MutableInteractionSource() }
    val focused by interaction.collectIsFocusedAsState()
    val isCurrent = !slot.isGap && slot.start <= now && now < slot.end

    val width = (slot.durationMinutes * Tv.DpPerMinute).dp.coerceAtLeast(72.dp)
    val bg = when {
        isCurrent -> Tv.Accent.copy(alpha = if (focused) 0.35f else if (rowFocused) 0.28f else 0.18f)
        slot.isGap -> if (focused) Tv.Panel2 else Tv.Panel
        // The whole selected row lightens to panel2, matching the tvOS guide.
        else -> if (focused || rowFocused) Tv.Panel2 else Tv.Panel
    }
    val borderColor = when {
        focused -> Tv.Accent
        isCurrent && rowFocused -> Tv.Accent.copy(alpha = 0.5f)
        else -> Tv.Line2
    }

    Column(
        Modifier
            .width(width)
            .fillMaxHeight()
            .focusRequester(focusRequester)
            .onFocusChanged { if (it.isFocused) onFocus() }
            .onPreviewKeyEvent(onKey)
            .clickable(interactionSource = interaction, indication = null) { onTune() }
            .clip(RoundedCornerShape(4.dp))
            .background(bg)
            .border(if (focused) 3.dp else 1.dp, borderColor, RoundedCornerShape(4.dp))
            .padding(horizontal = 14.dp, vertical = 3.dp),
        verticalArrangement = Arrangement.spacedBy(2.dp, Alignment.CenterVertically),
    ) {
        androidx.tv.material3.Text(
            text = slot.title,
            color = if (slot.isGap) Tv.Ink3 else Tv.Ink,
            fontSize = 12.sp,
            fontWeight = FontWeight.SemiBold,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
        // Sub-title/description, shown only on tiles wide enough to fit it (~19min,
        // matching the tvOS guide's 220px threshold).
        val description = slot.description?.takeIf { it.isNotEmpty() }
        if (!slot.isGap && description != null && width >= 130.dp) {
            androidx.tv.material3.Text(
                text = description,
                color = if (isCurrent) Tv.Ink.copy(alpha = 0.86f) else Tv.Ink2,
                fontSize = 9.sp,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
        }
        androidx.tv.material3.Text(
            text = TimeFormatting.range(slot.start, slot.end),
            color = Tv.Ink3,
            fontSize = 9.sp,
            fontFamily = FontFamily.Monospace,
            maxLines = 1,
        )
    }
}

@Composable
private fun RowDivider(modifier: Modifier = Modifier) {
    Box(modifier.height(0.5.dp).background(Tv.Line2.copy(alpha = 0.4f)))
}
