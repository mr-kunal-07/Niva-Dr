plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val speechBuild = rootProject.file("../build/tinyasr")

android {
    sourceSets.getByName("main") {
        assets.srcDir(speechBuild.resolve("assets"))
        jniLibs.srcDir(speechBuild.resolve("jniLibs"))
    }
    namespace = "in.nivaclinic.niva_clinic"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "in.nivaclinic.niva_clinic"
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        create("clinic") {
            val path = System.getenv("NIVA_KEYSTORE")
            if (!path.isNullOrBlank()) {
                storeFile = file(path)
                storePassword = System.getenv("NIVA_KEY_PASSWORD")
                keyAlias = "niva"
                keyPassword = System.getenv("NIVA_KEY_PASSWORD")
            }
        }
    }

    buildTypes {
        release {
            signingConfig = signingConfigs.getByName("clinic")
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}

tasks.named("preBuild") {
    doFirst {
        val files = listOf("arm64-v8a", "armeabi-v7a", "x86_64").map { "jniLibs/$it/libniva_asr.so" } +
            listOf("en-ru-uk.tzf", "hi-mr-ur.tzf", "silero_vad.onnx", "NOTICE.txt").map { "assets/tinyasr/$it" }
        check(files.all { speechBuild.resolve(it).isFile }) {
            "Missing TinyASR assets. Run Build TinyASR.ps1 in mobile apk before assembling the app."
        }
    }
}
