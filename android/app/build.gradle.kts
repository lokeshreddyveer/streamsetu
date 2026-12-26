plugins {
    alias(libs.plugins.android.application)
    alias(libs.plugins.kotlin.android)
    alias(libs.plugins.kotlin.compose)
    alias(libs.plugins.ksp)
    alias(libs.plugins.hilt)
}

import java.util.Properties
import java.security.SecureRandom
import java.security.MessageDigest

// Signing: put the key details in android/keystore.properties (never committed): storeFile, storePassword, keyAlias, keyPassword.
val keystoreProps = Properties().also { p -> rootProject.file("keystore.properties").takeIf { it.exists() }?.inputStream()?.use { p.load(it) } }

android {
    namespace = "app.streamsetu.tv"
    compileSdk = 35
    defaultConfig {
        applicationId = "app.streamsetu.tv"
        minSdk = 22
        targetSdk = 35
        // Override on the command line: -PappVersionCode=12 -PappVersionName=1.0.0
        versionCode = (project.findProperty("appVersionCode") as String?)?.toIntOrNull() ?: 1
        versionName = (project.findProperty("appVersionName") as String?) ?: "0.2.0"
        // In-app updating from GitHub releases. Turn it off (-PselfUpdate=false) for a build that goes through a store, which updates apps itself.
        buildConfigField("boolean", "SELF_UPDATE", ((project.findProperty("selfUpdate") as String?) != "false" && !project.hasProperty("storeBuild")).toString())
        // A build for a store (-PstoreBuild): no Stalker / MAG portal connection type on the setup screens, and no permission to install packages (the in-app updater is off there too, see selfUpdate).
        // The GitHub and Fire TV build leaves all of this on. The permission is a placeholder: the store build points it at one the manifest already holds, so it is not requested.
        val storeBuild = project.hasProperty("storeBuild")
        buildConfigField("boolean", "STORE_BUILD", storeBuild.toString())
        manifestPlaceholders["installPackagesPermission"] = if (storeBuild) "android.permission.ACCESS_NETWORK_STATE" else "android.permission.REQUEST_INSTALL_PACKAGES"
        buildConfigField("boolean", "FRAME_LOG", "false")          // frame timing and key latency in the log; on for the benchmark build
        ndk { abiFilters += listOf("arm64-v8a", "armeabi-v7a") }       // Fire TV and Android TV boxes are ARM
        // Sports is switched off in the app unless a build asks for it with -PsportsEnabled=true. One flag for the code (SportsFeature) and for the two Sports receivers in the manifest.
        val sportsOn = (project.findProperty("sportsEnabled") as String?) == "true"
        buildConfigField("boolean", "SPORTS_ENABLED", sportsOn.toString())
        manifestPlaceholders["sportsReceiversEnabled"] = sportsOn.toString()
    }
    signingConfigs {
        if (keystoreProps.containsKey("storeFile")) create("release") {
            storeFile = rootProject.file(keystoreProps.getProperty("storeFile")); storePassword = keystoreProps.getProperty("storePassword")
            keyAlias = keystoreProps.getProperty("keyAlias"); keyPassword = keystoreProps.getProperty("keyPassword")
        }
    }
    buildTypes {
        // A debuggable build signed with the release key, for trying the in-app updater on a device without uninstalling. Not distributed.
        create("selftest") {
            initWith(getByName("release"))
            signingConfig = signingConfigs.findByName("release") ?: signingConfigs.getByName("debug")
            isDebuggable = true; isMinifyEnabled = false; isShrinkResources = false
            matchingFallbacks += "release"
        }
        // For measuring speed and memory the way the shipped app runs: not debuggable, R8 and resource shrinking, the release Compose settings, its own package id so it
        // sits beside the real app, signed with the debug key, no updater, and frame timing written to the log (adb logcat -s Motion). Profileable from the manifest, so
        // Perfetto and the profiler can see it. Never distributed. A debug build is for diagnostics only: its lazy lists are much slower than the shipped ones.
        create("benchmark") {
            initWith(getByName("release"))
            isDebuggable = false; isMinifyEnabled = !project.hasProperty("noMinify"); isShrinkResources = !project.hasProperty("noMinify")          // -PnoMinify keeps the names, so a stack sample says which function it is
            applicationIdSuffix = ".benchmark"; versionNameSuffix = "-benchmark"
            signingConfig = signingConfigs.getByName("debug")
            matchingFallbacks += "release"
            buildConfigField("boolean", "SELF_UPDATE", "false")
            buildConfigField("boolean", "FRAME_LOG", "true")
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")
        }
        release {
            // Signed with the release key. Without keystore.properties there is none, and the build stops (see the check below) instead of quietly using the debug key.
            signingConfig = signingConfigs.findByName("release") ?: signingConfigs.getByName("debug")
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")
        }
    }
    compileOptions {
        // java.time (dates and times) is used across the app but only exists from Android 8; desugaring brings it to 5.1 and up.
        isCoreLibraryDesugaringEnabled = true
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    kotlinOptions { jvmTarget = "17"; freeCompilerArgs += "-opt-in=androidx.compose.ui.ExperimentalComposeUiApi" }
    buildFeatures { compose = true; buildConfig = true }
    sourceSets.getByName("debug").assets.srcDir("$rootDir/core-database/schemas")          // the saved database layouts of every version, for the upgrade tests
    testOptions {
        unitTests {
            isIncludeAndroidResources = true; isReturnDefaultValues = true
            // Sports is switched off (BuildConfig.SPORTS_ENABLED), so its tests are not part of the gate; `-PwithSports` runs them. SportsDisabledTests (the proof that it is off) always runs.
            all { t -> if (!project.hasProperty("withSports") && (project.findProperty("sportsEnabled") as String?) != "true") t.filter { excludeTestsMatching("*.sports.*"); excludeTestsMatching("*Sports*Tests") } }
            // One long-lived test JVM slows down as Robolectric and Compose state builds up: after a few hundred tests the Compose UI tests time out ("app not idle")
            // and the run stalls. A fresh JVM for every test class (forkEvery counts classes), four at a time: a Compose focus test went 'not idle' only when classes shared a JVM in one particular order, run the whole suite in about a minute with every test passing.
            // Each test JVM gets 1.5 GB: with 512 MB the batch that builds the whole app (AppContainerLifetimeTest) ran out of memory and the Compose tests sharing
            // its JVM then timed out.
            all { t -> t.maxParallelForks = 4; t.setForkEvery((project.findProperty("testForkEvery") as String?)?.toLongOrNull() ?: 8L);  /* -PtestForkEvery=1 restores one JVM per class */ t.maxHeapSize = "1536m" }
        }
    }       // the Compose UI tests run on the JVM with Robolectric
}

// Opt-in only (`-PcomposeMetrics`): writes the Compose compiler's reports (which composables skip, which parameters are unstable) to app/build/compose_compiler. Default builds are unchanged.
if (providers.gradleProperty("composeMetrics").isPresent) {
    composeCompiler {
        reportsDestination = layout.buildDirectory.dir("compose_compiler")
        metricsDestination = layout.buildDirectory.dir("compose_compiler")
    }
}

dependencies {
    // Guava comes in through media3 (ExoPlayer) at 33.3.1-android, which has a reported vulnerability (GHSA-xxph-c9ww-hj94: reading an untrusted Java-serialized Guava collection can allocate
    // gigabytes). The app never deserializes Java streams into Guava collections, but the release check (Scripts/audit-dependencies.py) rightly stops for it. 33.7.2-android is the first fixed version,
    // the same major version, so it is API compatible; remove this when media3 itself asks for 33.7.2 or later.
    constraints { implementation("com.google.guava:guava:33.7.2-android") { because("GHSA-xxph-c9ww-hj94") } }
    coreLibraryDesugaring(libs.desugar.jdk.libs)
    implementation(project(":data"))
    implementation(project(":core-ui"))
    implementation(libs.androidx.core.ktx)
    implementation(libs.androidx.activity.compose)
    implementation(libs.androidx.lifecycle.runtime)
    implementation(libs.androidx.lifecycle.viewmodel.compose)
    implementation(libs.androidx.lifecycle.runtime.compose)
    implementation(platform(libs.compose.bom))
    implementation(libs.compose.ui)
    implementation(libs.compose.foundation)
    implementation(libs.compose.material.icons)
    implementation(libs.media3.ui)
    implementation(libs.coil.compose)
    implementation(libs.kotlinx.coroutines.android)
    implementation(libs.hilt.android)
    ksp(libs.hilt.compiler)
    implementation(libs.hilt.navigation.compose)
    implementation(libs.androidx.navigation.compose)          // no direct import: hilt-navigation-compose (hiltViewModel) needs it, and this pins the newer version instead of the old one it asks for
    implementation(libs.workmanager)
    implementation(libs.zxing)
    testImplementation(libs.junit)
    testImplementation(libs.hilt.testing)          // runs the real Hilt graph in a test (AppContainerLifetimeTest)
    kspTest(libs.hilt.compiler)
    testImplementation(libs.test.json)
    testImplementation(platform(libs.compose.bom))
    testImplementation("androidx.compose.ui:ui-test-junit4")
    testImplementation(libs.test.robolectric)
    testImplementation(libs.room.testing)
    testImplementation(libs.test.core)
    debugImplementation("androidx.compose.ui:ui-test-manifest")
    implementation(libs.profileinstaller)       // installs the precompiled start-up profile (ours and Compose's) so the first scroll is not the slow one
}

// A release build must carry the release certificate: an APK signed with the debug key cannot be updated by the real one. For a throwaway test build pass -PallowDebugSigned=true.
gradle.taskGraph.whenReady {
    val buildsRelease = allTasks.any { it.project == project && it.name in setOf("assembleRelease", "bundleRelease", "packageRelease") }
    if (buildsRelease && !keystoreProps.containsKey("storeFile") && project.findProperty("allowDebugSigned") != "true") {
        throw GradleException("No release keystore: create android/keystore.properties, or pass -PallowDebugSigned=true for a build that is only for testing and must not be distributed.")
    }
}

// The built-in service keys (optional): the TMDB read token, the fanart.tv key and the TheTVDB key. Each is read from its environment variable, or from the file named by a -P property, or
// from the private keys folder, never from the repository, and written only as scrambled numbers (chunks XOR a random mask kept in a second file) into a generated source under build/ (ignored by git).
// A build without a key still works: the generated code then returns nothing. A key is never printed or logged; Gradle only sees its hash (to know when to regenerate).
fun registerBuiltInKey(label: String, obj: String, envName: String, propName: String, keyFile: String, valid: (String) -> Boolean) {
    val genDir = layout.buildDirectory.dir("generated/streamsetu-${label.lowercase()}/kotlin")
    val task = tasks.register("generateBuiltIn$obj") {
        val fileProp = (project.findProperty(propName) as String?)?.let { File(it) }
        val keysDir = File(System.getenv("STREAMSETU_KEYS_DIR")?.takeIf { it.isNotEmpty() } ?: (System.getProperty("user.home") + "/Documents/keys"))
        val key: String = (System.getenv(envName)?.trim()?.takeIf { it.isNotEmpty() } ?: fileProp?.takeIf { it.isFile }?.readText()?.trim()?.takeIf { it.isNotEmpty() }
            ?: keysDir.resolve(keyFile).takeIf { it.isFile }?.readText()?.trim()?.takeIf { it.isNotEmpty() } ?: "")
            .takeIf { it.none { c -> c.isWhitespace() } && valid(it) } ?: ""
        inputs.property("keyDigest", MessageDigest.getInstance("SHA-256").digest(key.toByteArray()).joinToString("") { "%02x".format(it) })
        outputs.dir(genDir)
        doLast {
            val dir = genDir.get().asFile.resolve("app/streamsetu/tv").also { it.mkdirs() }
            if (key.isEmpty()) {
                dir.resolve("BuiltIn$obj.kt").writeText("package app.streamsetu.tv\n\n/** Generated. This build has no built-in $label key. */\ninternal object BuiltIn$obj { fun token(): String? = null }\n")
                dir.resolve("BuiltIn${obj}Mask.kt").writeText("package app.streamsetu.tv\n\ninternal object BuiltIn${obj}Mask { fun mask(): IntArray = IntArray(0) }\n")
            } else {
                val bytes = key.toByteArray(Charsets.UTF_8)
                val mask = ByteArray(37).also { SecureRandom().nextBytes(it) }
                val x = ByteArray(bytes.size) { (bytes[it].toInt() xor mask[it % mask.size].toInt()).toByte() }
                val parts = 5; val size = (x.size + parts - 1) / parts
                val chunks = (0 until parts).map { i -> x.copyOfRange(minOf(i * size, x.size), minOf((i + 1) * size, x.size)) }
                fun ints(b: ByteArray) = b.joinToString(", ") { (it.toInt() and 0xff).toString() }
                val sb = StringBuilder("package app.streamsetu.tv\n\n/** Generated, not committed. Scrambled data only; put together in memory when a request is made. */\ninternal object BuiltIn$obj {\n")
                chunks.forEachIndexed { i, c -> sb.append("    private fun c$i() = intArrayOf(${ints(c)})\n") }
                sb.append("    fun token(): String? {\n        val m = BuiltIn${obj}Mask.mask(); if (m.isEmpty()) return null\n        val all = (c0() + c1() + c2() + c3() + c4())\n        val out = ByteArray(all.size) { (all[it] xor m[it % m.size]).toByte() }\n        return String(out, Charsets.UTF_8)\n    }\n}\n")
                dir.resolve("BuiltIn$obj.kt").writeText(sb.toString())
                dir.resolve("BuiltIn${obj}Mask.kt").writeText("package app.streamsetu.tv\n\ninternal object BuiltIn${obj}Mask { fun mask(): IntArray = intArrayOf(${ints(mask)}) }\n")
            }
        }
    }
    android.sourceSets.getByName("main").java.srcDir(genDir)
    tasks.named("preBuild") { dependsOn(task) }
}
registerBuiltInKey("tmdb", "Tmdb", "STREAMSETU_TMDB_TOKEN", "tmdbTokenFile", "tmdb-read-token.txt") { it.startsWith("eyJ") && it.count { c -> c == '.' } == 2 }
registerBuiltInKey("fanart", "Fanart", "STREAMSETU_FANART_KEY", "fanartKeyFile", "fanart-api-key.txt") { it.length in 24..64 }
registerBuiltInKey("tvdb", "Tvdb", "STREAMSETU_TVDB_KEY", "tvdbKeyFile", "thetvdb-api-key.txt") { it.length in 24..64 }

// What's New is one file for every app (macos/Resources/WhatsNew.json, its "android" entries): copied into the app's assets at each build.
val whatsNewAssets = layout.buildDirectory.dir("generated/whatsnew")
val copyWhatsNew by tasks.registering(Copy::class) {
    from(rootProject.file("../macos/Resources/WhatsNew.json"))
    into(whatsNewAssets)
}
android.sourceSets.getByName("main").assets.srcDir(whatsNewAssets)
tasks.named("preBuild") { dependsOn(copyWhatsNew) }

