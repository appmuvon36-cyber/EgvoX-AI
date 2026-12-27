package ai.egvox.capture.ui

import ai.egvox.capture.AppLanguage
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle
import java.util.Locale

/** Server and stored times are UTC; people see their own time zone and the app language. */
fun formatInstant(instant: Instant, zone: ZoneId = ZoneId.systemDefault()): String =
    DateTimeFormatter.ofLocalizedDateTime(FormatStyle.MEDIUM, FormatStyle.SHORT)
        .withLocale(Locale.forLanguageTag(AppLanguage.current().tag))
        .format(instant.atZone(zone))
