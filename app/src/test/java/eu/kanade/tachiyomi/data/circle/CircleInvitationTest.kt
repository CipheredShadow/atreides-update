package eu.kanade.tachiyomi.data.circle

import io.kotest.matchers.shouldBe
import org.junit.jupiter.api.Test

class CircleInvitationTest {

    private val invitation = CircleInvitation("https://circle.example.workers.dev", "ABCDEFGHJKLMNPQRSTUV")

    @Test
    fun `an invitation is found in the message it came with`() {
        CircleInvitation.parse("$invitation") shouldBe invitation
        CircleInvitation.parse("Join my Circle, paste this: $invitation\nSee you there") shouldBe invitation
        CircleInvitation.parse("https://example.com/hello") shouldBe null
        CircleInvitation.parse("${invitation}TOOLONG") shouldBe null
        CircleInvitation.parse("http://circle.example.com/${invitation.code}") shouldBe null
    }

    @Test
    fun `only safe addresses are taken, whatever follows them`() {
        serverAddressOf(" circle.example.com ") shouldBe "https://circle.example.com"
        serverAddressOf("https://circle.example.com/v1/?a=b#c") shouldBe "https://circle.example.com"
        serverAddressOf("http://10.0.2.2:8787") shouldBe "http://10.0.2.2:8787"
        listOf("", "http://circle.example.com", "ftp://a.b", "https://me:secret@a.b").forEach {
            serverAddressOf(it) shouldBe null
        }
    }
}
