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
        versionCode = 8
        versionName = "0.7.0-gate4.3"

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

    packaging {
        jniLibs {
            // Extract native libraries to nativeLibraryDir so libdexec.so is an
            // executable file there (W^X-safe entry point for targetSdk >= 29).
            useLegacyPackaging = true
        }
    }
}
