#!/bin/sh
# Android Studio kurulu bilgisayarda: sh build-apk.sh  (ANDROID_HOME ayarli olmali, JDK 17)
set -e
npm install
npx cap sync android
cd android && chmod +x gradlew && ./gradlew assembleDebug
echo "APK: mobile/android/app/build/outputs/apk/debug/app-debug.apk"
