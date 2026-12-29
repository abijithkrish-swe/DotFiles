# lab-asus: home-lab laptop, Debian 13, 4 GB RAM, user ak.
# Loaded by 98-profile.zsh when host is lab-asus and user is ak (or
# DOTFILES_PROFILE=lab-asus). Every value only fills in what isn't set, so
# ~/.zshrc.local or the environment can override it.
#
# 4 GB has to hold the desktop or SSH session, an agent CLI (Claude Code is
# a Node process of ~300–500 MB) and one build. The JVM picks a quarter of
# RAM per process by default, and Gradle starts a daemon plus workers next to
# its client, so builds are capped here. Node's heap is left alone: a cap
# would hit the agent CLIs too.

# Gradle: small client, daemon at 1 GB, two workers.
: ${GRADLE_OPTS:="-Xmx256m -Dorg.gradle.jvmargs=-Xmx1g -Dorg.gradle.workers.max=2"}
# Maven: one JVM, 1 GB.
: ${MAVEN_OPTS:="-Xmx1g"}
export GRADLE_OPTS MAVEN_OPTS
# Go and Rust builds: two parallel jobs instead of one per core (GOFLAGS -p
# limits builds only; GOMAXPROCS would slow every Go program).
: ${CARGO_BUILD_JOBS:=2}
: ${GOFLAGS:="-p=2"}
export CARGO_BUILD_JOBS GOFLAGS
