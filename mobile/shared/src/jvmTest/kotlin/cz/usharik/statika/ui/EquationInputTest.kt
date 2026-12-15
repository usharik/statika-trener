package cz.usharik.statika.ui

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.ComposeUiTest
import androidx.compose.ui.test.ExperimentalTestApi
import androidx.compose.ui.test.SemanticsNodeInteraction
import androidx.compose.ui.test.hasSetTextAction
import androidx.compose.ui.test.performImeAction
import androidx.compose.ui.test.performTextClearance
import androidx.compose.ui.test.performTextInput
import androidx.compose.ui.test.v2.runComposeUiTest
import cz.usharik.statika.model.BeamType
import cz.usharik.statika.model.GenOptions
import cz.usharik.statika.model.PointForce
import cz.usharik.statika.model.Udl
import cz.usharik.statika.model.fmt
import cz.usharik.statika.model.forceComponents
import cz.usharik.statika.model.generate
import cz.usharik.statika.model.reactionSetOf
import cz.usharik.statika.trainer.EquationsStep
import cz.usharik.statika.trainer.HingeAnswer
import cz.usharik.statika.trainer.ReleaseTask
import cz.usharik.statika.trainer.TrainerSession
import kotlin.math.abs
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue

/**
 * Pole rovnice se systémovou klávesnicí (BasicTextField nad TextFieldState): text i kurzor se musí
 * držet v souladu s modelem [EquationsStep] oběma směry – psaní → model, paleta/nápověda/nová úloha → pole.
 */
@OptIn(ExperimentalTestApi::class)
class EquationInputTest {

    /** Krok 3 (rovnice) úlohy daného čísla – kroky 1 a 2 se projdou správnými odpověďmi. */
    private fun equations(seed: Int): EquationsStep {
        val s = TrainerSession(generate(seed, GenOptions(1, listOf(BeamType.SIMPLE))))
        val r = s.release
        while (s.step == 0) {
            when (val t = r.task) {
                is ReleaseTask.SupportTask -> r.pickSet(reactionSetOf(t.type))
                is ReleaseTask.HingeTask -> r.pickHinge(HingeAnswer.FORCES)
                ReleaseTask.Count -> {
                    r.nU = r.nUnknowns.toString()
                    r.nE = r.nEqs.toString()
                    r.checkCount()
                }
            }
            r.advance()
        }
        val l = s.loads!!
        while (l.task != null) {
            when (val t = l.task) {
                is Udl -> {
                    l.a = fmt(t.q * (t.x2 - t.x1), 4)
                    l.b = fmt((t.x2 - t.x1) / 2, 4)
                }
                is PointForce -> forceComponents(t.f, t.angle).let {
                    l.a = fmt(abs(it.fx), 4)
                    l.b = fmt(abs(it.fy), 4)
                }
                else -> error("neočekávané zatížení")
            }
            l.check()
            l.advance()
        }
        l.done()
        return s.equations!!
    }

    private fun ComposeUiTest.field(i: Int): SemanticsNodeInteraction = onAllNodes(hasSetTextAction())[i]

    private fun SemanticsNodeInteraction.text(): String =
        fetchSemanticsNode().config[SemanticsProperties.EditableText].text

    private fun SemanticsNodeInteraction.selection() =
        fetchSemanticsNode().config[SemanticsProperties.TextSelectionRange]

