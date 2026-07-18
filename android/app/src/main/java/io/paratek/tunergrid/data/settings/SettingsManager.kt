package io.paratek.tunergrid.data.settings

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue

/**
 * Holds user display settings as Compose state so changes recompose the UI live,
 * and persists them through [SettingsStore]. Mirrors the state-holder pattern of
 * [io.paratek.tunergrid.data.auth.AuthManager].
 */
class SettingsManager(private val store: SettingsStore) {

    /**
     * The accessibility UI scale, clamped to
     * [SettingsStore.MIN_UI_SCALE]..[SettingsStore.MAX_UI_SCALE]. Reading this in a
     * composable subscribes it to changes; setting it persists and recomposes.
     */
    var uiScale by mutableStateOf(store.uiScale.coerceIn(SettingsStore.MIN_UI_SCALE, SettingsStore.MAX_UI_SCALE))
        private set

    private fun setScale(value: Float) {
        // Snap to the nearest step so button presses stay on tidy values despite
        // float drift (e.g. 0.30000004).
        val stepped = Math.round(value / SettingsStore.UI_SCALE_STEP) * SettingsStore.UI_SCALE_STEP
        val clamped = stepped.coerceIn(SettingsStore.MIN_UI_SCALE, SettingsStore.MAX_UI_SCALE)
        if (clamped != uiScale) {
            uiScale = clamped
            store.uiScale = clamped
        }
    }

    fun increaseScale() = setScale(uiScale + SettingsStore.UI_SCALE_STEP)

    fun decreaseScale() = setScale(uiScale - SettingsStore.UI_SCALE_STEP)

    fun resetScale() = setScale(SettingsStore.DEFAULT_UI_SCALE)

    val canIncrease: Boolean get() = uiScale < SettingsStore.MAX_UI_SCALE
    val canDecrease: Boolean get() = uiScale > SettingsStore.MIN_UI_SCALE
}
