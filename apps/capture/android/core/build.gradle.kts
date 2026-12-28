plugins {
    `java-test-fixtures`
    alias(libs.plugins.kotlin.jvm)
    alias(libs.plugins.kotlin.serialization)
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
        allWarningsAsErrors = true
    }
}

java {
    sourceCompatibility = JavaVersion.VERSION_17
    targetCompatibility = JavaVersion.VERSION_17
}

dependencies {
    api(libs.kotlinx.coroutines.core)
    api(libs.kotlinx.serialization.json)
    api(libs.okhttp)
    implementation(libs.okhttp.coroutines)
    implementation(libs.bouncycastle)

    // Signs bundles with the published test key, for the tests of both modules.
    testFixturesImplementation(libs.bouncycastle)

    testImplementation(libs.junit)
    testImplementation(libs.kotlinx.coroutines.test)
    testImplementation(libs.okhttp.mockwebserver)
}

// Signing vectors and example documents are shared with the server and the iOS app, so the tests read the originals.
tasks.test {
    val contracts = layout.projectDirectory.dir("../../../../packages/json-schemas/capture").asFile
    inputs.dir(contracts)
    systemProperty("egvox.signingVectors", contracts.resolve("test-vectors/signing.json").absolutePath)
    systemProperty("egvox.vectors", contracts.resolve("test-vectors").absolutePath)
    systemProperty("egvox.examples", contracts.resolve("examples").absolutePath)
}
