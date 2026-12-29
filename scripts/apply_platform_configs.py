#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
自动注入知时课表 (ChronoCampus) 手机端三端原生配置：
1. Android: 中文名「知时课表」、竖屏锁定、校园网 HTTP 明文支持 (usesCleartextTraffic)、本地通知权限与 Java 8+ Desugaring
2. iOS: 中文名「知时课表」、仅限 iPhone 手机端 (TARGETED_DEVICE_FAMILY=1)、竖屏锁定、文件共享目录防自签过期丢数据、ATS 明文允许
"""

import os
import plistlib
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent


def patch_android():
    manifest_path = ROOT / "android" / "app" / "src" / "main" / "AndroidManifest.xml"
    if manifest_path.exists():
        text = manifest_path.read_text(encoding="utf-8")

        perms = [
            '<uses-permission android:name="android.permission.INTERNET"/>',
            '<uses-permission android:name="android.permission.POST_NOTIFICATIONS"/>',
            '<uses-permission android:name="android.permission.RECEIVE_BOOT_COMPLETED"/>',
            '<uses-permission android:name="android.permission.VIBRATE"/>',
        ]
        for p in perms:
            perm_name = re.search(r'android:name="([^"]+)"', p).group(1)
            if perm_name not in text:
                text = text.replace("<application", f"    {p}\n    <application", 1)

        # 中文应用名与校园网 HTTP 明文代理支持
        text = re.sub(r'android:label="[^"]*"', 'android:label="知时课表"', text, count=1)
        if "usesCleartextTraffic" not in text:
            text = text.replace("<application", '<application\n        android:usesCleartextTraffic="true"', 1)

        # 锁定手机竖屏
        if "screenOrientation" not in text:
            text = text.replace(
                'android:name=".MainActivity"',
                'android:name=".MainActivity"\n            android:screenOrientation="portrait"',
                1,
            )

        manifest_path.write_text(text, encoding="utf-8")
        print("[OK] Patched AndroidManifest.xml")

    gradle_groovy = ROOT / "android" / "app" / "build.gradle"
    gradle_kts = ROOT / "android" / "app" / "build.gradle.kts"

    if gradle_groovy.exists():
        g = gradle_groovy.read_text(encoding="utf-8")
        g = re.sub(r"compileSdk\s*=\s*flutter\.compileSdkVersion", "compileSdk = 34", g)
        g = re.sub(r"compileSdkVersion\s+flutter\.compileSdkVersion", "compileSdkVersion 34", g)
        g = re.sub(r"minSdk\s*=\s*flutter\.minSdkVersion", "minSdk = 21", g)
        g = re.sub(r"minSdkVersion\s+flutter\.minSdkVersion", "minSdkVersion 21", g)

        if "coreLibraryDesugaringEnabled" not in g:
            g = g.replace(
                "compileOptions {",
                "compileOptions {\n        coreLibraryDesugaringEnabled true",
                1,
            )
        if "multiDexEnabled" not in g:
            g = g.replace(
                "defaultConfig {",
                "defaultConfig {\n        multiDexEnabled true",
                1,
            )
        if "desugar_jdk_libs" not in g:
            if "dependencies {" in g:
                g = g.replace(
                    "dependencies {",
                    "dependencies {\n    coreLibraryDesugaring 'com.android.tools:desugar_jdk_libs:2.0.4'",
                    1,
                )
            else:
                g += "\ndependencies {\n    coreLibraryDesugaring 'com.android.tools:desugar_jdk_libs:2.0.4'\n}\n"

        gradle_groovy.write_text(g, encoding="utf-8")
        print("[OK] Patched android/app/build.gradle")

    elif gradle_kts.exists():
        g = gradle_kts.read_text(encoding="utf-8")
        g = re.sub(r"compileSdk\s*=\s*flutter\.compileSdkVersion", "compileSdk = 34", g)
        g = re.sub(r"minSdk\s*=\s*flutter\.minSdkVersion", "minSdk = 21", g)
        if "isCoreLibraryDesugaringEnabled" not in g:
            g = g.replace(
                "compileOptions {",
                "compileOptions {\n        isCoreLibraryDesugaringEnabled = true",
                1,
            )
        if "multiDexEnabled" not in g:
            g = g.replace(
                "defaultConfig {",
                "defaultConfig {\n        multiDexEnabled = true",
                1,
            )
        if "desugar_jdk_libs" not in g:
            g += '\ndependencies {\n    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.0.4")\n}\n'
        gradle_kts.write_text(g, encoding="utf-8")
        print("[OK] Patched android/app/build.gradle.kts")


def patch_ios():
    plist_path = ROOT / "ios" / "Runner" / "Info.plist"
    if plist_path.exists():
        with open(plist_path, "rb") as f:
            pl = plistlib.load(f)

        pl["CFBundleDisplayName"] = "知时课表"
        pl["CFBundleName"] = "知时课表"
        pl["UIFileSharingEnabled"] = True
        pl["LSSupportsOpeningDocumentsInPlace"] = True
        pl["UISupportedInterfaceOrientations"] = ["UIInterfaceOrientationPortrait"]
        pl.pop("UISupportedInterfaceOrientations~ipad", None)
        pl["NSPhotoLibraryUsageDescription"] = "用于从相册选择自定义课表背景图片。"
        pl["NSAppTransportSecurity"] = {"NSAllowsArbitraryLoads": True}

        with open(plist_path, "wb") as f:
            plistlib.dump(pl, f)
        print("[OK] Patched ios/Runner/Info.plist")

    pbxproj = ROOT / "ios" / "Runner.xcodeproj" / "project.pbxproj"
    if pbxproj.exists():
        content = pbxproj.read_text(encoding="utf-8")
        # 限定仅手机端 iPhone (TARGETED_DEVICE_FAMILY = 1)
        content = re.sub(r'TARGETED_DEVICE_FAMILY\s*=\s*"1,2";', 'TARGETED_DEVICE_FAMILY = "1";', content)
        content = re.sub(r"IPHONEOS_DEPLOYMENT_TARGET\s*=\s*1[12]\.0;", "IPHONEOS_DEPLOYMENT_TARGET = 13.0;", content)
        pbxproj.write_text(content, encoding="utf-8")
        print("[OK] Patched ios/Runner.xcodeproj/project.pbxproj (iPhone-only portrait)")


if __name__ == "__main__":
    patch_android()
    patch_ios()
