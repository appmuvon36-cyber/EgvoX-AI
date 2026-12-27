package ai.egvox.capture.security

import android.content.Context
import android.content.pm.PackageManager
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.security.keystore.StrongBoxUnavailableException
import java.security.KeyStore
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey

/**
 * A non-exportable AES key in Android Keystore. It is used directly because androidx.security-crypto is deprecated.
 * StrongBox is preferred when the phone has it; otherwise the platform picks its best Keystore implementation.
 */
class KeystoreKey(private val context: Context, private val alias: String) {

    @Synchronized
    fun getOrCreate(): SecretKey = keyStore().getKey(alias, null) as SecretKey? ?: create()

    @Synchronized
    fun delete() = keyStore().deleteEntry(alias)

    private fun keyStore() = KeyStore.getInstance(PROVIDER).apply { load(null) }

    private fun create(): SecretKey {
        if (context.packageManager.hasSystemFeature(PackageManager.FEATURE_STRONGBOX_KEYSTORE)) {
            try {
                return generate(strongBox = true)
            } catch (_: StrongBoxUnavailableException) {
                // The secure element is present but full or lacks this key type.
            }
        }
        return generate(strongBox = false)
    }

    private fun generate(strongBox: Boolean): SecretKey {
        val spec = KeyGenParameterSpec.Builder(alias, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
            .setKeySize(256)
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
            .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
            .setIsStrongBoxBacked(strongBox)
            .build()
        return KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, PROVIDER).apply { init(spec) }.generateKey()
    }

    private companion object {
        const val PROVIDER = "AndroidKeyStore"
    }
}
