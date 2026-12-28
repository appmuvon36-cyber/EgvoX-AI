package ai.egvox.capture.core.earnings

import java.math.BigDecimal

/** An amount of money as a person types it. */
sealed interface TypedAmount {
    data object Empty : TypedAmount
    data object NotANumber : TypedAmount

    /** The currency is only paid in whole units. */
    data object NotWhole : TypedAmount

    /** Too large numbers become the largest one, which no balance reaches. */
    data class Minor(val value: Long) : TypedAmount

    companion object {
        private val GROUPS = Regex("""\d{1,3}(\D\d{3})+""")

        /**
         * [decimal] is the decimal separator of the person's language, [decimals] how many of them may be typed, and [scale] how
         * many the smallest unit of the currency has. A separator followed by three digits groups thousands, unless it is the
         * decimal separator. Keyboards do not always offer the right one, so any other last separator counts as decimal.
         */
        fun parse(text: String, decimal: Char, decimals: Int, scale: Int): TypedAmount {
            val typed = text.filterNot { it.isWhitespace() || it == '\u00a0' || it == '\u202f' }
            if (typed.isEmpty()) return Empty
            if (typed.any { !it.isDigit() && it != '.' && it != ',' } || !typed.first().isDigit() || !typed.last().isDigit()) return NotANumber
            val last = typed.indexOfLast { !it.isDigit() }
            val after = typed.length - last - 1
            val fraction = last >= 0 && (typed[last] == decimal || after != 3) && typed.count { it == typed[last] } == 1
            val whole = if (fraction) typed.take(last) else typed
            val digits = whole.filter(Char::isDigit)
            val separators = whole.filterNot(Char::isDigit).toSet()
            if (separators.isNotEmpty() && (separators.size > 1 || !GROUPS.matches(whole))) return NotANumber
            if (fraction && typed[last] in separators) return NotANumber
            if (fraction && after > decimals) return if (decimals == 0) NotWhole else NotANumber
            val value = BigDecimal(if (fraction) "$digits.${typed.takeLast(after)}" else digits).movePointRight(scale)
            return Minor(value.min(BigDecimal(Long.MAX_VALUE)).toLong())
        }
    }
}
