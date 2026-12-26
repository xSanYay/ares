package com.hermesagent.hermes_android

import android.content.Intent
import android.os.Looper
import java.io.File
import java.time.Duration
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.annotation.LooperMode

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [31], manifest = Config.NONE)
@LooperMode(LooperMode.Mode.PAUSED)
class AssistantHandoffTest {
    private val context get() = RuntimeEnvironment.getApplication()

    @Test fun oneUseOnlyAndNoScreenDataInIntent() {
        val image = File.createTempFile("screen-", ".png", context.cacheDir).apply { writeText("test") }
        val launch = AssistantHandoff.issue(context, image, "review my screenshot")
        assertFalse(launch.extras.toString().contains(image.path))
        assertFalse(launch.extras.toString().contains("review my screenshot"))
        assertNull(AssistantHandoff.take(Intent(launch.action).putExtra("assistantToken", "forged")))
        val draft = AssistantHandoff.take(launch)!!
        assertEquals(true, draft["personalAssistant"])
        assertEquals("review my screenshot", draft["text"])
        assertEquals(image.path, ((draft["files"] as List<*>).single() as Map<*, *>)["path"])
        assertNull(AssistantHandoff.take(launch))
        shadowOf(Looper.getMainLooper()).idleFor(Duration.ofSeconds(31))
        assertFalse(image.exists())
    }

    @Test fun expiredOrSupersededHandoffsCannotBeReplayed() {
        val first = AssistantHandoff.issue(context, null, null)
        val second = AssistantHandoff.issue(context, null, null)
        assertNull(AssistantHandoff.take(first))
        shadowOf(Looper.getMainLooper()).idleFor(Duration.ofSeconds(31))
        assertNull(AssistantHandoff.take(second))
    }

    @Test fun noScreenLaunchContainsNoAttachmentOrPrompt() {
        val draft = AssistantHandoff.take(AssistantHandoff.issue(context, null, null))!!
        assertNull(draft["text"])
        assertTrue((draft["files"] as List<*>).isEmpty())
    }
}
