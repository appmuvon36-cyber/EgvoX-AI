package ai.egvox.capture.ui

/** Existing EgvoX web pages that the app links to instead of duplicating them. */
object WebLinks {
    private const val ORIGIN = "https://egvox.com"
    const val FORGOT_PASSWORD = "$ORIGIN/forgot-password"
    const val REGISTER = "$ORIGIN/register"
    const val VERIFICATION = "$ORIGIN/account/verification"
    const val PAYOUTS = "$ORIGIN/earnings"
    const val REFERRAL = "$ORIGIN/workspace?tab=referral"
    const val HELP = "$ORIGIN/resources"

    /** Holds the form that asks for the deletion of the account and its data. */
    const val PRIVACY = "$ORIGIN/workspace?tab=settings"
    const val LEGAL = "$ORIGIN/legal"
}
