plugins {
    id("com.android.application")
}

android {
    namespace = "dev.fervflow.brazonative"
    compileSdk = 36
    buildToolsVersion = "36.0.0"
    ndkVersion = "28.2.13676358"

    defaultConfig {
        applicationId = "dev.fervflow.brazonative"
        minSdk = 36
        targetSdk = 36
        versionCode = 1
        versionName = "0.1.0-wp0"

        ndk {
            abiFilters += "arm64-v8a"
        }
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    buildTypes {
        release {
            isMinifyEnabled = false
        }
    }
}
