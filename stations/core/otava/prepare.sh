#!/usr/bin/env bash
# Java 17, Maven 3.9, and uv are not the image defaults. Install them under
# $HOME after launch. Do not change the image default java.
set -euo pipefail

NAME="${NAME:?Missing NAME environment variable}"
if [[ "$NAME" != "otava" ]]; then
  echo "[otava-prepare] ERROR: this step is otava-only (NAME=${NAME})" >&2
  exit 1
fi

echo "[otava-prepare] Component: $NAME"
default_java=$(command -v java || true)
echo "[otava-prepare] image default java: ${default_java:-missing}"
if [[ -n "$default_java" ]]; then
  java -version 2>&1 | sed 's/^/[otava-prepare] /' || true
fi

install_checked() {
  local url=$1 dest=$2 algo=$3 pin=$4
  local work published actual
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
    echo "[otava-prepare] ERROR: $algo mismatch for $url"
    rm -f "$work"
    exit 1
  fi
  echo "[otava-prepare] $algo matched the pinned digest"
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
  echo "[otava-prepare] Installed after launch: Temurin 17 at ${JAVA_HOME_PIN}"
else
  echo "[otava-prepare] Temurin 17 already present: ${JAVA_HOME_PIN}"
fi
"${JAVA_HOME_PIN}/bin/java" -version 2>&1 | sed 's/^/[otava-prepare] /'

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
  echo "[otava-prepare] Installed after launch: Maven 3.9.11 at ${MAVEN_HOME}"
else
  echo "[otava-prepare] Maven already present: ${MAVEN_HOME}"
fi

UV_HOME="${HOME}/opt/uv"
if [[ ! -x "${UV_HOME}/uv" ]]; then
  tarball="${HOME}/opt/uv.tgz"
  install_checked \
    "https://github.com/astral-sh/uv/releases/download/0.13.10/uv-x86_64-unknown-linux-gnu.tar.gz" \
    "$tarball" sha256 \
    "bf65ac1a0af10f92c522d91ac096c7c0a39657647b155577e7836c2cbbb4526c"
  mkdir -p "$UV_HOME"
  tar -xzf "$tarball" -C "$UV_HOME" --strip-components=1
  rm -f "$tarball"
  echo "[otava-prepare] Installed after launch: uv 0.13.10 at ${UV_HOME}/uv"
else
  echo "[otava-prepare] uv already present: ${UV_HOME}/uv"
fi

export PATH="${UV_HOME}:${PATH}"
echo "[otava-prepare] uv: $(command -v uv) $(uv --version)"
uv python install 3.10 3.11 3.12 3.13 3.14
uv python list

if [[ -n "$default_java" ]]; then
  now=$(command -v java || true)
  if [[ "$now" != "$default_java" ]]; then
    echo "[otava-prepare] ERROR: image default java changed from ${default_java} to ${now}"
    exit 1
  fi
fi
echo "[otava-prepare] RESULT: PASS"
exit 0
