plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Una copia de prueba que se instala al lado, con sus propios datos:
// flutter build apk --android-project-arg prueba=true
val trial = project.hasProperty("prueba")

android {
    namespace = "dev.reproductor.reproductor"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // No cambia aunque cambie el nombre: con otro, Android la toma por otra app y se pierden los datos.
        applicationId = "dev.reproductor.reproductor" + if (trial) ".prueba" else ""
        resValue("string", "nombre", if (trial) "Eme Rep prueba" else "Eme Rep")
        // Android 11: el permiso de audio permite a Rust leer los archivos por su ruta.
        minSdk = 30
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    buildTypes {
        release {
            // Firmado con la clave de pruebas: sirve para instalarlo a mano, no para publicarlo.
            signingConfig = signingConfigs.getByName("debug")
            // R8 quita el Java que nadie usa; lo que se busca por su nombre está en reglas.pro.
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "reglas.pro")
        }
    }

    buildFeatures {
        resValues = true
    }
}

androidComponents {
    // Algún paquete trae su parte para todos los procesadores; la app solo va en los de 64 bits.
    onVariants(selector().withBuildType("release")) {
        it.packaging.jniLibs.excludes.addAll("lib/armeabi-v7a/**", "lib/x86/**", "lib/x86_64/**")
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
