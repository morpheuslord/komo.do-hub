// CI only. Puts Google's mirror of Maven Central ahead of the repositories
// each build declares, including Flutter's own included Gradle build.
// Maven Central answers 429 Too Many Requests to busy GitHub runners, which
// failed release and CodeQL builds. Maven Central stays as the fallback.
val centralMirror = "https://maven-central.storage-download.googleapis.com/maven2/"

beforeSettings {
    pluginManagement.repositories.maven { url = uri(centralMirror) }
}

beforeProject {
    repositories.maven { url = uri(centralMirror) }
}
