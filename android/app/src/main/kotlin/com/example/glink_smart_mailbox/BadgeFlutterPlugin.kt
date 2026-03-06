package com.example.glink_smart_mailbox

import android.content.Context
import android.os.Build
import android.util.Log
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import me.leolin.shortcutbadger.ShortcutBadger

/**
 * 角标 Flutter 插件，实现 FlutterPlugin 接口。
 * 注册于 GeneratedPluginRegistrant，确保主引擎和后台服务引擎均可调用。
 * MethodChannel: com.glink/badge
 *
 * 品牌适配策略：
 * - 小米/Redmi/Poco：使用 ShortcutBadger（MIUI/HyperOS 原生支持）
 * - Samsung/Huawei/Vivo/OPPO 等：不调用 ShortcutBadger，依赖 Android 8.0+ 原生通知角标系统
 *   （ShortcutBadger 在这些品牌上会发送旧版广播/ContentProvider 请求，
 *    可能干扰系统原生角标导致角标完全不显示）
 */
class BadgeFlutterPlugin : FlutterPlugin, MethodChannel.MethodCallHandler {

    private lateinit var channel: MethodChannel
    private lateinit var appContext: Context

    /**
     * 是否小米系设备（小米/Redmi/Poco/黑鲨）
     * 只有小米系设备才使用 ShortcutBadger。
     */
    private val isXiaomiDevice: Boolean by lazy {
        val m = Build.MANUFACTURER?.lowercase() ?: ""
        m.contains("xiaomi") || m.contains("redmi") || m.contains("poco") || m.contains("blackshark")
    }

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        appContext = binding.applicationContext
        channel = MethodChannel(binding.binaryMessenger, "com.glink/badge")
        channel.setMethodCallHandler(this)
        Log.d("BadgePlugin", "Brand=${Build.MANUFACTURER}, isXiaomi=$isXiaomiDevice")
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "updateBadgeCount" -> {
                val count = call.argument<Int>("count") ?: 0
                if (isXiaomiDevice) {
                    try {
                        ShortcutBadger.applyCount(appContext, count)
                        Log.d("BadgePlugin", "ShortcutBadger.applyCount($count) OK")
                        result.success(true)
                    } catch (e: Exception) {
                        Log.w("BadgePlugin", "ShortcutBadger.applyCount failed", e)
                        result.success(false)
                    }
                } else {
                    // 非小米设备：不调用 ShortcutBadger，依赖原生通知角标
                    Log.d("BadgePlugin", "Non-Xiaomi: skip ShortcutBadger.applyCount($count)")
                    result.success(true)
                }
            }
            "removeBadge" -> {
                if (isXiaomiDevice) {
                    try {
                        ShortcutBadger.removeCount(appContext)
                        Log.d("BadgePlugin", "ShortcutBadger.removeCount() OK")
                        result.success(true)
                    } catch (e: Exception) {
                        Log.w("BadgePlugin", "ShortcutBadger.removeCount failed", e)
                        result.success(false)
                    }
                } else {
                    // 非小米设备：不调用 ShortcutBadger，角标由系统根据通知状态自动清除
                    Log.d("BadgePlugin", "Non-Xiaomi: skip ShortcutBadger.removeCount()")
                    result.success(true)
                }
            }
            else -> result.notImplemented()
        }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel.setMethodCallHandler(null)
    }
}
