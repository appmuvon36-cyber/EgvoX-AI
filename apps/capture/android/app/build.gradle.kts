import groovy.json.JsonSlurper
import java.util.Properties

plugins {
    alias(libs.plugins.android.application)
    alias(libs.plugins.kotlin.compose)
    alias(libs.plugins.ksp)
}

// Publishable values only. They come from capture.properties (git-ignored) or the environment; a build without them
// still works but shows the "not set up" screen instead of calling an unknown backend.
val captureProperties = Properties().apply {
    rootProject.file("capture.properties").takeIf { it.exists() }?.inputStream()?.use(::load)
}

fun publicValue(name: String): String =
    captureProperties.getProperty(name) ?: providers.environmentVariable(name).getOrElse("")

fun quoted(value: String): String = "\"" + value.replace("\\", "\\\\").replace("\"", "\\\"") + "\""

// Public keys of the server that signs recording instructions. While the shared file is empty, the app refuses every bundle.
fun signingKeys(): String {
    val file = rootProject.file("../../../packages/json-schemas/capture/signing-keys.json")
    val keys = (JsonSlurper().parse(file) as Map<*, *>)["keys"] as Map<*, *>
    return keys.entries.joinToString(",") { (id, hex) ->
        require(Regex("cap-[0-9]{6}-[0-9]{2}").matches("$id") && Regex("[0-9a-f]{64}").matches("$hex")) { "Invalid signing key $id" }
        // The private half of this RFC 8032 example is public.
        require(id != "cap-000000-00" && !"$hex".startsWith("d75a9801")) { "The test key must not be pinned" }
        "$id=$hex"
    }
}

android {
    namespace = "ai.egvox.capture"
    compileSdk {
        version = release(37) { minorApiLevel = 1 }
    }

    defaultConfig {
        // Placeholder until owner decision OD-C2 fixes the store identifier.
        applicationId = "ai.egvox.capture"
        // API 29 is the first level with the thermal status API that the recording checklist needs.
        minSdk = 29
        targetSdk = 36
        versionCode = 1
        versionName = "0.1.0"
        testInstrumentationRunner = "androidx.test.runner.AndroidJUnitRunner"
        buildConfigField("String", "API_URL", quoted(publicValue("EGVOX_API_URL")))
        buildConfigField("String", "SUPABASE_URL", quoted(publicValue("EGVOX_SUPABASE_URL")))
        buildConfigField("String", "SIGNING_KEYS", quoted(signingKeys()))
        buildConfigField("String", "SUPABASE_KEY", quoted(publicValue("EGVOX_SUPABASE_PUBLISHABLE_KEY")))
    }

    buildTypes {
        release {
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")
        }
    }

    buildFeatures {
        compose = true
        buildConfig = true
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    androidResources {
        generateLocaleConfig = true
        localeFilters += listOf("en", "in")
    }

    testOptions {
        unitTests.isIncludeAndroidResources = true
        unitTests.all {
            val examples = rootProject.file("../../../packages/json-schemas/capture/examples")
            it.inputs.dir(examples)
            it.systemProperty("egvox.examples", examples.absolutePath)
        }
    }

    lint {
        warningsAsErrors = true
        abortOnError = true
        // Versions are pinned and updated deliberately, not when a newer one appears.
        disable += setOf("GradleDependency", "NewerVersionAvailable", "AndroidGradlePluginVersion", "OldTargetApi")
        // Shared strings are generated for the whole phase, also those that only iOS shows.
        disable += "UnusedResources"
        // The owner has not supplied monochrome artwork for themed icons yet.
        disable += "MonochromeLauncherIcon"
    }
}

ksp {
    arg("room.schemaLocation", "$projectDir/schemas")
}

dependencies {
    implementation(project(":core"))
    implementation(platform(libs.compose.bom))
    implementation(libs.compose.foundation)
    implementation(libs.compose.material3)
    implementation(libs.compose.ui)
    implementation(libs.androidx.activity.compose)
    implementation(libs.androidx.appcompat)
    implementation(libs.androidx.core.splashscreen)
    implementation(libs.androidx.lifecycle.runtime.compose)
    implementation(libs.androidx.lifecycle.viewmodel.compose)
    implementation(libs.androidx.navigation.compose)
    implementation(libs.androidx.room.runtime)
    implementation(libs.androidx.room.ktx)
    ksp(libs.androidx.room.compiler)
    implementation(libs.androidx.sqlite)
    implementation(libs.androidx.camera.camera2)
    implementation(libs.androidx.camera.compose)
    implementation(libs.androidx.camera.lifecycle)
    implementation(libs.androidx.media3.container)
    implementation(libs.androidx.media3.muxer)
    implementation(libs.androidx.work.runtime)
    implementation(libs.sqlcipher.android)
    implementation(libs.kotlinx.coroutines.android)

    testImplementation(platform(libs.compose.bom))
    testImplementation(testFixtures(project(":core")))
    testImplementation(libs.junit)
    testImplementation(libs.robolectric)
    testImplementation(libs.androidx.test.core)
    testImplementation(libs.kotlinx.coroutines.test)
    testImplementation(libs.compose.ui.test.junit4)
    debugImplementation(libs.compose.ui.test.manifest)

    androidTestImplementation(libs.junit)
    androidTestImplementation(libs.androidx.test.core)
    androidTestImplementation(libs.androidx.test.runner)
    androidTestImplementation(libs.androidx.test.rules)
    androidTestImplementation(libs.androidx.test.ext.junit)
    androidTestImplementation(libs.kotlinx.coroutines.test)
}
