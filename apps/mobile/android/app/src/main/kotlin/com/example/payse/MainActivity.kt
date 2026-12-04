package com.example.payse

import android.os.Build
import android.os.Bundle
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/** 2026-11-01: PAYSE Android 진입점. 기기 인증서(mTLS) 통신 채널을 등록한다. */
class MainActivity : FlutterActivity() {
    /**
     * 2026-12-01: 최근 앱 화면의 미리보기에 마지막 금융 화면이 보이지 않게 한다(Android 13 이상).
     * 사용자가 직접 찍는 화면 캡처는 막지 않는다. Android 12 이하는 같은 기능이 없어 막지 않는다(design.md 한계).
     */
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            setRecentsScreenshotEnabled(false)
        }
    }

    /** 2026-11-01: [flutterEngine]에 채널을 연결한다. */
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, DeviceTlsChannel.CHANNEL)
            .setMethodCallHandler(DeviceTlsChannel(this))
    }
}
