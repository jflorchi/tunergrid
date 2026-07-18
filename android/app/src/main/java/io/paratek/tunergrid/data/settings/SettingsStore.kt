package io.paratek.tunergrid.data.settings

import android.content.Context
import android.content.SharedPreferences

/**
 * Non-secret user preferences. Kept separate from [io.paratek.tunergrid.data.auth.TokenStore]
 * so display settings don't touch the encrypted auth file. Backed by the same
 * plain `tunergrid_prefs` file the server URL lives in.
 */
class SettingsStore(context: Context) {

    private val prefs: SharedPreferences =
        context.getSharedPreferences("tunergrid_prefs", Context.MODE_PRIVATE)

    /**
     * Accessibility UI scale multiplier. `1.0` is the designed size; larger values
     * enlarge every dp/sp in the interface. Defaults to [DEFAULT_UI_SCALE].
     */
    var uiScale: Float
        get() = prefs.getFloat(KEY_UI_SCALE, DEFAULT_UI_SCALE)
        set(value) = prefs.edit().putFloat(KEY_UI_SCALE, value).apply()

    companion object {
        const val DEFAULT_UI_SCALE = 1.0f
        const val MIN_UI_SCALE = 0.8f
        const val MAX_UI_SCALE = 1.6f
        const val UI_SCALE_STEP = 0.1f

        private const val KEY_UI_SCALE = "ui.scale"
    }
}
