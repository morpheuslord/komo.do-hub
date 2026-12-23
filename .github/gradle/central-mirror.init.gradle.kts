// CI only. Puts Google's mirror of Maven Central ahead of the repositories
// each build declares, including Flutter's own included Gradle build.
// Maven Central answers 429 Too Many Requests to busy GitHub runners, which
// failed release and CodeQL builds. Maven Central stays as the fallback.
val centralMirror = "https://maven-central.storage-download.googleapis.com/maven2/"

// Some builds (Flutter's own Gradle plugin build) refuse repositories
// declared on projects, so those only get the settings-level mirror.
var projectRepositoriesAllowed = true

beforeSettings {
    // Declaring any plugin repository drops Gradle's default Plugin Portal,
    // so add it back after the mirror.
    pluginManagement.repositories.maven { url = uri(centralMirror) }
    pluginManagement.repositories.gradlePluginPortal()
    dependencyResolutionManagement.repositories.maven { url = uri(centralMirror) }
}

settingsEvaluated {
    projectRepositoriesAllowed =
        dependencyResolutionManagement.repositoriesMode.get() == RepositoriesMode.PREFER_PROJECT
}

beforeProject {
    if (projectRepositoriesAllowed) repositories.maven { url = uri(centralMirror) }
}
