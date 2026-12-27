package ai.egvox.capture.ui.signin

import ai.egvox.capture.core.auth.AuthException
import ai.egvox.capture.core.auth.AuthFailure
import ai.egvox.capture.core.auth.SessionManager
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import kotlinx.coroutines.launch

/** Credentials live only in this object: they are never written to saved instance state. */
class SignInViewModel(private val sessions: SessionManager) : ViewModel() {
    enum class FieldError { EMAIL_FORMAT, PASSWORD_EMPTY }

    var email by mutableStateOf("")
        private set
    var password by mutableStateOf("")
        private set
    var code by mutableStateOf("")
        private set
    var busy by mutableStateOf(false)
        private set
    var fieldError by mutableStateOf<FieldError?>(null)
        private set
    var failure by mutableStateOf<AuthFailure?>(null)
        private set

    fun changeEmail(value: String) {
        email = value
        fieldError = null
    }

    fun changePassword(value: String) {
        password = value
        fieldError = null
    }

    fun changeCode(value: String) {
        code = value.filter { it in '0'..'9' }.take(CODE_LENGTH)
    }

    val codeComplete: Boolean get() = code.length == CODE_LENGTH

    fun signIn() {
        fieldError = when {
            !EMAIL_SHAPE.matches(email.trim()) -> FieldError.EMAIL_FORMAT
            password.isEmpty() -> FieldError.PASSWORD_EMPTY
            else -> null
        }
        if (fieldError == null) {
            attempt {
                sessions.signIn(email, password)
                password = ""
            }
        }
    }

    fun submitCode() {
        if (!codeComplete) return
        attempt {
            try {
                sessions.submitMfaCode(code)
            } finally {
                code = ""
            }
        }
    }

    fun cancelMfa() {
        code = ""
        attempt { sessions.cancelMfa() }
    }

    private fun attempt(block: suspend () -> Unit) {
        if (busy) return
        busy = true
        failure = null
        viewModelScope.launch {
            try {
                block()
            } catch (e: AuthException) {
                failure = e.failure
            } finally {
                busy = false
            }
        }
    }

    private companion object {
        const val CODE_LENGTH = 6
        // Catches typing slips only; Supabase Auth decides whether an address is valid.
        val EMAIL_SHAPE = Regex("""[^\s@]+@[^\s@]+\.[^\s@]+""")
    }
}
