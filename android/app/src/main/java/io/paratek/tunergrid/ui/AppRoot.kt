package io.paratek.tunergrid.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import io.paratek.tunergrid.data.auth.AuthManager
import io.paratek.tunergrid.data.remote.DispatcharrClient
import io.paratek.tunergrid.data.settings.SettingsManager
import io.paratek.tunergrid.ui.guide.GuideScreen
import io.paratek.tunergrid.ui.onboarding.OnboardingScreen
import io.paratek.tunergrid.ui.theme.Tv

/**
 * Auth-driven root, mirroring `AppRootView`: the guide when authenticated, the
 * onboarding screen otherwise. `authManager.isAuthenticated` is Compose state,
 * so sign-in / sign-out swaps the screen automatically.
 */
@Composable
fun AppRoot(
    authManager: AuthManager,
    client: DispatcharrClient,
    settingsManager: SettingsManager,
) {
    if (authManager.isAuthenticated) {
        GuideScreen(
            authManager = authManager,
            client = client,
            settingsManager = settingsManager,
            modifier = Modifier.fillMaxSize().background(Tv.Bg),
        )
    } else {
        OnboardingScreen(
            authManager = authManager,
            client = client,
            modifier = Modifier.fillMaxSize().background(Tv.Bg),
        )
    }
}
