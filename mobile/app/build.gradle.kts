import org.jetbrains.kotlin.gradle.dsl.JvmTarget
import java.util.Properties

plugins {
    alias(libs.plugins.android.application)
    alias(libs.plugins.kotlin.compose)
}

// Firebase se zapne, jen když je k dispozici google-services.json (není v gitu): app/ pro všechny buildy,
// nebo app/src/release/ jen pro release (projekt Firebase pak nepotřebuje aplikaci cz.usharik.statika.debug).
// Bez něj se aplikace sestaví také – analytika a hlášení pádů pak nic nedělají.
val hasFirebaseConfig = file("google-services.json").exists() || file("src/release/google-services.json").exists()
if (hasFirebaseConfig) {
    apply(plugin = libs.plugins.google.services.get().pluginId)
    apply(plugin = libs.plugins.firebase.crashlytics.plugin.get().pluginId)
    // debug bez vlastní konfigurace jen varuje (aplikace pak Firebase nespustí – viz AndroidServices)
    extensions.configure<com.google.gms.googleservices.GoogleServicesPlugin.GoogleServicesPluginConfig>("googleServices") {
        missingGoogleServicesStrategy = com.google.gms.googleservices.GoogleServicesPlugin.MissingGoogleServicesStrategy.WARN
    }
}

// Verze z kořenového souboru VERSION ve tvaru MAJOR.MINOR → versionCode = MAJOR * 100 + MINOR.
val versionStr = rootProject.file("VERSION").readText().trim()
val (vMajor, vMinor) = versionStr.split(".").map { it.toInt() }

// Skutečná ID AdMob a podpisový klíč:
//  1) z prostředí – Infisical přes `scripts/release.sh` (msec): ANDROID_UPLOAD_* a ADMOB_*; tak se sestavuje vydání;
//  2) záložní cesta jen pro ruční `./gradlew`: klíče statika.* v local.properties nebo ~/.gradle/gradle.properties
//     (resp. -Pstatika.*). Podpis z ní se použije, jen když není ANDROID_UPLOAD_KEYSTORE_PATH, a ohlásí se varováním.
// Bez obojího se použijí testovací ID Googlu a release zůstane nepodepsaný (viz kontrola níže).
val localProps = Properties().apply {
    val f = rootProject.file("local.properties")
    if (f.exists()) f.inputStream().use { load(it) }
}
fun secret(name: String): String? = localProps.getProperty(name) ?: providers.gradleProperty(name).orNull
fun env(name: String): String? = providers.environmentVariable(name).orNull?.takeIf { it.isNotBlank() }

// Zkouška nanečisto (fastlane `dry_run:true` → -Pmsec.dryRun=true) nesmí nic poslat ani do Firebase:
// plugin Crashlytics jinak nahrává mapping R8 při každém release sestavení.
val msecDryRun = providers.gradleProperty("msec.dryRun").map { it == "true" }.getOrElse(false)

val envKeystore = env("ANDROID_UPLOAD_KEYSTORE_PATH")
val legacyKeystore = if (envKeystore == null) secret("statika.signing.storeFile") else null
val admobAppId = env("ADMOB_APP_ID") ?: secret("statika.admob.appId")
val admobBannerId = env("ADMOB_BANNER_ID") ?: secret("statika.admob.bannerId")
val admobInterstitialId = env("ADMOB_INTERSTITIAL_ID") ?: secret("statika.admob.interstitialId")

val testAppId = "ca-app-pub-3940256099942544~3347511713"
val testBanner = "ca-app-pub-3940256099942544/6300978111"
val testInterstitial = "ca-app-pub-3940256099942544/1033173712"

val gitHash: String = runCatching {
    providers.exec {
        commandLine("git", "rev-parse", "--short", "HEAD")
        isIgnoreExitValue = true
    }.standardOutput.asText.get().trim()
}.getOrDefault("").ifEmpty { "unknown" }

