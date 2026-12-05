import java.util.Properties
import java.io.FileInputStream

plugins {
    id("com.android.application")
    id("kotlin-android")
    id("dev.flutter.flutter-gradle-plugin")
    id("com.google.gms.google-services")
}

// Load signing properties from key.properties (local) or environment variables (CI)
val keyPropertiesFile = rootProject.file("key.properties")
val keyProperties = Properties()

if (keyPropertiesFile.exists()) {
    keyProperties.load(FileInputStream(keyPropertiesFile))
}

android {
    namespace = "com.cropeye.app"
    // Google Play: updates must target Android 16 (API 36)+.
    compileSdk = 36
    ndkVersion = "28.2.13676358"

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
        isCoreLibraryDesugaringEnabled = true
    }

    kotlinOptions {
        jvmTarget = JavaVersion.VERSION_17.toString()
    }

    signingConfigs {
        create("release") {
            // CI: use environment variables; local: use key.properties
            keyAlias = System.getenv("KEY_ALIAS")
                ?: keyProperties.getProperty("keyAlias")
            keyPassword = System.getenv("KEY_PASSWORD")
                ?: keyProperties.getProperty("keyPassword")
            storePassword = System.getenv("STORE_PASSWORD")
                ?: keyProperties.getProperty("storePassword")

            val storeFilePath = System.getenv("KEYSTORE_PATH")
                ?: keyProperties.getProperty("storeFile")
            if (storeFilePath != null) {
                storeFile = file(storeFilePath)
            }
        }
    }

    defaultConfig {
        applicationId = "com.cropeye.app"
        minSdk = 24
        targetSdk = 36
        // Keep these explicit so Play Console sees API 36 even if a plugin
        // defaults lower — the merged app manifest uses this value.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        multiDexEnabled = true
        // Ship only 64-bit ARM in the AAB. Play already splits ABIs; this
        // drops armeabi-v7a / x86 / x86_64 native libs from the bundle and
        // shrinks download size for modern devices (vast majority of users).
        ndk {
            abiFilters += listOf("arm64-v8a")
        }
    }

    buildTypes {
        release {
            signingConfig = signingConfigs.getByName("release")
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro"
            )
        }
    }
}

flutter {
    source = "../.."
}

dependencies {
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
}
