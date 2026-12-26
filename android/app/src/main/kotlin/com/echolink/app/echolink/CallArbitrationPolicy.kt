package com.echolink.app.echolink

import android.media.AudioManager

/**
 * Pure call-arbitration policy for Android AudioFocus and AudioManager mode
 * transitions so EchoLink always yields to SIM/cellular and third-party VoIP calls.
 */
object CallArbitrationPolicy {

    enum class FocusAction {
        YIELD_TO_EXTERNAL_CALL,
        DUCK_IGNORED,
        OS_PERMITS_RESUME,
        NONE,
    }

    fun isExternalCallActive(
        audioMode: Int,
        echoLinkServiceRunning: Boolean,
        echoLinkHasAudioFocus: Boolean,
        echoLinkOwnsAudioMode: Boolean = false,
    ): Boolean {
        if (audioMode == AudioManager.MODE_IN_CALL || audioMode == AudioManager.MODE_RINGTONE) {
            return true
        }
        if (audioMode == AudioManager.MODE_IN_COMMUNICATION) {
            // If EchoLink itself set MODE_IN_COMMUNICATION and still has focus,
            // or if the service just stopped and left its own mode behind, it's not an external call.
            if (echoLinkOwnsAudioMode && (echoLinkHasAudioFocus || !echoLinkServiceRunning)) {
                return false
            }
            return true
        }
        return false
    }

    fun evaluateAudioFocusChange(
        focusChange: Int,
        echoLinkServiceRunning: Boolean,
        externalCallActive: Boolean,
    ): FocusAction {
        return when (focusChange) {
            AudioManager.AUDIOFOCUS_LOSS,
            AudioManager.AUDIOFOCUS_LOSS_TRANSIENT -> FocusAction.YIELD_TO_EXTERNAL_CALL
            AudioManager.AUDIOFOCUS_LOSS_TRANSIENT_CAN_DUCK -> FocusAction.DUCK_IGNORED
            AudioManager.AUDIOFOCUS_GAIN ->
                if (echoLinkServiceRunning && !externalCallActive) {
                    FocusAction.OS_PERMITS_RESUME
                } else {
                    FocusAction.NONE
                }
            else -> FocusAction.NONE
        }
    }

    fun shouldResetAudioModeOnStop(
        audioMode: Int,
        externalCallActive: Boolean,
    ): Boolean {
        return !externalCallActive && audioMode == AudioManager.MODE_IN_COMMUNICATION
    }
}
