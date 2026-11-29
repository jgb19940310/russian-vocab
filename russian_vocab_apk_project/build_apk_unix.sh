#!/usr/bin/env bash
set -e
echo "========================================================"
echo "러시아어 하루 10단어 - Android APK 로컬 빌드 스크립트"
echo "========================================================"
python3 scripts/configure_android.py
flutter pub get
flutter build apk --release
echo "[완료] 생성된 APK 파일 위치: build/app/outputs/flutter-apk/app-release.apk"
