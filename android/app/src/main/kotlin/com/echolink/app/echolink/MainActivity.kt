package com.echolink.app.echolink

import android.content.Context
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    override fun provideFlutterEngine(context: Context): FlutterEngine? {
        return (application as EchoLinkApplication).getOrCreateFlutterEngine()
    }

    override fun shouldDestroyEngineWithHost(): Boolean = false
}
