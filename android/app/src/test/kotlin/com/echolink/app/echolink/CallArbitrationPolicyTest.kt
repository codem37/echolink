package com.echolink.app.echolink

import android.media.AudioManager
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class CallArbitrationPolicyTest {

    @Test
    fun detectsSimAndThirdPartyVoipCallsEvenWhileEchoLinkServiceRuns() {
        assertTrue(
            CallArbitrationPolicy.isExternalCallActive(
                audioMode = AudioManager.MODE_IN_CALL,
                echoLinkServiceRunning = true,
                echoLinkHasAudioFocus = true,
            )
        )
        assertTrue(
            CallArbitrationPolicy.isExternalCallActive(
                audioMode = AudioManager.MODE_RINGTONE,
                echoLinkServiceRunning = false,
                echoLinkHasAudioFocus = false,
            )
        )
        // WhatsApp/VoIP takes MODE_IN_COMMUNICATION and EchoLink lost focus
        assertTrue(
            CallArbitrationPolicy.isExternalCallActive(
                audioMode = AudioManager.MODE_IN_COMMUNICATION,
                echoLinkServiceRunning = true,
                echoLinkHasAudioFocus = false,
                echoLinkOwnsAudioMode = false,
            )
        )
        // EchoLink's own active call with focus is NOT an external call
        assertFalse(
            CallArbitrationPolicy.isExternalCallActive(
                audioMode = AudioManager.MODE_IN_COMMUNICATION,
                echoLinkServiceRunning = true,
                echoLinkHasAudioFocus = true,
                echoLinkOwnsAudioMode = true,
            )
        )
        // EchoLink stopped from notification before resetting MODE_IN_COMMUNICATION is NOT an external call
        assertFalse(
            CallArbitrationPolicy.isExternalCallActive(
                audioMode = AudioManager.MODE_IN_COMMUNICATION,
                echoLinkServiceRunning = false,
                echoLinkHasAudioFocus = false,
                echoLinkOwnsAudioMode = true,
            )
        )
    }

    @Test
    fun ignoresDuckingAndRequiresUserResumeOnFocusRegain() {
        assertEquals(
            CallArbitrationPolicy.FocusAction.DUCK_IGNORED,
            CallArbitrationPolicy.evaluateAudioFocusChange(
                focusChange = AudioManager.AUDIOFOCUS_LOSS_TRANSIENT_CAN_DUCK,
                echoLinkServiceRunning = true,
                externalCallActive = false,
            )
        )
        assertEquals(
            CallArbitrationPolicy.FocusAction.YIELD_TO_EXTERNAL_CALL,
            CallArbitrationPolicy.evaluateAudioFocusChange(
                focusChange = AudioManager.AUDIOFOCUS_LOSS_TRANSIENT,
                echoLinkServiceRunning = true,
                externalCallActive = false,
            )
        )
        assertEquals(
            CallArbitrationPolicy.FocusAction.OS_PERMITS_RESUME,
            CallArbitrationPolicy.evaluateAudioFocusChange(
                focusChange = AudioManager.AUDIOFOCUS_GAIN,
                echoLinkServiceRunning = true,
                externalCallActive = false,
            )
        )
        assertEquals(
            CallArbitrationPolicy.FocusAction.NONE,
            CallArbitrationPolicy.evaluateAudioFocusChange(
                focusChange = AudioManager.AUDIOFOCUS_GAIN,
                echoLinkServiceRunning = true,
                externalCallActive = true,
            )
        )
    }

    @Test
    fun neverResetsAudioModeWhenExternalCallIsActive() {
        assertFalse(
            CallArbitrationPolicy.shouldResetAudioModeOnStop(
                audioMode = AudioManager.MODE_IN_COMMUNICATION,
                externalCallActive = true,
            )
        )
        assertTrue(
            CallArbitrationPolicy.shouldResetAudioModeOnStop(
                audioMode = AudioManager.MODE_IN_COMMUNICATION,
                externalCallActive = false,
            )
        )
    }
}
