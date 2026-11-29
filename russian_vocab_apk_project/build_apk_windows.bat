@echo off
chcp 65001 >nul
echo ========================================================
echo 러시아어 하루 10단어 - Android APK 로컬 빌드 스크립트
echo ========================================================
python scripts\configure_android.py
if %errorlevel% neq 0 (
    echo [오류] Python 또는 Flutter SDK 경로(PATH)를 확인하세요.
    pause
    exit /b %errorlevel%
)
call flutter pub get
call flutter build apk --release
echo.
echo [완료] 생성된 APK 파일 위치:
echo build\app\outputs\flutter-apk\app-release.apk
pause
