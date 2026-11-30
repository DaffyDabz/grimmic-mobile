allprojects {
    repositories {
        google()
        mavenCentral()
    }
}

val newBuildDir: Directory =
    rootProject.layout.buildDirectory
        .dir("../../build")
        .get()
rootProject.layout.buildDirectory.value(newBuildDir)

subprojects {
    val newSubprojectBuildDir: Directory = newBuildDir.dir(project.name)
    project.layout.buildDirectory.value(newSubprojectBuildDir)
}
// Plugins pin their own compileSdk, and they do not agree: file_picker 8.x
// compiles against 34 while flutter_plugin_android_lifecycle now demands
// that anything depending on it use 36 or later, which fails the build.
// Raising every plugin to one level is the fix; compileSdk only says which
// APIs may be COMPILED against, so it does not change what devices can
// install the app (minSdk) or which runtime behaviours it opts into
// (targetSdk).
//
// This MUST be registered before the evaluationDependsOn block below, which
// evaluates the projects — afterEvaluate cannot be added to a project that
// has already been evaluated.
subprojects {
    afterEvaluate {
        val android = extensions.findByName("android") ?: return@afterEvaluate
        android.withGroovyBuilder {
            "compileSdkVersion"(36)
        }
    }
}

subprojects {
    project.evaluationDependsOn(":app")
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
