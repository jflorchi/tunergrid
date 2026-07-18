package io.paratek.tunergrid

import android.app.Application
import coil.ImageLoader
import coil.ImageLoaderFactory
import io.paratek.tunergrid.data.auth.AuthManager
import io.paratek.tunergrid.data.auth.TokenStore
import io.paratek.tunergrid.data.remote.DispatcharrClient
import io.paratek.tunergrid.data.settings.SettingsManager
import io.paratek.tunergrid.data.settings.SettingsStore
import okhttp3.OkHttpClient
import java.util.concurrent.TimeUnit

/**
 * Lightweight manual dependency graph. Keeps a single [OkHttpClient],
 * [DispatcharrClient] and [AuthManager] for the process lifetime — the Apple app
 * likewise keeps one `AuthManager` on the SwiftUI `App` and a shared client.
 *
 * Implements [ImageLoaderFactory] so Coil's singleton loads channel logos through
 * an OkHttp client that attaches the current Bearer token for the server host.
 */
class TunerGridApp : Application(), ImageLoaderFactory {

    val httpClient: OkHttpClient by lazy {
        OkHttpClient.Builder()
            .connectTimeout(15, TimeUnit.SECONDS)
            .readTimeout(30, TimeUnit.SECONDS)
            .writeTimeout(15, TimeUnit.SECONDS)
            .build()
    }

    val dispatcharrClient: DispatcharrClient by lazy { DispatcharrClient(httpClient) }

    lateinit var authManager: AuthManager
        private set

    lateinit var settingsManager: SettingsManager
        private set

    override fun onCreate() {
        super.onCreate()
        authManager = AuthManager(TokenStore(this))
        settingsManager = SettingsManager(SettingsStore(this))
    }

    override fun newImageLoader(): ImageLoader {
        val logoClient = httpClient.newBuilder()
            .addInterceptor { chain ->
                val request = chain.request()
                val serverHost = authManager.serverUrl?.host
                val token = authManager.accessToken
                if (serverHost != null && request.url.host == serverHost && !token.isNullOrEmpty()) {
                    chain.proceed(
                        request.newBuilder()
                            .header("Authorization", "Bearer $token")
                            .build(),
                    )
                } else {
                    chain.proceed(request)
                }
            }
            .build()
        return ImageLoader.Builder(this)
            .okHttpClient(logoClient)
            .build()
    }
}
