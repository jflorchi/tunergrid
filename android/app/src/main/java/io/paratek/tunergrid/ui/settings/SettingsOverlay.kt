package io.paratek.tunergrid.ui.settings

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.focusGroup
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.ExperimentalComposeUiApi
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusProperties
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.tv.material3.Button
import androidx.tv.material3.ButtonDefaults
import androidx.tv.material3.Text
import io.paratek.tunergrid.data.settings.SettingsManager
import kotlin.math.roundToInt
import io.paratek.tunergrid.ui.theme.Tv

/**
 * Accessibility settings overlay, opened with the remote's Menu button on the guide.
 * The single control adjusts [SettingsManager.uiScale], which enlarges/shrinks the
 * whole interface. Because the density override applies here too, the overlay itself
 * grows and shrinks as you adjust it, so the buttons preview the chosen size.
 */
@OptIn(ExperimentalComposeUiApi::class)
@Composable
fun SettingsOverlay(
    settingsManager: SettingsManager,
    onDismiss: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val decreaseFocus = remember { FocusRequester() }

    BackHandler { onDismiss() }
    // Retry: on the first frame the button may not be attached yet, so a single
    // requestFocus() can silently fail and leave focus stranded on the guide behind.
    LaunchedEffect(Unit) {
        repeat(10) {
            if (runCatching { decreaseFocus.requestFocus() }.isSuccess) return@LaunchedEffect
            kotlinx.coroutines.delay(30)
        }
    }

    Box(
        modifier
            .fillMaxSize()
            // Dim the guide behind, and swallow clicks so nothing behind reacts.
            .background(Tv.Bg.copy(alpha = 0.82f))
            .clickable(
                interactionSource = remember { androidx.compose.foundation.interaction.MutableInteractionSource() },
                indication = null,
            ) { onDismiss() },
        contentAlignment = Alignment.Center,
    ) {
        Column(
            Modifier
                .width(560.dp)
                // Keep D-pad focus movement inside the dialog's controls.
                .focusGroup()
                .clip(RoundedCornerShape(16.dp))
                .background(Tv.Panel)
                .border(1.dp, Tv.Line2, RoundedCornerShape(16.dp))
                .padding(horizontal = 40.dp, vertical = 36.dp),
        ) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text("Display", color = Tv.Ink, fontSize = 30.sp, fontWeight = FontWeight.Bold)
            }
            Spacer(Modifier.height(6.dp))
            Text(
                "Text & interface size",
                color = Tv.Ink2,
                fontSize = 18.sp,
            )
            Text(
                "Make everything larger or smaller for easier reading.",
                color = Tv.Ink3,
                fontSize = 14.sp,
            )

            Spacer(Modifier.height(28.dp))

            // − [ 100% ] + control row.
            Row(
                Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(16.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                StepButton(
                    label = "−",
                    atLimit = !settingsManager.canDecrease,
                    onClick = { settingsManager.decreaseScale() },
                    focusRequester = decreaseFocus,
                    // Top-left control: block escape up and left off the dialog.
                    modifier = Modifier.focusProperties {
                        up = FocusRequester.Cancel
                        left = FocusRequester.Cancel
                    },
                )
                Box(
                    Modifier
                        .weight(1f)
                        .clip(RoundedCornerShape(10.dp))
                        .background(Tv.Panel2)
                        .padding(vertical = 14.dp),
                    contentAlignment = Alignment.Center,
                ) {
                    Text(
                        text = "${(settingsManager.uiScale * 100).roundToInt()}%",
                        color = Tv.Ink,
                        fontSize = 26.sp,
                        fontWeight = FontWeight.Bold,
                        textAlign = TextAlign.Center,
                    )
                }
                StepButton(
                    label = "+",
                    atLimit = !settingsManager.canIncrease,
                    onClick = { settingsManager.increaseScale() },
                    // Top-right control: block escape up and right off the dialog.
                    modifier = Modifier.focusProperties {
                        up = FocusRequester.Cancel
                        right = FocusRequester.Cancel
                    },
                )
            }

            Spacer(Modifier.height(24.dp))

            Row(
                Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(16.dp),
            ) {
                Button(
                    onClick = { settingsManager.resetScale() },
                    colors = dialogButtonColors(),
                    // Bottom-left control: block escape down and left off the dialog.
                    modifier = Modifier
                        .weight(1f)
                        .focusProperties {
                            down = FocusRequester.Cancel
                            left = FocusRequester.Cancel
                        },
                ) {
                    Text("Reset", fontSize = 18.sp, modifier = Modifier.fillMaxWidth(), textAlign = TextAlign.Center)
                }
                Button(
                    onClick = onDismiss,
                    colors = dialogButtonColors(),
                    // Bottom-right control: block escape down and right off the dialog.
                    modifier = Modifier
                        .weight(1f)
                        .focusProperties {
                            down = FocusRequester.Cancel
                            right = FocusRequester.Cancel
                        },
                ) {
                    Text("Done", fontSize = 18.sp, modifier = Modifier.fillMaxWidth(), textAlign = TextAlign.Center)
                }
            }
        }
    }
}

@Composable
private fun StepButton(
    label: String,
    atLimit: Boolean,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    focusRequester: FocusRequester? = null,
) {
    // Always enabled/focusable — the manager clamps at the bounds, so pressing at a
    // limit is a harmless no-op. (A disabled Button can't take focus, which would
    // strand the remote if the dialog opened already at the min or max size.)
    val base = modifier.size(width = 84.dp, height = 56.dp)
    Button(
        onClick = onClick,
        colors = dialogButtonColors(),
        modifier = if (focusRequester != null) base.focusRequester(focusRequester) else base,
    ) {
        Text(
            label,
            fontSize = 28.sp,
            fontWeight = FontWeight.Bold,
            // Unspecified inherits the button's content colour, which flips to a dark
            // ink on the accent focus fill — keeping the glyph readable when focused.
            color = if (atLimit) Tv.Ink3 else Color.Unspecified,
            modifier = Modifier.fillMaxWidth(),
            textAlign = TextAlign.Center,
        )
    }
}

/**
 * Shared dialog button palette. On focus the fill turns accent and the content flips
 * to the dark background colour, so the label stays high-contrast instead of washing
 * out against a same-coloured highlight.
 */
@Composable
private fun dialogButtonColors() = ButtonDefaults.colors(
    containerColor = Tv.Panel2,
    contentColor = Tv.Ink,
    focusedContainerColor = Tv.Accent,
    focusedContentColor = Tv.Bg,
)
