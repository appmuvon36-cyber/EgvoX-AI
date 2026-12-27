package ai.egvox.capture

import androidx.appcompat.app.AppCompatDelegate
import androidx.core.os.LocaleListCompat
import java.util.Locale

/** The two languages EgvoX ships. English is used for every other phone language. */
enum class AppLanguage(val tag: String) {
    ENGLISH("en"),
    INDONESIAN("id");

    companion object {
        fun current(): AppLanguage {
            val locale = AppCompatDelegate.getApplicationLocales()[0] ?: Locale.getDefault()
            // Java before 17 reports Indonesian with its old code "in".
            return if (locale.language == "id" || locale.language == "in") INDONESIAN else ENGLISH
        }

        fun choose(language: AppLanguage) =
            AppCompatDelegate.setApplicationLocales(LocaleListCompat.forLanguageTags(language.tag))
    }
}
