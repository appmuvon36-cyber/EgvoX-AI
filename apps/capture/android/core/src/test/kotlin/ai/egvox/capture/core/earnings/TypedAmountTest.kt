package ai.egvox.capture.core.earnings

import org.junit.Assert.assertEquals
import org.junit.Test

class TypedAmountTest {
    private fun rupiah(text: String) = TypedAmount.parse(text, ',', decimals = 0, scale = 2)
    private fun dollars(text: String, decimal: Char = '.') = TypedAmount.parse(text, decimal, decimals = 2, scale = 2)
    private fun minor(value: Long) = TypedAmount.Minor(value)

    @Test
    fun `rupiah are whole, with or without thousands`() {
        for (text in listOf("150000", "150.000", " 150 000 ")) assertEquals(text, minor(15_000_000), rupiah(text))
        assertEquals(minor(123_456_700), rupiah("1.234.567"))
        for (text in listOf("150000,5", "150.000,50", "1500.5", "150,000")) assertEquals(text, TypedAmount.NotWhole, rupiah(text))
    }

    @Test
    fun `dollars take cents with either separator`() {
        for (text in listOf("12.50", "12,50", "12.5")) assertEquals(text, minor(1_250), dollars(text))
        assertEquals(minor(123_450), dollars("1,234.50"))
        assertEquals(minor(123_450), dollars("1.234,50", ','))
        assertEquals("grouped in Indonesian", minor(150_000), dollars("1.500", ','))
        assertEquals(TypedAmount.NotANumber, dollars("1.500"))
    }

    @Test
    fun `everything else is no amount`() {
        assertEquals(TypedAmount.Empty, rupiah("  "))
        for (text in listOf("-5", "abc", "1..5", "12.34.56", "1.5.", ",5", "1,2,3", "1.234.56")) {
            assertEquals(text, TypedAmount.NotANumber, dollars(text))
        }
        assertEquals(minor(Long.MAX_VALUE), rupiah("9".repeat(40)))
    }
}
