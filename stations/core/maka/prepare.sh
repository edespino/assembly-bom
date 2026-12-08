#!/usr/bin/env bash
# Java 17 and Maven 3.9 launch RAT 0.18. They are not the image defaults.
# Install them under $HOME after launch. Do not change the image default java.
# The build runs in an ubuntu:24.04 container, the platform the project's
# verify-archive job uses. This step checks that Docker answers for this user.
set -euo pipefail

NAME="${NAME:?Missing NAME environment variable}"
if [[ "$NAME" != "maka" ]]; then
  echo "[maka-prepare] ERROR: this step is maka-only (NAME=${NAME})" >&2
  exit 1
fi

echo "[maka-prepare] Component: $NAME"
for cmd in git gpg tar sha512sum sha256sum curl; do
  if ! command -v "$cmd" >/dev/null 2>&1; then
    echo "[maka-prepare] ERROR: $cmd is not on this image"
    exit 1
  fi
  echo "[maka-prepare] $cmd: $(command -v "$cmd")"
done

default_java=$(command -v java || true)
echo "[maka-prepare] image default java: ${default_java:-missing}"

install_checked() {
  local url=$1 dest=$2 algo=$3 pin=$4
  local work actual
  work=$(mktemp)
  curl -fsSL -o "$work" "$url"
  if [[ "$algo" == "sha256" ]]; then
    actual=$(sha256sum "$work" | awk '{print $1}')
  else
    actual=$(sha512sum "$work" | awk '{print $1}')
  fi
  actual=$(printf '%s' "$actual" | tr '[:upper:]' '[:lower:]')
  pin=$(printf '%s' "$pin" | tr '[:upper:]' '[:lower:]')
  if [[ "$actual" != "$pin" ]]; then
    echo "[maka-prepare] ERROR: $algo mismatch for $url"
    rm -f "$work"
    exit 1
  fi
  echo "[maka-prepare] $algo matched the pinned digest"
  mkdir -p "$(dirname "$dest")"
  mv "$work" "$dest"
}

JAVA_HOME_PIN="${HOME}/opt/java-17"
if [[ ! -x "${JAVA_HOME_PIN}/bin/java" ]]; then
  tarball="${HOME}/opt/temurin17.tar.gz"
  install_checked \
    "https://github.com/adoptium/temurin17-binaries/releases/download/jdk-17.0.21.1%2B2/OpenJDK17U-jdk_x64_linux_hotspot_17.0.21.1_2.tar.gz" \
    "$tarball" sha256 \
    "0b0ac5eab6db6abaec68c9913bcddb31321e5da411c45073d520d9c125e6f7b4"
  mkdir -p "${HOME}/opt/temurin-extract"
  tar -xzf "$tarball" -C "${HOME}/opt/temurin-extract"
  extracted=$(find "${HOME}/opt/temurin-extract" -mindepth 1 -maxdepth 1 -type d | head -1)
  rm -rf "$JAVA_HOME_PIN"
  mv "$extracted" "$JAVA_HOME_PIN"
  rm -rf "${HOME}/opt/temurin-extract" "$tarball"
  echo "[maka-prepare] Installed after launch: Temurin 17 at ${JAVA_HOME_PIN}"
else
  echo "[maka-prepare] Temurin 17 already present: ${JAVA_HOME_PIN}"
fi
"${JAVA_HOME_PIN}/bin/java" -version 2>&1 | sed 's/^/[maka-prepare] /'

MAVEN_HOME="${HOME}/opt/maven"
if [[ ! -x "${MAVEN_HOME}/bin/mvn" ]]; then
  tarball="${HOME}/opt/maven.tgz"
  install_checked \
    "https://archive.apache.org/dist/maven/maven-3/3.9.11/binaries/apache-maven-3.9.11-bin.tar.gz" \
    "$tarball" sha512 \
    "bcfe4fe305c962ace56ac7b5fc7a08b87d5abd8b7e89027ab251069faebee516b0ded8961445d6d91ec1985dfe30f8153268843c89aa392733d1a3ec956c9978"
  mkdir -p "${HOME}/opt/maven-extract"
  tar -xzf "$tarball" -C "${HOME}/opt/maven-extract"
  extracted=$(find "${HOME}/opt/maven-extract" -mindepth 1 -maxdepth 1 -type d | head -1)
  rm -rf "$MAVEN_HOME"
  mv "$extracted" "$MAVEN_HOME"
  rm -rf "${HOME}/opt/maven-extract" "$tarball"
  echo "[maka-prepare] Installed after launch: Maven 3.9.11 at ${MAVEN_HOME}"
else
  echo "[maka-prepare] Maven already present: ${MAVEN_HOME}"
fi

# Docker: the image ships it. Use it directly if this user can, else
# through passwordless sudo. Start the service only if it is installed and
# stopped; record that as a change after launch.
if ! command -v docker >/dev/null 2>&1; then
  echo "[maka-prepare] ERROR: docker is not on this image"
  exit 1
fi
echo "[maka-prepare] docker: $(command -v docker) ($(rpm -qf "$(command -v docker)" 2>/dev/null || echo 'no rpm owner'))"
if docker info >/dev/null 2>&1; then
  echo "[maka-prepare] DOCKER_ACCESS: direct"
elif sudo -n docker info >/dev/null 2>&1; then
  echo "[maka-prepare] DOCKER_ACCESS: sudo"
else
  if ! sudo -n systemctl is-active --quiet docker; then
    sudo -n systemctl start docker
    echo "[maka-prepare] Started after launch: docker service"
  fi
  if sudo -n docker info >/dev/null 2>&1; then
    echo "[maka-prepare] DOCKER_ACCESS: sudo"
  else
    echo "[maka-prepare] ERROR: docker does not answer for this user or through sudo"
    exit 1
  fi
fi

if [[ -n "$default_java" ]]; then
  now=$(command -v java || true)
  if [[ "$now" != "$default_java" ]]; then
    echo "[maka-prepare] ERROR: image default java changed from ${default_java} to ${now}"
    exit 1
  fi
fi
echo "[maka-prepare] RESULT: PASS"
exit 0
