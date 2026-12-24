plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "com.ingun.explorer"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    // 7-Zip, which unpacks archives; see tool/build_7zip.sh.
    sourceSets["main"].jniLibs.srcDir(layout.buildDirectory.dir("7zip").get().asFile)

    // Packed native code halves the download; phones unpack it when they install.
    packaging { jniLibs { useLegacyPackaging = true } }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "com.ingun.explorer"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    buildTypes {
        release {
            // Left unsigned here; tool/sign_apk.sh adds the release signature.
            signingConfig = null
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

val sevenZip = tasks.register<Exec>("sevenZip") {
    val tool = rootProject.file("../tool")
    val out = layout.buildDirectory.dir("7zip")
    inputs.files(File(tool, "build_7zip.sh"), File(tool, "7zip.patch"))
    outputs.dir(out)
    environment("ANDROID_NDK", android.ndkDirectory.path)
    commandLine("bash", File(tool, "build_7zip.sh").path, "android", out.get().asFile.path)
}
tasks.named("preBuild") { dependsOn(sevenZip) }

flutter {
    source = "../.."
}

dependencies {
    testImplementation("junit:junit:4.13.2")
}
