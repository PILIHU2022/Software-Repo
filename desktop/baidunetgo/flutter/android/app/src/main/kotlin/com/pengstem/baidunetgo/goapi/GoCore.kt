package com.pengstem.baidunetgo.goapi

/**
 * libbngcore 的 JNI 入口：Android 宿主（WorkManager / 前台服务）用它在后台
 * 启动同一份 Go 核心。
 *
 * 配置 JSON 与 Flutter 的 CoreLauncher 相同（dataDir/cacheDir/fake/version），
 * Android 上再带 "background": true，让 Go 侧关闭自己的 timer，自动调度交给
 * WorkManager。nativeStart 与 BngStart 共享同一份引用计数：核心已经运行时
 * 返回同一个 port/token；nativeStop 与 BngStop 一样只递减，计数归零才真正停止。
 */
object GoCore {
    init {
        System.loadLibrary("bngcore")
    }

    external fun nativeStart(config: String): String

    external fun nativeStop()
}
