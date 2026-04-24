#!/usr/bin/env bash
set -euo pipefail

# ---------------------------------------------------------------------------
# build.sh — Build the hello-ivy project with Apache Ant + Ivy and publish
# build-info to JFrog Artifactory via the JFrog CLI.
#
# Why this script exists
# ----------------------
# JFrog CLI does NOT have a first-class Ivy extractor (unlike `jf mvn` /
# `jf gradle` / `jf npm` / `jf pip`). So we stitch the pipeline together
# manually using `jf rt bad` (build-add-dependencies) with a file-spec that
# points at the Maven-layout paths in an Ivy-compatible virtual Artifactory
# repo.
#
# All Ivy/netrc configuration is kept outside the repo tree (in a temp dir)
# so nothing on your system is modified and secret scanners won't flag it.
#
# Prerequisites
# -------------
#   JFrog CLI must already be configured (run `jf config add` or `jf config use`
#   before invoking this script). The script reads the active server config.
#
# Required environment variables
# ------------------------------
#   IVY_VIRTUAL_REPO    Virtual repo in Artifactory used for BOTH resolve and
#                       publish. Ivy resolves through it; `jf rt upload` writes
#                       to it and Artifactory routes the upload to the
#                       virtual's configured default deployment local.
#                       E.g. cg-lab-mvn-by-virtual  /  cg-lab-ivy-virtual
#
# Optional
# --------
#   PUBLISH_ORG         Org coordinate to publish under   (default: com.example)
#   PUBLISH_MODULE      Module coordinate                 (default: hello-ivy)
#   PUBLISH_REVISION    Revision / version                (default: 1.0.0)
#   PUBLISH_STATUS      Ivy status                        (default: integration)
#   JF_PROJECT          JFrog Project key (passed to upload, audit, scan, bp)
#   BUILD_NAME          Build name in Artifactory         (default: cg-ivy-example)
#   BUILD_NUMBER        Build number                      (default: <BUILD_NAME>-<epoch>)
#   JFROG_CLI_LOG_LEVEL CLI log level                     (default: DEBUG)
#   SKIP_AUDIT          Set to "true" to skip curation + Xray audit
#   ANT_HOME            Path to Apache Ant installation. If unset, resolved in
#                       this order:
#                         1. ./tools/apache-ant-*/ (from scripts/bootstrap.sh)
#                         2. `ant` on PATH (symlinks followed)
#                         3. $HOME/tools/apache-ant-1.10.16
# ---------------------------------------------------------------------------

: "${IVY_VIRTUAL_REPO:?IVY_VIRTUAL_REPO must be set (virtual repo used for resolve + publish)}"

PUBLISH_ORG="${PUBLISH_ORG:-com.example}"
PUBLISH_MODULE="${PUBLISH_MODULE:-hello-ivy}"
PUBLISH_REVISION="${PUBLISH_REVISION:-1.0.0}"
PUBLISH_STATUS="${PUBLISH_STATUS:-integration}"
BUILD_NAME="${BUILD_NAME:-cg-ivy-example}"
BUILD_NUMBER="${BUILD_NUMBER:-${BUILD_NAME}-$(date +%s)}"
JFROG_CLI_LOG_LEVEL="${JFROG_CLI_LOG_LEVEL:-DEBUG}"
export JFROG_CLI_LOG_LEVEL
SKIP_AUDIT="${SKIP_AUDIT:-false}"
JF_PROJECT="${JF_PROJECT:-}"
BUILD_MODULE="${BUILD_NAME}"

# Consistently passed to EVERY build-info command
PROJECT_FLAG=()
if [[ -n "${JF_PROJECT}" ]]; then
  PROJECT_FLAG=(--project="${JF_PROJECT}")
fi

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUTPUT_DIR="${REPO_ROOT}/dist"
TMPDIR_BUILD="$(mktemp -d)"