    @Test
    fun psaniJdeDoModeluAPaletaDoPole() = runComposeUiTest {
        val eq = equations(77)
        setContent { StatikaTheme(dark = false) { StepEquationsView(eq, sysKbd = true) } }
        waitForIdle()
        assertEquals(eq.rows.size, onAllNodes(hasSetTextAction()).fetchSemanticsNodes().size)

        // psaní → model (text i kurzor), aktivní je řádek, do kterého se píše
        field(1).performTextInput("R_A")
        waitForIdle()
        assertEquals("R_A", eq.rows[1].text)
        assertEquals(3, eq.rows[1].value.selection.end)
        assertEquals(1, eq.active)
        assertEquals("", eq.rows[0].text, "ostatní řádky se nemění")

        // změna v modelu (paleta) → pole, kurzor za vloženou značkou
        eq.insert("R_B")
        waitForIdle()
        assertEquals("R_A R_B", eq.rows[1].text)
        assertEquals("R_A R_B", field(1).text())
        assertEquals(7, field(1).selection().end)

        // další psaní navazuje na místě kurzoru a nepřepíše vložené
        field(1).performTextInput(" + 5")
        waitForIdle()
        assertEquals("R_A R_B + 5", eq.rows[1].text)
        assertEquals("R_A R_B + 5", field(1).text())

        // ⌫ z palety a smazání celého pole
        eq.backspace()
        waitForIdle()
        assertEquals(eq.rows[1].text, field(1).text())
        eq.clear()
        waitForIdle()
        assertEquals("", field(1).text())
        assertEquals("", eq.rows[1].text)
    }

    @Test
    fun konecRadkuATabulatorSeNevlozi() = runComposeUiTest {
        val eq = equations(77)
        setContent { StatikaTheme(dark = false) { StepEquationsView(eq, sysKbd = true) } }
        waitForIdle()
        field(0).performTextInput("R_Ax\n+\tF1x\r\n")
        waitForIdle()
        assertEquals("R_Ax+F1x", eq.rows[0].text)
        assertEquals("R_Ax+F1x", field(0).text())
    }

    @Test
    fun enterOveriRovnici() = runComposeUiTest {
        val eq = equations(77)
        setContent { StatikaTheme(dark = false) { StepEquationsView(eq, sysKbd = true) } }
        waitForIdle()
        field(0).performTextInput("R_Ay")
        waitForIdle()
        assertTrue(eq.rows[0].msgs.isEmpty())
        field(0).performImeAction()
        waitForIdle()
        assertTrue(eq.rows[0].msgs.isNotEmpty(), "Enter (akce Hotovo) má rovnici zkontrolovat")
        assertFalse(eq.rows[0].done)
        assertEquals("R_Ay", eq.rows[0].text, "kontrola text nemění")
    }

    @Test
    fun napovedaPrepiseTextVPoli() = runComposeUiTest {
        val eq = equations(77)
        setContent { StatikaTheme(dark = false) { StepEquationsView(eq, sysKbd = true) } }
        waitForIdle()
        field(0).performTextInput("R_Ay")
        waitForIdle()
        eq.hint()
        eq.hint()
        waitForIdle()
        assertEquals(eq.rows[0].text, field(0).text())
        assertEquals(eq.rows[0].value.selection, field(0).selection())
    }

    @Test
    fun novaUlohaVyprazdniPole() = runComposeUiTest {
        var eq by mutableStateOf(equations(77))
        setContent { StatikaTheme(dark = false) { StepEquationsView(eq, sysKbd = true) } }
        waitForIdle()
        field(0).performTextInput("R_Ax + 1")
        waitForIdle()
        assertEquals("R_Ax + 1", field(0).text())
        eq = equations(78)
        waitForIdle()
        assertEquals("", field(0).text())
        assertEquals("", eq.rows[0].text, "staré pole nesmí do nové úlohy nic zapsat")
        field(0).performTextInput("R_B")
        waitForIdle()
        assertEquals("R_B", eq.rows[0].text)
    }

    @Test
    fun prepnutiNaPaletuAZpetZachovaText() = runComposeUiTest {
        val eq = equations(77)
        var sysKbd by mutableStateOf(true)
        setContent { StatikaTheme(dark = false) { StepEquationsView(eq, sysKbd) } }
        waitForIdle()
        field(0).performTextInput("R_Ax")
        waitForIdle()
        sysKbd = false
        waitForIdle()
        assertEquals(0, onAllNodes(hasSetTextAction()).fetchSemanticsNodes().size)
        eq.insert("F1x")
        waitForIdle()
        sysKbd = true
        waitForIdle()
        assertEquals("R_Ax F1x", field(0).text())
        field(0).performTextClearance()
        waitForIdle()
        assertEquals("", eq.rows[0].text)
    }
}
