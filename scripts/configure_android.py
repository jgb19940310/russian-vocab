import os
import re
import shutil
import subprocess
import tempfile


def main():
    root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    os.chdir(root)

    pubspec_path = os.path.join(root, "pubspec.yaml")
    lib_dir = os.path.join(root, "lib")
    android_gradlew = os.path.join(root, "android", "gradlew")

    if not os.path.exists(android_gradlew):
        print("[1/2] Android 플랫폼 스캐폴드 생성 중...")
        with tempfile.TemporaryDirectory() as tmpdir:
            shutil.copy2(pubspec_path, os.path.join(tmpdir, "pubspec.yaml"))
            shutil.copytree(lib_dir, os.path.join(tmpdir, "lib"))

            flutter_cmd = "flutter.bat" if os.name == "nt" else "flutter"
            subprocess.run(
                [
                    flutter_cmd,
                    "create",
                    ".",
                    "--platforms=android",
                    "--org",
                    "com.ruvocab.daily",
                    "--project-name",
                    "ru_vocab_daily",
                ],
                check=True,
            )

            shutil.copy2(os.path.join(tmpdir, "pubspec.yaml"), pubspec_path)
            if os.path.exists(lib_dir):
                shutil.rmtree(lib_dir)
            shutil.copytree(os.path.join(tmpdir, "lib"), lib_dir)

            test_file = os.path.join(root, "test", "widget_test.dart")
            if os.path.exists(test_file):
                os.remove(test_file)

    manifest_path = os.path.join(
        root, "android", "app", "src", "main", "AndroidManifest.xml"
    )
    if os.path.exists(manifest_path):
        print("[2/2] AndroidManifest.xml 패치 중 (앱 이름 및 Android 11+ TTS 권한)...")
        with open(manifest_path, "r", encoding="utf-8") as f:
            xml = f.read()

        xml = re.sub(
            r'android:label="[^"]*"',
            'android:label="러시아어 10단어"',
            xml,
            count=1,
        )

        if "android.intent.action.TTS_SERVICE" not in xml:
            tts_intent = (
                "        <intent>\n"
                '            <action android:name="android.intent.action.TTS_SERVICE" />\n'
                "        </intent>\n"
            )
            if "<queries>" in xml:
                xml = xml.replace("<queries>", "<queries>\n" + tts_intent, 1)
            else:
                queries_block = f"    <queries>\n{tts_intent}    </queries>\n</manifest>"
                xml = xml.replace("</manifest>", queries_block, 1)

        # 사진 스캔(Gemini 호출)에 인터넷 권한이 필요하다. 릴리스 매니페스트에는 기본으로 없음.
        if "android.permission.INTERNET" not in xml:
            xml = re.sub(
                r"(<manifest[^>]*>)",
                r'\1\n    <uses-permission android:name="android.permission.INTERNET" />',
                xml,
                count=1,
            )

        with open(manifest_path, "w", encoding="utf-8") as f:
            f.write(xml)
        print("패치 완료: AndroidManifest.xml")

    patch_release_signing(root)
    disable_lint_vital(root)


LINT_VITAL_BLOCK = """
// 릴리스 빌드 중 lintVital 검사가 플러그인(image_picker_android) 분석에서 도구 충돌로
// 죽는 문제가 있어, 모든 모듈의 lintVital 작업을 끈다. (앱 동작과는 무관한 정적 검사)
subprojects {
    tasks.matching { it.name.startsWith("lintVital") }.configureEach {
        enabled = false
    }
}
"""


def disable_lint_vital(root):
    gradle_path = os.path.join(root, "android", "build.gradle.kts")
    if not os.path.exists(gradle_path):
        print("경고: android/build.gradle.kts 가 없어 lintVital 비활성화를 건너뜁니다.")
        return
    with open(gradle_path, "r", encoding="utf-8") as f:
        gradle = f.read()
    if "lintVital" in gradle:
        return
    with open(gradle_path, "a", encoding="utf-8") as f:
        f.write(LINT_VITAL_BLOCK)
    print("패치 완료: android/build.gradle.kts (lintVital 비활성화)")


SIGNING_IMPORTS = "import java.util.Properties\nimport java.io.FileInputStream\n\n"

SIGNING_PROPS = """
// android/key.properties 가 있으면 고정 서명 키로 릴리스 빌드를 서명한다.
val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("key.properties")
if (keystorePropertiesFile.exists()) {
    keystoreProperties.load(FileInputStream(keystorePropertiesFile))
}

"""

SIGNING_CONFIG = """
    signingConfigs {
        create("release") {
            if (keystorePropertiesFile.exists()) {
                keyAlias = keystoreProperties["keyAlias"] as String
                keyPassword = keystoreProperties["keyPassword"] as String
                storeFile = file(keystoreProperties["storeFile"] as String)
                storePassword = keystoreProperties["storePassword"] as String
            }
        }
    }
"""

DEBUG_SIGNING = 'signingConfig = signingConfigs.getByName("debug")'
RELEASE_SIGNING = (
    'signingConfig = if (keystorePropertiesFile.exists()) '
    'signingConfigs.getByName("release") else signingConfigs.getByName("debug")'
)


def patch_release_signing(root):
    """앱을 업데이트할 때마다 서명이 바뀌지 않도록 build.gradle.kts에 릴리스 서명 설정을 넣는다."""
    required = os.environ.get("RELEASE_SIGNING") == "1"
    gradle_path = os.path.join(root, "android", "app", "build.gradle.kts")

    if not os.path.exists(gradle_path):
        msg = "build.gradle.kts 를 찾지 못해 릴리스 서명 설정을 넣지 못했습니다."
        if required:
            raise SystemExit("오류: " + msg)
        print("경고: " + msg)
        return

    with open(gradle_path, "r", encoding="utf-8") as f:
        gradle = f.read()

    if "keystorePropertiesFile" in gradle:
        print("릴리스 서명 설정이 이미 있습니다.")
        return

    if "android {" not in gradle or DEBUG_SIGNING not in gradle:
        msg = "build.gradle.kts 형식이 예상과 달라 릴리스 서명 설정을 넣지 못했습니다."
        if required:
            raise SystemExit("오류: " + msg)
        print("경고: " + msg)
        return

    gradle = SIGNING_IMPORTS + gradle
    gradle = gradle.replace("android {", SIGNING_PROPS + "android {" + SIGNING_CONFIG, 1)
    gradle = gradle.replace(DEBUG_SIGNING, RELEASE_SIGNING)

    with open(gradle_path, "w", encoding="utf-8") as f:
        f.write(gradle)
    print("패치 완료: build.gradle.kts (릴리스 서명)")


if __name__ == "__main__":
    main()
