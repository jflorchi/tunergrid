package io.paratek.tunergrid.data.auth

import android.content.Context
import android.content.SharedPreferences
import androidx.security.crypto.EncryptedSharedPreferences
import androidx.security.crypto.MasterKey

/**
 * Persists auth secrets in `EncryptedSharedPreferences` (the Android counterpart
 * to the Keychain used by the Apple app's `AuthManager`). The server URL is not
 * secret and lives in a plain preferences file.
 */
class TokenStore(context: Context) {

    private val secure: SharedPreferences = run {
        val masterKey = MasterKey.Builder(context)
            .setKeyScheme(MasterKey.KeyScheme.AES256_GCM)
            .build()
        EncryptedSharedPreferences.create(
            context,
            "tunergrid_secure",
            masterKey,
            EncryptedSharedPreferences.PrefKeyEncryptionScheme.AES256_SIV,
            EncryptedSharedPreferences.PrefValueEncryptionScheme.AES256_GCM,
        )
    }

    private val plain: SharedPreferences =
        context.getSharedPreferences("tunergrid_prefs", Context.MODE_PRIVATE)

    var accessToken: String?
        get() = secure.getString(KEY_ACCESS, null)
        set(value) = secure.edit().putStringOrRemove(KEY_ACCESS, value).apply()

    var refreshToken: String?
        get() = secure.getString(KEY_REFRESH, null)
        set(value) = secure.edit().putStringOrRemove(KEY_REFRESH, value).apply()

    var username: String?
        get() = secure.getString(KEY_USERNAME, null)
        set(value) = secure.edit().putStringOrRemove(KEY_USERNAME, value).apply()

    var password: String?
        get() = secure.getString(KEY_PASSWORD, null)
        set(value) = secure.edit().putStringOrRemove(KEY_PASSWORD, value).apply()

    var serverUrl: String?
        get() = plain.getString(KEY_SERVER, null)
        set(value) = plain.edit().putStringOrRemove(KEY_SERVER, value).apply()

    fun clear() {
        secure.edit().clear().apply()
        plain.edit().remove(KEY_SERVER).apply()
    }

    private fun SharedPreferences.Editor.putStringOrRemove(
        key: String,
        value: String?,
    ): SharedPreferences.Editor = if (value == null) remove(key) else putString(key, value)

    private companion object {
        const val KEY_ACCESS = "auth.access"
        const val KEY_REFRESH = "auth.refresh"
        const val KEY_USERNAME = "auth.username"
        const val KEY_PASSWORD = "auth.password"
        const val KEY_SERVER = "serverURL"
    }
}
