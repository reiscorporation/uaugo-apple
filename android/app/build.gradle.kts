import java.util.Properties

plugins {
    id("com.android.application")
    // START: FlutterFire Configuration
    id("com.google.gms.google-services")
    // Crashlytics: envia o mapa do R8 para os erros nativos ficarem legíveis.
    id("com.google.firebase.crashlytics")
    // END: FlutterFire Configuration
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "helpaitech.comboio"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "helpaitech.comboio"
        manifestPlaceholders["appLabel"] = "UauGo"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    // Chave de upload da Google Play: android/key.properties (fora do git)
    // aponta para o arquivo .jks guardado à parte (docs/lojas.md). Sem esse
    // arquivo, a versão final é assinada com a chave de teste (só para rodar).
    val keyProps = Properties().apply {
        val f = rootProject.file("key.properties")
        if (f.exists()) f.inputStream().use { load(it) }
    }
    signingConfigs {
        if (keyProps.containsKey("storeFile")) {
            create("upload") {
                storeFile = file(keyProps.getProperty("storeFile"))
                storePassword = keyProps.getProperty("storePassword")
                keyAlias = keyProps.getProperty("keyAlias")
                keyPassword = keyProps.getProperty("keyPassword")
            }
        }
    }

    buildTypes {
        // Versão de teste pelo cabo (debug): app separado "UauGo2"
        // (helpaitech.comboio.v2), convive com o UauGo da Play no Galaxy.
        debug {
            applicationIdSuffix = ".v2"
            manifestPlaceholders["appLabel"] = "UauGo2"
        }
        release {
            // Testar a versão otimizada como UauGo2 (nunca para a loja):
            // UAUGO2=1 flutter build apk --release ...
            if (System.getenv("UAUGO2") == "1") {
                applicationIdSuffix = ".v2"
                manifestPlaceholders["appLabel"] = "UauGo2"
            }
            signingConfig = signingConfigs.findByName("upload")
                ?: signingConfigs.getByName("debug")
            // Regras extras do R8 (Firebase App Check, voz offline).
            proguardFiles("proguard-rules.pro")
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
    // Comandos de voz offline (opcional; o modelo é baixado só quando o piloto liga).
    implementation("com.alphacephei:vosk-android:0.3.75")
    // Modo carro (Android Auto): UauGoCarAppService.kt.
    implementation("androidx.car.app:app:1.4.0")
    // 31/12: sem ele o microfone do carro (CarAudioRecord) nunca abria.
    implementation("androidx.car.app:app-projected:1.4.0")
    // Mapa do Google (ainda usado em telas do celular).
    implementation("com.google.android.gms:play-services-maps:20.0.0")
    // Mapa próprio na tela do carro (CarMapView.kt, 08/12): o MESMO MapLibre
    // do plugin maplibre_gl (renderer opengl, mesma versão).
    implementation("org.maplibre.gl:android-sdk-opengl:13.7.1")
    // Rota no celular sem internet (Valhalla, licença MIT): OfflineRouter.kt.
    // Só o motor: os modelos prontos da biblioteca não são usados.
    implementation("io.github.rallista:valhalla-mobile:0.6.6") {
        exclude(group = "com.squareup.moshi")
        exclude(group = "io.github.rallista", module = "valhalla-models")
        exclude(group = "io.github.rallista", module = "valhalla-models-config")
        exclude(group = "com.stadiamaps")
    }
}
