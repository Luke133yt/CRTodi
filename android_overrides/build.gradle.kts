plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    packaging {
        jniLibs {
            useLegacyPackaging = true
        }
    }

    namespace = "dev.crtodi.crtodi"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "dev.crtodi.crtodi"
        minSdk = 24
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    // Same persistent release key for every build so a newer APK installs
    // in place over the previous one (no uninstall / package conflict).
    // tool/build.py setup copies android_overrides/keystore here.
    val keystoreFile = file("keystore/crtodi-release.keystore")
    require(keystoreFile.exists()) {
        "CRTodi release keystore is missing at ${keystoreFile.absolutePath}. " +
            "Run 'python tool/build.py setup' before building the APK."
    }
    signingConfigs {
        create("release") {
            storeFile = keystoreFile
            storePassword = "crtodi123"
            keyAlias = "crtodi"
            keyPassword = "crtodi123"
        }
    }
    buildTypes {
        release {
            signingConfig = signingConfigs.getByName("release")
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