log() { printf '[%s] %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$*" >&2; }

# Loud failure banner so we never silently exit mid-build again.
# Without this, `set -e` just drops the shell back to the prompt and the
# only sign of failure is the missing "Done." line at the end.
on_err() {
  local exit_code=$?
  local line_no=${1:-?}
  log "---------------------------------------------------------------"
  log "BUILD FAILED  (exit=${exit_code}, line=${line_no})"
  log "Failing command: ${BASH_COMMAND}"
  log "---------------------------------------------------------------"
}
trap 'on_err ${LINENO}' ERR

cleanup() {
  log "Cleaning up temp build dir ${TMPDIR_BUILD}"
  rm -rf "${TMPDIR_BUILD}"
}
trap cleanup EXIT

# ---------- Pre-flight checks ----------------------------------------------

for cmd in jf python3; do
  if ! command -v "${cmd}" &>/dev/null; then
    log "ERROR: '${cmd}' is required but not found on PATH"
    exit 1
  fi
done

# Resolve ANT_HOME in this order:
#   1. Explicit ANT_HOME env var (if its bin/ant is executable)
#   2. Repo-local ./tools/apache-ant-*/ (populated by scripts/bootstrap.sh)
#   3. `ant` on PATH       -> derive ANT_HOME from the real path of the binary
#   4. Hardcoded fallback
if [[ -n "${ANT_HOME:-}" && -x "${ANT_HOME}/bin/ant" ]]; then
  :
else
  shopt -s nullglob
  _local_ant_dirs=("${REPO_ROOT}"/tools/apache-ant-*)
  shopt -u nullglob
  # Pick the newest (highest version) by sort order.
  if [[ ${#_local_ant_dirs[@]} -gt 0 ]]; then
    IFS=$'\n' _local_ant_dirs=($(printf '%s\n' "${_local_ant_dirs[@]}" | sort -V))
    _candidate="${_local_ant_dirs[-1]}"
    if [[ -x "${_candidate}/bin/ant" ]]; then
      ANT_HOME="${_candidate}"
    fi
  fi
fi

if [[ -z "${ANT_HOME:-}" || ! -x "${ANT_HOME}/bin/ant" ]]; then
  if command -v ant &>/dev/null; then
    _ant_bin="$(command -v ant)"
    # Follow symlinks (Homebrew installs ant as a symlink to libexec/bin/ant)
    if command -v readlink &>/dev/null; then
      while [[ -L "${_ant_bin}" ]]; do
        _ant_bin="$(readlink "${_ant_bin}")"
        [[ "${_ant_bin}" != /* ]] && _ant_bin="$(cd "$(dirname "$(command -v ant)")" && pwd)/${_ant_bin}"
      done
    fi
    ANT_HOME="$(cd "$(dirname "${_ant_bin}")/.." && pwd)"
  else
    ANT_HOME="${HOME}/tools/apache-ant-1.10.16"
  fi
fi

ANT="${ANT_HOME}/bin/ant"
if [[ ! -x "${ANT}" ]]; then
  log "ERROR: Ant not found at ${ANT}."
  log "       Fix by any one of:"
  log "         - run ./scripts/bootstrap.sh to install Ant + Ivy into ./tools/"
  log "         - install Ant system-wide (e.g. 'brew install ant' on macOS)"
  log "         - export ANT_HOME to point at an existing Ant install"
  exit 1
fi
log "Using ANT_HOME=${ANT_HOME}"

shopt -s nullglob
ivy_in_ant_lib=("${ANT_HOME}"/lib/ivy*.jar)
shopt -u nullglob

# If Ivy isn't in $ANT_HOME/lib but we have the bundled one in tools/ivy.jar,
# auto-add it via `-lib` instead of failing.
ANT_LIB_OPTS=()
if [[ ${#ivy_in_ant_lib[@]} -eq 0 ]]; then
  if [[ -f "${REPO_ROOT}/tools/ivy.jar" ]]; then
    log "Ivy not found in ${ANT_HOME}/lib — using bundled ${REPO_ROOT}/tools/ivy.jar via -lib"
    ANT_LIB_OPTS=(-lib "${REPO_ROOT}/tools/ivy.jar")
  else
    log "ERROR: No Ivy JAR found in ${ANT_HOME}/lib (expected ivy*.jar)"
    log "       and no bundled tools/ivy.jar in this repo. Either:"
    log "         - drop ivy-2.5.2.jar into ${ANT_HOME}/lib/, or"
    log "         - place an ivy jar at ${REPO_ROOT}/tools/ivy.jar"
    exit 1
  fi
fi

# ---------- Validate JFrog CLI config --------------------------------------

log "Validating existing JFrog CLI configuration"
if ! jf config show &>/dev/null; then
  log "ERROR: No JFrog CLI server configured. Run 'jf config add' first."
  exit 1
fi

DEFAULT_SERVER_ID="$(jf config show 2>&1 | awk '
  /^Server ID:/     { sid=$NF }
  /^Default:/ && $NF=="true" { print sid; exit }
')"

if [[ -z "${DEFAULT_SERVER_ID}" ]]; then
  log "ERROR: No default JFrog CLI server found. Run 'jf config use <server-id>' first."
  exit 1
fi

JF_EXPORT="$(jf config export "${DEFAULT_SERVER_ID}" 2>/dev/null)"
JFROG_URL="$(echo "${JF_EXPORT}" | base64 -d 2>/dev/null | python3 -c "import sys,json; print(json.load(sys.stdin).get('url',''))" | sed 's:/$::')"
JF_USER="$(echo   "${JF_EXPORT}" | base64 -d 2>/dev/null | python3 -c "import sys,json; print(json.load(sys.stdin).get('user',''))")"
JF_TOKEN="$(echo  "${JF_EXPORT}" | base64 -d 2>/dev/null | python3 -c "import sys,json; print(json.load(sys.stdin).get('accessToken',''))")"

if [[ -z "${JFROG_URL}" || -z "${JF_TOKEN}" ]]; then
  log "ERROR: Could not extract URL or token from CLI config for server '${DEFAULT_SERVER_ID}'"
  exit 1
fi

JFROG_HOST="$(echo "${JFROG_URL}" | sed -E 's|^https?://||')"

log "Using JFrog server: ${JFROG_URL}  (server-id: ${DEFAULT_SERVER_ID}, user: ${JF_USER:-<token>})"
[[ -n "${JF_PROJECT}" ]] && log "JFrog Project: ${JF_PROJECT}"
log "Build:   ${BUILD_NAME}/${BUILD_NUMBER}"
log "Module:  ${BUILD_MODULE}"
log "Publish: ${PUBLISH_ORG}#${PUBLISH_MODULE};${PUBLISH_REVISION} -> ${IVY_VIRTUAL_REPO} (Artifactory routes to its default deployment local)"
log "Resolve: ${IVY_VIRTUAL_REPO}"
log "JFrog CLI version: $(jf --version)"
jf rt ping
log "Ant version: $("${ANT}" -version)"
log "Java version: $(java -version 2>&1 | head -1)"

ARTIFACTORY_URL="${JFROG_URL}/artifactory/${IVY_VIRTUAL_REPO}"

# ---------- Isolated Ivy config in temp dir --------------------------------
#
# We keep the repo-checked-in ivysettings.xml but pass URLs via -D properties.
# The credentials go in an ivysettings.local.xml placed in the temp dir and
# referenced via -Divy.settings.file=… — nothing under the repo or $HOME is
# modified.

IVYSETTINGS_LOCAL="${TMPDIR_BUILD}/ivysettings.local.xml"
IVY_USER_HOME="${TMPDIR_BUILD}/ivy-home"
mkdir -p "${IVY_USER_HOME}"

cat > "${IVYSETTINGS_LOCAL}" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<ivysettings>
  <credentials host="${JFROG_HOST}"
               realm="Artifactory Realm"
               username="${JF_USER:-oidc}"
               passwd="${JF_TOKEN}"/>
</ivysettings>
EOF
chmod 600 "${IVYSETTINGS_LOCAL}"

# Copy the repo's ivysettings.xml into the temp dir. The checked-in
# ivysettings.xml references ivysettings.local.xml by bare (relative) name
# via <include>, so having both files side-by-side in ${TMPDIR_BUILD} is
# what makes the credentials resolve. IVYSETTINGS_LOCAL was written directly
# to ${TMPDIR_BUILD}/ivysettings.local.xml above, so nothing more to copy.
IVYSETTINGS_FILE="${TMPDIR_BUILD}/ivysettings.xml"
cp "${REPO_ROOT}/ivysettings.xml" "${IVYSETTINGS_FILE}"

log "Isolated Ivy settings: ${IVYSETTINGS_FILE}"
log "Isolated Ivy cache:    ${IVY_USER_HOME}"

# Run Ant with the isolated settings, cache and resolver URL.
ANT_OPTS_EXTRA=(
  "-Divy.settings.file=${IVYSETTINGS_FILE}"
  "-Divy.default.ivy.user.dir=${IVY_USER_HOME}"
  "-Duser.home=${TMPDIR_BUILD}"
  "-Dartifactory.url=${ARTIFACTORY_URL}"
  "-Dpublish.revision=${PUBLISH_REVISION}"
  "-Dpublish.status=${PUBLISH_STATUS}"
)
ant_run() { "${ANT}" "${ANT_LIB_OPTS[@]}" "${ANT_OPTS_EXTRA[@]}" "$@"; }

# ---------- Clean previous outputs -----------------------------------------

ant_run clean-all >/dev/null 2>&1 || true
rm -rf "${REPO_ROOT}/bin" "${REPO_ROOT}/dist" "${REPO_ROOT}/lib" "${REPO_ROOT}/build"

# ---------- Resolve dependencies via Ivy -----------------------------------

log "Running 'ant resolve' (Ivy -> lib/)"
ant_run resolve
log "Resolved artifacts:"
ls -lah "${REPO_ROOT}/lib/" >&2 || true

log "Running 'ant report' (Ivy XML resolution report -> build/ivy-report/)"
ant_run report

IVY_REPORT="$(ls "${REPO_ROOT}"/build/ivy-report/*-default.xml 2>/dev/null | head -1 || true)"
if [[ -z "${IVY_REPORT}" ]]; then
  log "ERROR: Ivy report not generated (expected build/ivy-report/*-default.xml)"
  exit 1
fi
log "Ivy report: ${IVY_REPORT}"

# ---------- Curation & Xray audit ------------------------------------------

if [[ "${SKIP_AUDIT}" != "true" ]]; then
  log "Running curation audit (non-fatal)"
  # `jf ca` is evaluated against the Artifactory instance's curation policies,
  # not a JFrog Project — passing --project is rejected ("unknown flag") on
  # many CLI versions, so we deliberately omit PROJECT_FLAG here.
  jf ca --format=table --threads=100 \
    || log "WARN: Curation audit returned non-zero (continuing)"

  # -------------------------------------------------------------------------
  # jf audit & Ivy
  # -------------------------------------------------------------------------
  # `jf audit` does NOT support Apache Ivy for SCA. The command auto-detects
  # a supported build tool (Maven, Gradle, npm, yarn, pnpm, pip, pipenv,
  # poetry, Go, NuGet, Cocoapods, Swift, conan) by walking the project tree
  # for descriptor files (pom.xml, build.gradle, package.json, go.mod, …).
  # An Ivy descriptor (ivy.xml) is unrecognized, so SCA silently reports
  # "no build tool or package manager configured".
  #
  # Alternatives for SCA on an Ivy project (all covered elsewhere in this
  # script):
  #   1. `jf scan <jar>`          – Xray binary scan of the produced JAR
  #   2. `jf rt bad --from-rt`    – records Ivy-resolved deps in build-info,
  #                                 which Xray then analyzes via `jf bs`.
  #   3. `jf bs <build> <num>`    – build scan of the published build-info.
  #
  # We still run `jf audit` here, but with --sca=false, because JAS
  # (secrets/SAST/IaC) still does useful work on the source tree and is
  # independent of the build tool.
  log "Running JAS audit (non-fatal, SCA disabled — Ivy is unsupported by jf audit)"
  jf audit \
    --sca=false \
    --secrets=true \
    --sast=true \
    --licenses=true \
    --vuln=true \
    --format=table \
    --extended-table=true \
    --threads=100 \
    --exclusions="build;.git;bin;dist;lib" \
    "${PROJECT_FLAG[@]}" \
    --fail=false \
    || log "WARN: JAS audit returned non-zero (continuing)"
else
  log "SKIP_AUDIT=true — skipping curation and Xray audit"
fi

# ---------- Package (jar + ivy descriptor) ---------------------------------

log "Running 'ant deliver' (jar + resolved ivy.xml)"
ant_run deliver

JAR_PATH="${OUTPUT_DIR}/${PUBLISH_MODULE}-${PUBLISH_REVISION}.jar"
IVY_DESCRIPTOR_PATH="${OUTPUT_DIR}/ivy-${PUBLISH_REVISION}.xml"

if [[ ! -f "${JAR_PATH}" ]]; then
  log "ERROR: expected JAR not found at ${JAR_PATH}"
  exit 1
fi
if [[ ! -f "${IVY_DESCRIPTOR_PATH}" ]]; then
  log "ERROR: expected ivy descriptor not found at ${IVY_DESCRIPTOR_PATH}"
  exit 1
fi
log "Produced JAR:            ${JAR_PATH}"
log "Produced Ivy descriptor: ${IVY_DESCRIPTOR_PATH}"

# ---------- Xray: Artifact scan --------------------------------------------

if [[ "${SKIP_AUDIT}" != "true" ]]; then
  log "Running Xray scan on produced JAR (non-fatal): ${JAR_PATH}"
  # Scan only the produced artifact, not the whole dist/ directory (which
  # also contains ivy-<rev>.xml and any sibling JARs from previous runs).
  jf scan "${JAR_PATH}" \
    --licenses=true --vuln=true \
    --format=table --extended-table=true --threads=100 \
    "${PROJECT_FLAG[@]}" \
    --fail=false \
    || log "WARN: Xray artifact scan returned non-zero (continuing)"
fi

# ---------- Upload to Artifactory (Ivy layout) -----------------------------
#
# We upload to the VIRTUAL repo. Artifactory looks at the virtual's "default
# deployment repository" and routes the write to the appropriate underlying
# local — no need for the pipeline to know the local's name.
#
# Default Artifactory Ivy layout:
#   artifact   : [org]/[module]/[revision]/[type]s/[module]-[revision](-[classifier]).[ext]
#   descriptor : [org]/[module]/[revision]/ivys/ivy-[revision].xml
#
# NOTE: --project must be passed to EVERY build-info command. JFrog CLI
# keys the local build-info partials by (buildName, buildNumber, project).
# Mismatched --project between upload/bce/bag/bad/bp means the later
# commands silently write to a different partials dir and `bp` publishes
# a build-info with MISSING sections.

JAR_REMOTE="${IVY_VIRTUAL_REPO}/${PUBLISH_ORG}/${PUBLISH_MODULE}/${PUBLISH_REVISION}/jars/${PUBLISH_MODULE}-${PUBLISH_REVISION}.jar"
IVY_REMOTE="${IVY_VIRTUAL_REPO}/${PUBLISH_ORG}/${PUBLISH_MODULE}/${PUBLISH_REVISION}/ivys/ivy-${PUBLISH_REVISION}.xml"

log "Uploading JAR to ${JAR_REMOTE}"
jf rt upload \
  "${JAR_PATH}" \
  "${JAR_REMOTE}" \
  --build-name="${BUILD_NAME}" \
  --build-number="${BUILD_NUMBER}" \
  --module="${BUILD_MODULE}" \
  "${PROJECT_FLAG[@]}" \
  --flat=true \
  --detailed-summary=true

log "Uploading Ivy descriptor to ${IVY_REMOTE}"
jf rt upload \
  "${IVY_DESCRIPTOR_PATH}" \
  "${IVY_REMOTE}" \
  --build-name="${BUILD_NAME}" \
  --build-number="${BUILD_NUMBER}" \
  --module="${BUILD_MODULE}" \
  "${PROJECT_FLAG[@]}" \
  --flat=true \
  --detailed-summary=true

# ---------- Build Info -----------------------------------------------------

log "Collecting build environment info"
jf rt bce "${BUILD_NAME}" "${BUILD_NUMBER}" "${PROJECT_FLAG[@]}"

log "Adding VCS info to build"
jf rt bag "${BUILD_NAME}" "${BUILD_NUMBER}" "${PROJECT_FLAG[@]}"

# ---------- Record Ivy-resolved dependencies in build-info -----------------
#
# Parse the Ivy XML report and emit a JFrog file-spec that points at the
# exact Maven-layout paths inside the virtual Maven repo. `jf rt bad
# --from-rt --spec=...` then hashes them in Artifactory and attaches them
# as the build's dependencies.

DEPS_SPEC="${TMPDIR_BUILD}/deps-filespec.json"

IVY_REPORT_PATH="${IVY_REPORT}" IVY_REPO="${IVY_VIRTUAL_REPO}" \
python3 - "$DEPS_SPEC" <<'PY'
import json, os, sys, xml.etree.ElementTree as ET

report_path = os.environ["IVY_REPORT_PATH"]
repo        = os.environ["IVY_REPO"]
out_path    = sys.argv[1]

root = ET.parse(report_path).getroot()
files, seen = [], set()
for module in root.findall("./dependencies/module"):
    org  = module.get("organisation") or ""
    name = module.get("name") or ""
    if not org or not name:
        continue
    org_path = org.replace(".", "/")
    for rev in module.findall("./revision"):
        version = rev.get("name") or ""
        if not version:
            continue
        if rev.get("evicted"):
            continue
        for art in rev.findall("./artifacts/artifact"):
            art_name = art.get("name") or name
            ext      = art.get("ext") or "jar"
            classifier = art.get("extra-classifier") or art.get("classifier") or ""
            suffix   = f"-{classifier}" if classifier else ""
            path = f"{repo}/{org_path}/{name}/{version}/{art_name}-{version}{suffix}.{ext}"
            if path in seen:
                continue
            seen.add(path)
            files.append({"pattern": path})

with open(out_path, "w") as f:
    json.dump({"files": files}, f, indent=2)

print(f"Generated file-spec with {len(files)} dependencies -> {out_path}", file=sys.stderr)
PY

DEP_COUNT="$(python3 -c "import json; print(len(json.load(open('${DEPS_SPEC}'))['files']))" 2>/dev/null || echo '0')"
log "Adding ${DEP_COUNT} Ivy-resolved dependencies from Artifactory to build-info"
log "File-spec preview:"
head -n 40 "${DEPS_SPEC}" >&2 || true

if [[ "${DEP_COUNT}" -gt 0 ]]; then
  jf rt bad "${BUILD_NAME}" "${BUILD_NUMBER}" \
    --from-rt \
    --module="${BUILD_MODULE}" \
    "${PROJECT_FLAG[@]}" \
    --spec="${DEPS_SPEC}" \
    || log "WARN: 'jf rt bad --from-rt' failed (artifacts may not yet exist in ${IVY_VIRTUAL_REPO})"
fi

# Fallback: also attach local lib/ JARs directly. This guarantees the
# build-info has dependencies even if the remote-lookup spec missed some
# artifacts (e.g., a dependency was served from Maven Central fallback and
# never cached through the Artifactory virtual repo).
log "Also attaching locally-resolved JARs (lib/*.jar) as a safety net"
jf rt bad "${BUILD_NAME}" "${BUILD_NUMBER}" \
  --from-rt=false \
  --module="${BUILD_MODULE}" \
  "${PROJECT_FLAG[@]}" \
  "${REPO_ROOT}/lib/*.jar" \
  || log "WARN: local bad failed (continuing)"

# ---------- Publish build-info ---------------------------------------------

log "Publishing build-info: ${BUILD_NAME}/${BUILD_NUMBER}"
jf rt bp "${BUILD_NAME}" "${BUILD_NUMBER}" \
  "${PROJECT_FLAG[@]}" \
  --detailed-summary=true

# ---------- Xray: Build scan (optional, non-fatal) ------------------------

if [[ "${SKIP_AUDIT}" != "true" ]]; then
  log "Running Xray build scan (non-fatal)"
  jf bs "${BUILD_NAME}" "${BUILD_NUMBER}" \
    --fail=false --format=table --extended-table=true --vuln=true \
    "${PROJECT_FLAG[@]}" \
    || log "WARN: Xray build scan returned non-zero"
fi

log "Done. Build ${BUILD_NAME}/${BUILD_NUMBER} published to Artifactory:"
log "  Build-info: ${JFROG_URL}/ui/builds/${BUILD_NAME}/${BUILD_NUMBER}"
log "  Artifact:   ${JFROG_URL}/ui/repos/tree/General/${IVY_VIRTUAL_REPO}/${PUBLISH_ORG}/${PUBLISH_MODULE}/${PUBLISH_REVISION}/"
