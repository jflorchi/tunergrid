package io.paratek.tunergrid.ui.onboarding

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.tv.material3.Button
import androidx.tv.material3.Text
import io.paratek.tunergrid.data.auth.AuthManager
import io.paratek.tunergrid.data.remote.DispatcharrClient
import io.paratek.tunergrid.ui.components.TvTextField
import io.paratek.tunergrid.ui.theme.Tv
import kotlinx.coroutines.launch
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull

/**
 * Sign-in screen: server URL + username + password → [AuthManager.signIn].
 * Mirrors `OnboardingView` (fields, validation, copy).
 */
@Composable
fun OnboardingScreen(
    authManager: AuthManager,
    client: DispatcharrClient,
    modifier: Modifier = Modifier,
) {
    var serverUrl by remember { mutableStateOf("") }
    var username by remember { mutableStateOf("") }
    var password by remember { mutableStateOf("") }
    var isLoading by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    val scope = rememberCoroutineScope()
    val firstFieldFocus = remember { FocusRequester() }

    fun connect() {
        error = null
        if (serverUrl.isBlank() || username.isBlank() || password.isBlank()) {
            error = "Please fill in all fields."
            return
        }
        val url = serverUrl.trim().toHttpUrlOrNull()
        if (url == null || url.host.isBlank()) {
            error = "Server URL is not valid."
            return
        }
        isLoading = true
        scope.launch {
            try {
                val tokens = client.authenticate(url, username, password)
                authManager.signIn(url, tokens.access, tokens.refresh ?: "", username, password)
            } catch (e: Exception) {
                error = e.message ?: "Unable to connect."
            } finally {
                isLoading = false
            }
        }
    }

    Box(modifier.fillMaxSize().padding(horizontal = 56.dp)) {
        Column(
            modifier = Modifier.align(Alignment.Center).fillMaxWidth(),
            verticalArrangement = Arrangement.Center,
        ) {
            // Header
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(text = "Tuner", color = Tv.Ink, fontSize = 40.sp, fontWeight = FontWeight.Bold)
                Text(text = "Grid", color = Tv.Accent, fontSize = 40.sp, fontWeight = FontWeight.Bold)
                Spacer(Modifier.width(16.dp))
                Text(text = "SIGN IN", color = Tv.Ink3, fontSize = 20.sp, fontWeight = FontWeight.Bold)
            }

            Spacer(Modifier.height(28.dp))

            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .background(Tv.Panel, RoundedCornerShape(12.dp))
                    .border(1.dp, Tv.Line2, RoundedCornerShape(12.dp))
                    .padding(40.dp),
                horizontalArrangement = Arrangement.spacedBy(48.dp),
            ) {
                Column(modifier = Modifier.width(420.dp)) {
                    Text(
                        text = "Connect to Server",
                        color = Tv.Ink,
                        fontSize = 40.sp,
                        fontWeight = FontWeight.Bold,
                    )
                    Spacer(Modifier.height(16.dp))
                    Text(
                        text = "Enter your Dispatcharr server details to load your channel guide.",
                        color = Tv.Ink2,
                        fontSize = 22.sp,
                    )
                }

                Column(
                    modifier = Modifier.width(460.dp),
                    verticalArrangement = Arrangement.spacedBy(18.dp),
                ) {
                    TvTextField(
                        value = serverUrl,
                        onValueChange = { serverUrl = it },
                        placeholder = "Server URL (https://…)",
                        modifier = Modifier.fillMaxWidth().focusRequester(firstFieldFocus),
                        keyboardOptions = KeyboardOptions(
                            keyboardType = KeyboardType.Uri,
                            imeAction = ImeAction.Next,
                        ),
                    )
                    TvTextField(
                        value = username,
                        onValueChange = { username = it },
                        placeholder = "Username",
                        modifier = Modifier.fillMaxWidth(),
                        keyboardOptions = KeyboardOptions(imeAction = ImeAction.Next),
                    )
                    TvTextField(
                        value = password,
                        onValueChange = { password = it },
                        placeholder = "Password",
                        isPassword = true,
                        modifier = Modifier.fillMaxWidth(),
                        keyboardOptions = KeyboardOptions(
                            keyboardType = KeyboardType.Password,
                            imeAction = ImeAction.Done,
                        ),
                    )

                    error?.let {
                        Text(text = it, color = Tv.Danger, fontSize = 18.sp, fontWeight = FontWeight.SemiBold)
                    }

                    Button(
                        onClick = { if (!isLoading) connect() },
                        modifier = Modifier.fillMaxWidth(),
                    ) {
                        Text(text = if (isLoading) "Connecting…" else "Connect", fontSize = 22.sp)
                    }
                }
            }
        }
    }

    androidx.compose.runtime.LaunchedEffect(Unit) {
        runCatching { firstFieldFocus.requestFocus() }
    }
}
