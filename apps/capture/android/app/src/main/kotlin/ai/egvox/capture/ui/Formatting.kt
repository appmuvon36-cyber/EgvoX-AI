package ai.egvox.capture.ui

import ai.egvox.capture.AppLanguage
import ai.egvox.capture.core.task.LocalizedText
import android.text.format.DateUtils
import android.text.format.Formatter
import androidx.compose.runtime.Composable
import androidx.compose.ui.platform.LocalContext
import java.math.BigDecimal
import java.text.NumberFormat
import java.time.Duration
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle
import java.util.Currency
import java.util.Locale

/** Server and stored times are UTC; people see their own time zone and the app language. */
fun formatInstant(instant: Instant, zone: ZoneId = ZoneId.systemDefault()): String =
    DateTimeFormatter.ofLocalizedDateTime(FormatStyle.MEDIUM, FormatStyle.SHORT)
        .withLocale(appLocale())
        .format(instant.atZone(zone))

fun formatDate(instant: Instant, zone: ZoneId = ZoneId.systemDefault()): String =
    DateTimeFormatter.ofLocalizedDate(FormatStyle.MEDIUM).withLocale(appLocale()).format(instant.atZone(zone))

fun formatTime(instant: Instant, zone: ZoneId = ZoneId.systemDefault()): String =
    DateTimeFormatter.ofLocalizedTime(FormatStyle.SHORT).withLocale(appLocale()).format(instant.atZone(zone))

fun appLocale(): Locale = Locale.forLanguageTag(AppLanguage.current().tag)

fun LocalizedText.shown(): String = if (AppLanguage.current() == AppLanguage.INDONESIAN) id else en

/** EgvoX stores IDR in sen but always as whole rupiah, so its two decimals are not written. */
fun formatMoney(minor: Long, currencyCode: String): String {
    val currency = runCatching { Currency.getInstance(currencyCode) }.getOrNull() ?: return "$currencyCode $minor"
    return NumberFormat.getCurrencyInstance(appLocale()).also {
        it.currency = currency
        val digits = if (currencyCode == "IDR") 0 else currency.defaultFractionDigits
        it.minimumFractionDigits = digits
        it.maximumFractionDigits = digits
    }.format(BigDecimal.valueOf(minor, currency.defaultFractionDigits))
}

/** A contract quantity in thousandths, for example 1500 for 1.5. */
fun formatVolume(milli: Long): String =
    NumberFormat.getNumberInstance(appLocale()).apply { maximumFractionDigits = 3 }.format(BigDecimal.valueOf(milli, 3))

fun formatMinutes(milliseconds: Long): String =
    NumberFormat.getNumberInstance(appLocale()).apply { maximumFractionDigits = 2 }.format(milliseconds / 60_000.0)

/** Names come from the phone's own language data. */
fun countryName(code: String): String = Locale.Builder().setRegion(code).build().getDisplayCountry(appLocale())

fun formatRemaining(time: Duration): String = DateUtils.formatElapsedTime(time.seconds.coerceAtLeast(0))

/** Length of a video, for example 03:12. */
fun formatLength(milliseconds: Long): String = DateUtils.formatElapsedTime(milliseconds / 1_000)

@Composable
fun formatBytes(bytes: Long): String = Formatter.formatShortFileSize(LocalContext.current, bytes)
