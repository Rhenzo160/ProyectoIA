plugins {
    id("com.android.application")
    id("kotlin-android")
    id("dev.flutter.flutter-gradle-plugin")
}

layout.buildDirectory.set(rootProject.layout.buildDirectory.dir(project.name))

android {
    namespace = "com.example.reproductor_nuevo"
    compileSdk = 36 // Manteniendo tu versión para sqflite y compatibilidad
    ndkVersion = "28.2.13676358"

    compileOptions {
        isCoreLibraryDesugaringEnabled = true
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    // CORRECCIÓN: En Gradle moderno .kts dentro de android, se usa kotlinOptions para el target
    kotlinOptions {
        jvmTarget = "17"
    }

    defaultConfig {
        applicationId = "com.example.reproductor_nuevo"
        minSdk = flutter.minSdkVersion
        targetSdk = 36
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }
}

dependencies {
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
    implementation("androidx.media:media:1.7.0")
}

flutter {
    source = "../.."
}