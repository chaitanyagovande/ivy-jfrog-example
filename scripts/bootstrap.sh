#!/usr/bin/env bash
set -euo pipefail

# ---------------------------------------------------------------------------
# bootstrap.sh — Download Apache Ant + Apache Ivy into this repo's ./tools/
# so the build is fully self-contained and does not depend on anything
# installed globally on the machine.
#
# After this script runs:
#   ./tools/apache-ant-<ANT_VERSION>/bin/ant         <- Ant executable
#   ./tools/apache-ant-<ANT_VERSION>/lib/ivy-<ver>.jar <- Ivy task jar
#
# `scripts/build.sh` and `.envrc` both pick this up automatically.
#
# Idempotent: running it twice is a no-op after the first successful run.
# Deleting ./tools/apache-ant-* forces a re-download.
# ---------------------------------------------------------------------------

ANT_VERSION="${ANT_VERSION:-1.10.14}"
IVY_VERSION="${IVY_VERSION:-2.5.2}"

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TOOLS_DIR="${REPO_ROOT}/tools"
CACHE_DIR="${TOOLS_DIR}/cache"
ANT_HOME_DIR="${TOOLS_DIR}/apache-ant-${ANT_VERSION}"
IVY_JAR_DEST="${ANT_HOME_DIR}/lib/ivy-${IVY_VERSION}.jar"

ANT_TARBALL="apache-ant-${ANT_VERSION}-bin.tar.gz"
ANT_URL_PRIMARY="https://dlcdn.apache.org/ant/binaries/${ANT_TARBALL}"
ANT_URL_ARCHIVE="https://archive.apache.org/dist/ant/binaries/${ANT_TARBALL}"

IVY_URL="https://repo1.maven.org/maven2/org/apache/ivy/ivy/${IVY_VERSION}/ivy-${IVY_VERSION}.jar"

log() { printf '[bootstrap] %s\n' "$*" >&2; }

mkdir -p "${CACHE_DIR}"

download() {
  # download <url> <dest>
  local url="$1" dest="$2"
  if command -v curl &>/dev/null; then
    curl -fSL --retry 3 -o "${dest}" "${url}"
  elif command -v wget &>/dev/null; then
    wget -O "${dest}" "${url}"
  else
    log "ERROR: need 'curl' or 'wget' on PATH to download ${url}"
    exit 1
  fi
}

# ---------- Apache Ant -----------------------------------------------------

if [[ -x "${ANT_HOME_DIR}/bin/ant" ]]; then
  log "Ant ${ANT_VERSION} already present at ${ANT_HOME_DIR} (skipping)"
else
  TARBALL_PATH="${CACHE_DIR}/${ANT_TARBALL}"
  if [[ ! -f "${TARBALL_PATH}" ]]; then
    log "Downloading Apache Ant ${ANT_VERSION}"
    if ! download "${ANT_URL_PRIMARY}" "${TARBALL_PATH}"; then
      log "Primary mirror failed; trying archive.apache.org"
      download "${ANT_URL_ARCHIVE}" "${TARBALL_PATH}"
    fi
  else
    log "Using cached tarball: ${TARBALL_PATH}"
  fi

  log "Extracting Ant into ${TOOLS_DIR}"
  tar -xzf "${TARBALL_PATH}" -C "${TOOLS_DIR}"

  if [[ ! -x "${ANT_HOME_DIR}/bin/ant" ]]; then
    log "ERROR: extraction did not produce ${ANT_HOME_DIR}/bin/ant"
    exit 1
  fi
  log "Installed Ant -> ${ANT_HOME_DIR}"
fi

# ---------- Apache Ivy -----------------------------------------------------

if [[ -f "${IVY_JAR_DEST}" ]]; then
  log "Ivy ${IVY_VERSION} already present at ${IVY_JAR_DEST} (skipping)"
else
  log "Downloading Apache Ivy ${IVY_VERSION}"
  mkdir -p "$(dirname "${IVY_JAR_DEST}")"
  download "${IVY_URL}" "${IVY_JAR_DEST}"
  log "Installed Ivy -> ${IVY_JAR_DEST}"
fi

# ---------- Sanity check ---------------------------------------------------

log "Verifying install"
"${ANT_HOME_DIR}/bin/ant" -version
log "Ivy jar: $(ls -lh "${IVY_JAR_DEST}" | awk '{print $5, $NF}')"

cat <<EOF >&2

Bootstrap complete.

Ant:  ${ANT_HOME_DIR}/bin/ant
Ivy:  ${IVY_JAR_DEST}

To use it in your current shell (without direnv):
  export ANT_HOME="${ANT_HOME_DIR}"
  export PATH="\${ANT_HOME}/bin:\${PATH}"

Or just use direnv (see .envrc) to have this happen automatically on cd.
EOF
