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

        with open(manifest_path, "w", encoding="utf-8") as f:
            f.write(xml)
        print("패치 완료: AndroidManifest.xml")


if __name__ == "__main__":
    main()
