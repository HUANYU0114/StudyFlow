plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "app.studyflow.mobile"
    compileSdk = flutter.compileSdkVersion
    buildToolsVersion = "36.0.0"
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    kotlinOptions {
        jvmTarget = JavaVersion.VERSION_17.toString()
    }

    defaultConfig {
        applicationId = "app.studyflow.publicrelease"
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    buildTypes.named("release") {
        // Keep the single-ABI package on Flutter's shared versionCode.
        ndk.abiFilters.clear()
        ndk.abiFilters.add("arm64-v8a")
    }
}

dependencies {
    implementation("androidx.webkit:webkit:1.12.1")
}

flutter {
    source = "../.."
}

// A Dart-only dependency restore can silently produce an APK without plugins.
tasks.named("preBuild") {
    doFirst {
        val registration = file("src/main/java/io/flutter/plugins/GeneratedPluginRegistrant.java")
        val source = if (registration.isFile) registration.readText() else ""
        for ((module, plugin) in mapOf("file_picker" to "FilePickerPlugin", "mobile_scanner" to "MobileScannerPlugin")) {
            check(rootProject.findProject(":$module") != null && source.contains(".$plugin(")) {
                "Missing Android plugin $module. Run flutter pub get in app before building."
            }
        }
    }
}
