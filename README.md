# ivy-jfrog-example (hello-ivy)

A minimal **Apache Ant + Apache Ivy** Java project, wired into the **JFrog
Platform** (Artifactory, Xray, JAS, Build-Info) via the JFrog CLI. Dependencies
are **intentionally pinned to older versions** with known CVEs and mixed
open-source licenses, so Xray and license policies have real material to flag
during a demo.

> **Do NOT use these dependency versions in production.**

Patterned after [`chaitanyagovande/conda-hello-world`](https://github.com/chaitanyagovande/conda-hello-world)
— same env-var pattern, same `PROJECT_FLAG` pattern on every build-info
command, same temp-dir isolation for tool config — adapted for Ivy.

## Dependencies & Licenses

Declared in [`ivy.xml`](./ivy.xml). All resolved (directly or transitively) via
an Artifactory virtual Maven repo (Ivy reads it natively via `<ibiblio
m2compatible="true"/>`).

### Known-vulnerable (triggers Xray CVE findings)

| Package                                              | Version        | License               | Famous CVE                         |
| ---------------------------------------------------- | -------------- | --------------------- | ---------------------------------- |
| `org.apache.logging.log4j:log4j-core`                | 2.14.1         | Apache-2.0            | CVE-2021-44228 (Log4Shell)         |
| `org.apache.logging.log4j:log4j-api`                 | 2.14.1         | Apache-2.0            | CVE-2021-44228                     |
| `com.fasterxml.jackson.core:jackson-databind`        | 2.9.10.1       | Apache-2.0            | many deserialization CVEs          |
| `commons-collections:commons-collections`            | 3.2.1          | Apache-2.0            | CVE-2015-6420                      |
| `org.springframework:spring-core / -beans / -web`    | 5.2.0.RELEASE  | Apache-2.0            | CVE-2022-22965 (Spring4Shell)      |
| `org.apache.struts:struts2-core`                     | 2.5.16         | Apache-2.0            | CVE-2018-11776                     |
| `io.netty:netty-all`                                 | 4.1.42.Final   | Apache-2.0            | CVE-2021-21290 & family            |
| `org.apache.commons:commons-lang3` (baseline)        | 3.12.0         | Apache-2.0            | n/a                                |

### Multi-license (triggers license-policy evaluation)

| Package                                | Version | Declared licenses                                  |
| -------------------------------------- | ------- | -------------------------------------------------- |
| `com.h2database:h2`                    | 1.4.200 | MPL-2.0 **OR** EPL-1.0                             |
| `javax.mail:mail`                      | 1.4.7   | CDDL-1.0 **+** GPL-2.0-with-classpath-exception    |
| `mysql:mysql-connector-java`           | 8.0.23  | GPL-2.0 with **FOSS exception**                    |
| `org.glassfish:javax.json`             | 1.1.4   | CDDL-1.1 **+** GPL-2.0-with-classpath-exception    |
| `com.sun.jersey:jersey-core`           | 1.19.4  | CDDL-1.1 **+** GPL-2.0-with-classpath-exception    |

## Quick Start

```bash
# Build the jar (resolves deps from Maven Central by default)
ant jar

# Run the demo program
ant run
# → "Hello world - from Ivy + commons-lang3"
```

The produced artifacts live at `dist/hello-ivy-<rev>.jar` and, when
published, also `dist/ivy-<rev>.xml`.

## Project layout

```
.
├── build.xml                 # Ant build (resolve / compile / jar / run / report)
├── build.sh                  # Thin wrapper → scripts/build.sh
├── scripts/build.sh          # Canonical local build + publish script
├── ivy.xml                   # Ivy dependency descriptor (seeded vulns + licenses)
├── ivysettings.xml           # Ivy resolvers (Artifactory virtual + Maven Central)
├── ivysettings.local.xml.example   # Template for local credentials (git-ignored)
├── src/test/HelloWorld.java  # Tiny demo program using commons-lang3
├── tools/ivy.jar             # Bundled Ivy jar (can also go into $ANT_HOME/lib)
└── .github/workflows/
    ├── build.yml             # PR/push smoke build (multi-OS matrix)
    └── jf-cli.yml            # Full JFrog pipeline (OIDC, audit, build-info, Xray)
```

## Prerequisites

| Tool        | Version tested | Notes                                                          |
| ----------- | -------------- | -------------------------------------------------------------- |
| JDK         | 11+            | `JAVA_HOME` must be set                                        |
| Apache Ant  | 1.10.x         | Bootstrapped into `./tools/` (or system-installed — either works) |
| Apache Ivy  | 2.5.2          | Bootstrapped alongside Ant (or system-installed)               |
| Python      | 3.8+           | Required by `scripts/build.sh` to parse the Ivy XML report     |
| JFrog CLI   | 2.x (`jf`)     | Configured against your Artifactory (`jf config add …`)        |

### Getting Ant + Ivy (pick one)

This repo keeps build tools **out of your global `$PATH`** so you can run
multiple Customer Lab projects side-by-side without version conflicts.

**Option A — `scripts/bootstrap.sh` (recommended, zero-setup)**

Downloads a pinned version of Apache Ant + Apache Ivy into `./tools/` in this
repo. Everything stays under the repo tree, nothing is installed globally.

```bash
./scripts/bootstrap.sh          # downloads ant + ivy into ./tools/
export ANT_HOME="$PWD/tools/apache-ant-1.10.14"
export PATH="$ANT_HOME/bin:$PATH"
```

`scripts/build.sh` auto-detects `./tools/apache-ant-*/` so in practice
you can skip the `export` lines and just run `./scripts/build.sh`.

**Option B — `direnv` (auto-activate on `cd`)**

If you have [direnv](https://direnv.net/) installed, the checked-in
`.envrc` will run the bootstrap the first time you enter the repo and
thereafter auto-inject Ant into your `PATH`/`ANT_HOME` whenever you
`cd` in, and cleanly unload on `cd` out.

```bash
brew install direnv             # one-time, and hook direnv into your shell
cd ivy-jfrog-example
direnv allow                    # approves the .envrc (one-time per repo)
# bootstrap runs automatically on first entry; subsequent entries are instant
ant -version                    # works, sourced from ./tools/
```

**Option C — System-installed Ant**

If you already have Ant installed globally (`brew install ant`, apt, etc.),
`scripts/build.sh` will find it via `PATH`. Install Ivy into Ant's lib dir:

```bash
curl -L https://repo1.maven.org/maven2/org/apache/ivy/ivy/2.5.2/ivy-2.5.2.jar \
  -o "$ANT_HOME/lib/ivy-2.5.2.jar"
```

One-time JFrog CLI config:

```bash
curl -fL https://install-cli.jfrog.io | sh
jf config add my-server \
  --url="https://your-instance.jfrog.io" \
  --interactive=true \
  --overwrite=true
jf rt ping     # should print "OK"
```

## Repo in Artifactory

A single **Artifactory virtual repo** is used for both resolve and publish. The
virtual has a "default deployment repository" configured on it (standard
Artifactory feature), so `jf rt upload <virtual>/…` is transparently routed to
the appropriate underlying local — the pipeline doesn't need to know the
local's name.

| Env var            | What it is                                                                                                                                    | Default                 |
| ------------------ | --------------------------------------------------------------------------------------------------------------------------------------------- | ----------------------- |
| `IVY_VIRTUAL_REPO` | Artifactory virtual repo used for **both** resolving third-party deps and publishing the built JAR + `ivy.xml` (Ivy layout). | `cg-lab-mvn-by-virtual` |

The publish path follows Artifactory's default Ivy layout:

```
<IVY_VIRTUAL_REPO>/<PUBLISH_ORG>/<PUBLISH_MODULE>/<PUBLISH_REVISION>/jars/<PUBLISH_MODULE>-<PUBLISH_REVISION>.jar
<IVY_VIRTUAL_REPO>/<PUBLISH_ORG>/<PUBLISH_MODULE>/<PUBLISH_REVISION>/ivys/ivy-<PUBLISH_REVISION>.xml
```

e.g.:

```
cg-lab-mvn-by-virtual/com.example/hello-ivy/1.0.0/jars/hello-ivy-1.0.0.jar
cg-lab-mvn-by-virtual/com.example/hello-ivy/1.0.0/ivys/ivy-1.0.0.xml
```

Artifactory rewrites those to the configured default deployment local (e.g.
`cg-lab-ivy-local`) on the fly. Downstream Ivy projects that point their
resolver chain at the same virtual see the artifact as
`com.example#hello-ivy;1.0.0`.

## Building with JFrog CLI (local)

The build script reads from your existing JFrog CLI configuration. Configure it
once, then run:

```bash
# Required
export IVY_VIRTUAL_REPO="cg-lab-mvn-by-virtual"

# Optional
export JF_PROJECT="my-project-key"     # if using JFrog Projects
export PUBLISH_REVISION="1.0.0"        # overrides the default version coord

./scripts/build.sh
```

### Environment variables

| Variable              | Default                          | Description                                                                                                          |
| --------------------- | -------------------------------- | -------------------------------------------------------------------------------------------------------------------- |
| `IVY_VIRTUAL_REPO`    | _(required)_                     | Artifactory virtual repo used for resolve **and** publish (publish routed to its default deployment local)           |
| `PUBLISH_ORG`         | `com.example`                    | Ivy org coordinate to publish under                                                                                  |
| `PUBLISH_MODULE`      | `hello-ivy`                      | Ivy module coordinate                                                                                                |
| `PUBLISH_REVISION`    | `1.0.0`                          | Version / Ivy revision                                                                                               |
| `PUBLISH_STATUS`      | `integration`                    | Ivy status (`integration` / `milestone` / `release`)                                                                 |
| `JF_PROJECT`          | _(empty)_                        | JFrog Project key — passed to upload, audit, scan, bce, bag, bad, bp                                                 |
| `BUILD_NAME`          | `cg-ivy-example`                 | Build name in Artifactory                                                                                            |
| `BUILD_NUMBER`        | `<BUILD_NAME>-<epoch>`           | Build number (e.g. `cg-ivy-example-1744148811`)                                                                      |
| `SKIP_AUDIT`          | `false`                          | Set `true` to skip curation / Xray audit / Xray scan / Xray build-scan                                               |
| `JFROG_CLI_LOG_LEVEL` | `DEBUG`                          | `DEBUG` / `INFO` / `WARN` / `ERROR`                                                                                  |
| `ANT_HOME`            | `$HOME/tools/apache-ant-1.10.16` | Location of Apache Ant                                                                                               |

All temporary files (`ivysettings.xml`, `ivysettings.local.xml`, Ivy cache,
generated file-spec) are created in a system temp directory **outside the repo
tree** and cleaned up on exit — nothing on your system is modified.

### What `scripts/build.sh` does, step by step

| #  | Command                                                                          | Purpose                                                                |
|----|----------------------------------------------------------------------------------|------------------------------------------------------------------------|
| 1  | Validate `jf config show` & `jf config export`                                   | Reuse your existing `jf` server (URL + OIDC/token)                     |
| 2  | Emit isolated `ivysettings.local.xml` in a temp dir                              | Ivy talks to Artifactory with short-lived creds                        |
| 3  | `ant resolve` + `ant report`                                                     | Ivy pulls deps into `lib/`, writes XML resolution report               |
| 4  | `jf ca` (curation, **no `--project`**)                                           | Block/allow dependencies                                               |
| 5  | `jf audit --sca=false --secrets --sast --licenses --vuln`                        | JAS on the project tree (SCA disabled — Ivy unsupported by `jf audit`) |
| 6  | `ant deliver`                                                                    | Package `dist/<module>-<rev>.jar` + resolved `dist/ivy-<rev>.xml`      |
| 7  | `jf scan dist/<module>-<rev>.jar`                                                | Xray binary scan on the produced JAR only                              |
| 8  | `jf rt upload … <IVY_VIRTUAL_REPO>/<org>/<module>/<rev>/jars/<module>-<rev>.jar` | Publish the JAR via default Artifactory Ivy layout (virtual routes to default local) |
| 9  | `jf rt upload … <IVY_VIRTUAL_REPO>/<org>/<module>/<rev>/ivys/ivy-<rev>.xml`      | Publish the Ivy descriptor alongside the JAR                           |
| 10 | `jf rt bce` / `jf rt bag`                                                        | Capture env vars + VCS (commit SHA, branch, URL)                       |
| 11 | Parse Ivy XML report → generate JFrog file-spec                                  | One pattern per resolved GAV, pointing at the virtual repo             |
| 12 | `jf rt bad --from-rt --spec=…` **plus** `jf rt bad --from-rt=false ./lib/*.jar`  | Record Ivy-resolved dependencies in build-info (primary + safety net)  |
| 13 | `jf rt bp --detailed-summary`                                                    | Publish the build-info                                                 |
| 14 | `jf bs` (build scan)                                                             | Xray build scan of the published build-info                            |

Then visit `https://<your-company>.jfrog.io/ui/builds/cg-ivy-example` to see the
build, its artifact, dependencies, env, VCS and Xray issues.

## CI / CD

Two GitHub Actions workflows are provided:

| Workflow        | Trigger                 | Description                                            |
| --------------- | ----------------------- | ------------------------------------------------------ |
| `build.yml`     | Push / PR to `main`     | Smoke build via Maven Central (multi-OS matrix)        |
| `jf-cli.yml`    | Push to `main` / manual | Full JFrog pipeline (OIDC, audit, build-info, Xray)    |

Configure these GitHub repository **variables**:

| Name                     | Type     | Description                                                    |
| ------------------------ | -------- | -------------------------------------------------------------- |
| `JF_NAME`                | Variable | JFrog instance name (e.g. `myco` for `myco.jfrog.io`)           |
| `JF_OIDC_PROVIDER_NAME`  | Variable | OIDC provider name configured in JFrog                         |
| `JF_PROJECT_KEY`         | Variable | JFrog Project key (passed to upload, audit, scan, bp, …)       |

No long-lived secret is required — `jfrog/setup-jfrog-cli@v4` authenticates
via **OIDC**.

## Known Issues

1. **JFrog CLI has no native Ivy extractor.**  Unlike `jf mvn` / `jf gradle` /
   `jf npm` / `jf pip`, the CLI does not know how to run Ivy for you. We work
   around this by:
   - resolving with plain `ant resolve` / `ant report`,
   - parsing the Ivy XML report (`build/ivy-report/<org>-<module>-default.xml`),
     which already contains the full transitive tree with org / name / version,
   - converting that into a JFrog file-spec that points at the Maven-layout
     paths inside the Ivy-compatible virtual repo
     (`<repo>/<org_slashed>/<name>/<version>/<name>-<version>.<ext>`), and
   - calling **`jf rt bad --from-rt --spec=<filespec>`** so the CLI hashes the
     artifacts in Artifactory and attaches them as the build's dependencies.

2. **Every build-info command must receive `--project` (or none of them).**
   JFrog CLI stores local build-info partials in a directory hashed from
   `buildName + buildNumber + projectKey`. If `jf rt upload` and `jf rt bp`
   pass `--project` but `jf rt bce`, `jf rt bag`, and `jf rt bad` don't, the
   latter write partials to a different directory and are **silently ignored**
   at publish time — resulting in build-info with artifacts but **no env, VCS,
   or dependencies**. Both `scripts/build.sh` and the workflow pass
   `--project` (via the `PROJECT_FLAG` array / env-var pattern) to **every**
   build-info command.

3. **`jf audit` does not support Ivy for SCA.**  It auto-detects a supported
   build tool by walking the project tree for descriptors — Maven (`pom.xml`),
   Gradle (`build.gradle[.kts]`), npm (`package.json`), pip
   (`requirements.txt` / `pyproject.toml`), Go (`go.mod`), NuGet, Cocoapods,
   Swift, conan, etc. An Ivy `ivy.xml` is **not** recognized, so SCA silently
   reports *"no build tool or package manager configured"*. We therefore run
   `jf audit` with `--sca=false` (JAS only — secrets/SAST/IaC still work
   because they scan the source tree, not the dep graph) and rely on these
   build-tool-agnostic alternatives for SCA coverage on this project:

   | Alternative                           | Covers                                                     |
   | ------------------------------------- | ---------------------------------------------------------- |
   | `jf scan dist/<module>-<rev>.jar`     | Xray binary scan of the **produced** JAR                   |
   | `jf rt bad --from-rt --spec=<fs>`     | Record Ivy-resolved deps into build-info from Artifactory  |
   | `jf rt bad --from-rt=false lib/*.jar` | Safety-net: attach locally-resolved JARs to build-info     |
   | `jf bs <build> <number>`              | Xray build scan against the published build-info dep graph |

   (Other options not used here: generating an SBOM from the Ivy report and
   scanning that via the Xray REST API; converting `ivy.xml` to a throwaway
   `pom.xml` and running `jf audit --mvn` — but both add moving parts without
   giving you anything `jf bs` + `jf scan` don't already cover.)

4. **`jf ca` (curation audit) does not accept `--project`.**  Curation
   policies are configured at the Artifactory-instance level, not per JFrog
   Project. Passing `--project` to `jf ca` is rejected on recent CLI versions
   ("unknown flag"). `scripts/build.sh` and the workflow both omit
   `PROJECT_FLAG` from this one command while still passing it to every
   build-info command (see Known Issue #2).

5. **Safety-net dependency step.**  If a transitive was served via a remote
   fallback and never cached in the virtual repo, the `--from-rt` spec will
   miss it. We therefore also run `jf rt bad --from-rt=false "./lib/*.jar"`
   so every resolved JAR ends up in build-info regardless (hashes are
   computed locally).

## Troubleshooting

- **`No Ivy JAR found in $ANT_HOME/lib`** — Ivy isn't on Ant's classpath.
  Copy `ivy-2.5.2.jar` into `$ANT_HOME/lib/`, or run
  `ant -lib tools/ivy.jar <target>`.
- **HTTP 401 during `ant resolve`** — missing/expired credentials in
  `ivysettings.local.xml`, or the virtual repo requires auth that the OIDC
  token doesn't grant (check your platform role).
- **HTTP 405 during `jf rt upload`** — wrong repo key or the repo isn't a
  local/generic repo with deploy permissions for the authenticated identity.
- **Build-info has artifacts but no dependencies / env / VCS** — classic
  symptom of inconsistent `--project` (see Known Issue #2).
- **Nothing shows up in Artifactory's Builds UI** — did `jf rt bp` succeed?
  Re-run with `JFROG_CLI_LOG_LEVEL=DEBUG`.

## About

No description, website, or topics provided.

### Resources

- [JFrog CLI docs](https://jfrog.com/getcli/)
- [`jfrog/setup-jfrog-cli`](https://github.com/jfrog/setup-jfrog-cli) (GitHub Action)
- Reference Python/Conda pipeline this layout was adapted from:
  [`chaitanyagovande/conda-hello-world`](https://github.com/chaitanyagovande/conda-hello-world)
- Reference Maven pipeline that inspired the `jf-cli.yml` flow:
  [`chaitanyagovande/WebGoat/.github/workflows/jf-cli.yml`](https://github.com/chaitanyagovande/WebGoat/blob/main/.github/workflows/jf-cli.yml)
