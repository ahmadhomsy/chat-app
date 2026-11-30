plugins {
    id("com.android.application")
    id("kotlin-android")
    id("dev.flutter.flutter-gradle-plugin")
    id("com.google.gms.google-services")
}

android {
    namespace = "com.example.chat_app"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = "28.2.13676358"
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_11
        targetCompatibility = JavaVersion.VERSION_11
    }

    kotlinOptions {
        jvmTarget = JavaVersion.VERSION_11.toString()
    }

    defaultConfig {
        applicationId = "com.example.chat_app"
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    flavorDimensions += "default"

    productFlavors {
        create("production") {
            dimension = "default"
            resValue(
                type = "string",
                name = "app_name",
                value = "ChatApp_Production"
            )
        }

        create("staging") {
            dimension = "default"
            applicationIdSuffix = ".staging"
            resValue(
                type = "string",
                name = "app_name",
                value = "ChatApp_Staging"
            )
        }

        create("development") {
            dimension = "default"
            applicationIdSuffix = ".dev"
            resValue(
                type = "string",
                name = "app_name",
                value = "ChatApp_Development"
            )
        }
    }

    buildTypes {
        getByName("release") {
            signingConfig = signingConfigs.getByName("debug")
        }
    }
}

flutter {
    source = "../.."
}

// Ensure development builds fail fast if src/development/google-services.json is missing,
// strictly preventing accidental fallback to root/production google-services.json.
tasks.configureEach {
    if (name.contains("Development", ignoreCase = true) && name.contains("GoogleServices", ignoreCase = true)) {
        doFirst {
            val devGoogleServices = file("src/development/google-services.json")
            if (!devGoogleServices.exists()) {
                throw GradleException(
                    "Missing development credentials: android/app/src/development/google-services.json is required for development flavor to prevent fallback to Production. Run powershell ./tool/generate_development_google_services.ps1 to generate it."
                )
            }
        }
    }
}