// Release pro Google Play nesmí tiše vzniknout s testovacími reklamami nebo bez podpisu.
// Zkušební release (CI, emulátor): -Pstatika.allowTestAds=true
gradle.taskGraph.whenReady {
    val release = allTasks.any { it.project == project && (it.name == "bundleRelease" || it.name == "assembleRelease") }
    val allowed = providers.gradleProperty("statika.allowTestAds").orNull == "true"
    if (release && !allowed) {
        val missing = listOfNotNull(
            "ADMOB_APP_ID".takeIf { admobAppId == null },
            "ADMOB_BANNER_ID".takeIf { admobBannerId == null },
            "ADMOB_INTERSTITIAL_ID".takeIf { admobInterstitialId == null },
            "ANDROID_UPLOAD_KEYSTORE_PATH".takeIf { envKeystore == null && legacyKeystore == null },
        )
        if (missing.isNotEmpty()) throw GradleException(
            "Release bez $missing – spusť ho přes scripts/release.sh (Infisical), nebo zkušebně -Pstatika.allowTestAds=true"
        )
    }
    if (release && legacyKeystore != null) {
        logger.warn("WARNING: legacy signing – release se podepisuje klíčem ze statika.signing.* (local.properties / -P), " +
            "ne z Infisicalu. Vydání do obchodu jde jen přes scripts/release.sh.")
    }
}

android {
    namespace = "cz.usharik.statika"
    compileSdk {
        version = release(37) { minorApiLevel = 1 }
    }

    defaultConfig {
        applicationId = "cz.usharik.statika"
        minSdk = 24
        targetSdk = 36
        versionCode = vMajor * 100 + vMinor
        versionName = versionStr
        buildConfigField("String", "GIT_HASH", "\"$gitHash\"")
        buildConfigField("boolean", "HAS_FIREBASE", hasFirebaseConfig.toString())
        // ID testovacích zařízení AdMob (z logcatu „setTestDeviceIds…“), oddělená čárkou – na nich i release
        // s pravými ID dostává jen testovací reklamy (vlastní telefon, emulátor pro snímky obrazovky)
        buildConfigField("String", "ADMOB_TEST_DEVICES", "\"${secret("statika.admob.testDevices").orEmpty()}\"")
    }

    signingConfigs {
        if (envKeystore != null) {
            // Infisical (msec): klíč pro nahrávání do Google Play
            create("release") {
                storeFile = file(envKeystore)
                storePassword = providers.environmentVariable("ANDROID_UPLOAD_KEYSTORE_PASSWORD").get()
                keyAlias = providers.environmentVariable("ANDROID_UPLOAD_KEY_ALIAS").get()
                keyPassword = providers.environmentVariable("ANDROID_UPLOAD_KEY_PASSWORD").get()
            }
        } else if (legacyKeystore != null) {
            // záložní cesta (ruční sestavení); lanes pro vydání ji nepoužívají
            create("release") {
                storeFile = file(legacyKeystore)
                storePassword = secret("statika.signing.storePassword")
                keyAlias = secret("statika.signing.keyAlias")
                keyPassword = secret("statika.signing.keyPassword")
            }
        }
    }

    buildTypes {
        debug {
            applicationIdSuffix = ".debug"
            manifestPlaceholders["ADMOB_APP_ID"] = testAppId
            buildConfigField("String", "BANNER_ID", "\"$testBanner\"")
            buildConfigField("String", "INTERSTITIAL_ID", "\"$testInterstitial\"")
        }
        release {
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")
            signingConfig = signingConfigs.findByName("release")
            if (hasFirebaseConfig) {
                configure<com.google.firebase.crashlytics.buildtools.gradle.CrashlyticsExtension> {
                    mappingFileUploadEnabled = !msecDryRun
                }
            }
            manifestPlaceholders["ADMOB_APP_ID"] = admobAppId ?: testAppId
            buildConfigField("String", "BANNER_ID", "\"${admobBannerId ?: testBanner}\"")
            buildConfigField("String", "INTERSTITIAL_ID", "\"${admobInterstitialId ?: testInterstitial}\"")
        }
    }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_21
        targetCompatibility = JavaVersion.VERSION_21
    }
    kotlin {
        compilerOptions { jvmTarget.set(JvmTarget.JVM_21) }
    }
    buildFeatures {
        compose = true
        buildConfig = true
    }
    bundle {
        // jazyk se přepíná v aplikaci, nezávisle na systému
        language { enableSplit = false }
    }
}

dependencies {
    implementation(project(":shared"))
    implementation(libs.cmp.runtime)
    implementation(libs.cmp.ui)
    implementation(libs.cmp.foundation)
    implementation(libs.androidx.core.ktx)
    implementation(libs.androidx.activity.compose)
    implementation(libs.androidx.lifecycle.runtime.ktx)
    implementation(libs.kotlinx.coroutines.android)

    implementation(platform(libs.firebase.bom))
    implementation(libs.firebase.analytics)
    implementation(libs.firebase.crashlytics)
    implementation(libs.play.services.ads)
    implementation(libs.work.runtime)
    implementation(libs.ump)
    implementation(libs.play.billing.ktx)

    testImplementation(libs.junit)
}
