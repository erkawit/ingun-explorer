#!/bin/bash
# Makes an empty app, signed with a throwaway key: sample_apk.sh OUT
set -e
out=$(realpath "$1"); tools=$(ls -d "$ANDROID_HOME"/build-tools/* | tail -1); jar=$(ls "$ANDROID_HOME"/platforms/*/android.jar | tail -1)
cd "$(mktemp -d)"
cat > AndroidManifest.xml <<'XML'
<manifest xmlns:android="http://schemas.android.com/apk/res/android" package="com.ingun.sample" android:versionCode="1" android:versionName="1">
  <uses-sdk android:minSdkVersion="24" android:targetSdkVersion="34"/>
  <application android:label="Sample" android:hasCode="false"/>
</manifest>
XML
"$tools/aapt2" link -o raw.apk --manifest AndroidManifest.xml -I "$jar"
"$tools/zipalign" -f 4 raw.apk "$out"
keytool -genkeypair -keystore k.jks -storepass android -alias k -keyalg RSA -validity 10 -dname CN=sample
"$tools/apksigner" sign --ks k.jks --ks-pass pass:android "$out"
