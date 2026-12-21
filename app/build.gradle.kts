plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
}
android {
    namespace = "com.example.ubrowser"
    compileSdk = 36
    defaultConfig {
        applicationId = "com.example.ubrowser"
        minSdk = 24
        targetSdk = 34
        versionCode = 8
        versionName = "2.6"
    }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    kotlinOptions { jvmTarget = "17" }
}
