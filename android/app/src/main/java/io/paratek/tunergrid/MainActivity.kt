package io.paratek.tunergrid

import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.unit.Density
import io.paratek.tunergrid.ui.AppRoot
import io.paratek.tunergrid.ui.theme.TunerGridTheme

class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val app = application as TunerGridApp
        setContent {
            // The accessibility UI scale multiplies the effective pixel density, which
            // enlarges every dp (layout) and sp (text) in one shot — so the whole
            // interface grows or shrinks uniformly without touching each dimension.
            // fontScale is preserved so any system font-size setting still applies.
            val scale = app.settingsManager.uiScale
            val base = LocalDensity.current
            val scaled = Density(density = base.density * scale, fontScale = base.fontScale)
            CompositionLocalProvider(LocalDensity provides scaled) {
                TunerGridTheme {
                    AppRoot(
                        authManager = app.authManager,
                        client = app.dispatcharrClient,
                        settingsManager = app.settingsManager,
                    )
                }
            }
        }
    }
}
