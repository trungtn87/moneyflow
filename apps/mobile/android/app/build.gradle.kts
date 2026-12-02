import java.security.KeyStore
import java.security.MessageDigest
import java.util.Base64
import java.util.Locale

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val releaseSigning = listOf(
    "MONEYFLOW_KEYSTORE_FILE",
    "MONEYFLOW_KEYSTORE_PASSWORD",
    "MONEYFLOW_KEY_ALIAS",
    "MONEYFLOW_KEY_PASSWORD",
    "MONEYFLOW_RELEASE_CERT_SHA256",
).associateWith { providers.environmentVariable(it).orNull }
val keystorePath = releaseSigning["MONEYFLOW_KEYSTORE_FILE"]
val releaseKeystore = keystorePath?.takeIf { it.isNotBlank() }?.let { file(it) }

val verifyMoneyFlowReleaseSigning = tasks.register("verifyMoneyFlowReleaseSigning") {
    doLast {
        val missing = releaseSigning.filterValues { it.isNullOrBlank() }.keys
        check(missing.isEmpty()) {
            "Missing MoneyFlow release signing configuration: ${missing.joinToString()}"
        }
        val expected = releaseSigning.getValue("MONEYFLOW_RELEASE_CERT_SHA256")!!
            .replace(":", "").lowercase(Locale.ROOT)
        check(expected.matches(Regex("[0-9a-f]{64}"))) {
            "MONEYFLOW_RELEASE_CERT_SHA256 must be a SHA-256 certificate fingerprint."
        }
        check(releaseKeystore != null && releaseKeystore.isFile) {
            "MONEYFLOW_KEYSTORE_FILE must point to the approved release keystore."
        }
        val alias = releaseSigning.getValue("MONEYFLOW_KEY_ALIAS")!!
        val store = KeyStore.getInstance(
            releaseKeystore,
            releaseSigning.getValue("MONEYFLOW_KEYSTORE_PASSWORD")!!.toCharArray(),
        )
        check(store.entryInstanceOf(alias, KeyStore.PrivateKeyEntry::class.java)) {
            "MONEYFLOW_KEY_ALIAS must identify a private signing key."
        }
        val digest = MessageDigest.getInstance("SHA-256")
            .digest(store.getCertificate(alias).encoded)
            .joinToString("") { "%02x".format(it) }
        check(digest == expected) {
            "The MoneyFlow signing certificate does not match the approved SHA-256 fingerprint."
        }
    }
}

tasks.matching { it.name == "preReleaseBuild" }.configureEach {
    dependsOn(verifyMoneyFlowReleaseSigning)
}

val cloudSyncEnabled = providers.gradleProperty("dart-defines").orNull.orEmpty()
    .split(",")
    .any { encoded ->
        runCatching { String(Base64.getDecoder().decode(encoded), Charsets.UTF_8) }
            .getOrNull()?.startsWith("MONEYFLOW_API_URL=https://") == true
    }

android {
    namespace = "vn.tnt.moneyflow"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    if (cloudSyncEnabled) {
        sourceSets.getByName("release").manifest.srcFile("src/cloud/AndroidManifest.xml")
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        isCoreLibraryDesugaringEnabled = true
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "vn.tnt.moneyflow"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = maxOf(24, flutter.minSdkVersion)
        targetSdk = flutter.targetSdkVersion
        if (providers.gradleProperty("split-per-abi").orNull != "true") {
            val flutterAbis = mapOf(
                "android-arm" to "armeabi-v7a",
                "android-arm64" to "arm64-v8a",
                "android-x64" to "x86_64",
            )
            val targets = providers.gradleProperty("target-platform").orNull?.split(",")
                ?: flutterAbis.keys.toList()
            ndk.abiFilters.addAll(targets.map { flutterAbis.getValue(it) })
        }
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    if (releaseKeystore != null) {
        signingConfigs.create("moneyflowRelease") {
            storeFile = releaseKeystore
            storePassword = releaseSigning["MONEYFLOW_KEYSTORE_PASSWORD"]
            keyAlias = releaseSigning["MONEYFLOW_KEY_ALIAS"]
            keyPassword = releaseSigning["MONEYFLOW_KEY_PASSWORD"]
        }
    }

    buildTypes {
        release {
            signingConfig = signingConfigs.findByName("moneyflowRelease")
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

dependencies {
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.5")
}
