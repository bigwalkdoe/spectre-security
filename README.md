# spectre-security

[![License: Proprietary](https://img.shields.io/badge/License-Proprietary-yellow.svg)](LICENSE)
[![Shell](https://img.shields.io/badge/Made_with-Bash-4EAA25?logo=gnubash&logoColor=white)](#requirements)
[![OPA](https://img.shields.io/badge/Policy-OPA-7D9AAA)](#policy-framework)

Defense-in-depth security baseline with continuous compliance monitoring, drift detection, and SBOM generation for containerized infrastructure.

## Contents

- [Overview](#overview)
- [Features](#features)
- [Quick start](#quick-start)
- [Policy framework](#policy-framework)
- [CI/CD pipeline](#cicd-pipeline)
- [Compliance mapping](#compliance-mapping)
- [Configuration](#configuration)
- [Usage](#usage)
- [Generated artifacts](#generated-artifacts)
- [Testing](#testing)
- [Project structure](#project-structure)
- [Contributing](#contributing)
- [License](#license)

## Overview

Spectre Security implements a defense-in-depth security strategy with automated compliance monitoring, drift detection, and CI/CD integration.

## Features

- **OPA policy validation:** 4 policy packages with unit tests.
- **Security hardening:** Docker, file, and permission checks.
- **Scanning:** Trivy filesystem/image scans and Gitleaks secret scanning.
- **Integrity and monitoring:** AIDE file integrity and Wazuh agent status checks.
- **SBOM generation:** CycloneDX and SPDX formats.
- **Drift detection:** live-vs-baseline comparison with remediation helpers.
- **Alerting:** Slack, webhook, and email notifications.

## Quick start

```bash
# Run full security baseline
./security/baseline-runner.sh

# Check for infrastructure drift
./security/drift-detection.sh

# Generate compliance report
./security/compliance-report.sh all markdown

# Generate SBOM
./security/generate-sbom.sh

# Run OPA policy tests
./security/test-opa-policies.sh
```

## Policy framework

### 1. Backup Policy (`security/opa/policies/backup-policy.rego`)
- Encryption at rest required
- Minimum 7-day retention
- Off-site replication required
- Backup freshness <= 24 hours

### 2. Docker Security (`security/opa/policies/docker-security.rego`)
- No privileged containers
- No sensitive bind mounts (`/etc`, `/var/run`, `/proc`, `/sys`, `/dev`)
- Memory limits required
- No 0.0.0.0 port bindings
- Health checks required

### 3. Network Security (`security/opa/policies/network-security.rego`)
- VPN required for remote access
- No host networking
- Only allowed ports open (22, 80, 443, 3002, 9090, 9093, 8081, 3100, 8123, 5432, 6379)

### 4. Security Compliance (`security/opa/policies/security-compliance.rego`)
- Firewall enabled
- SSH key-based authentication
- Audit logging enabled
- Intrusion detection active
- File integrity monitoring (AIDE)
- Automated security scanning

## CI/CD pipeline

### Security Baseline Workflow (`.github/workflows/security-baseline.yml`)
**Triggers**: Push to main/develop, PR, Daily at 2 AM UTC

| Job | Description |
|-----|-------------|
| security-baseline | Full 10-phase baseline scan |
| docker-image-scan | Trivy scan of Docker images (main branch) |
| dependency-review | Dependency vulnerability check on PR |

### Drift Detection Workflow (`.github/workflows/drift-detection.yml`)
**Triggers**: Every 6 hours, Push, Manual

- Runs drift detection against baseline
- Creates/updates/closes GitHub issues automatically
- Uploads drift reports as artifacts (30-day retention)

## Compliance mapping

Policies mapped to frameworks:
- **CIS Controls v8 / Docker Benchmark**: 90% coverage
- **NIST 800-53 Rev 5**: 88% coverage
- **SOC 2 Type II**: 89% coverage
- **ISO 27001:2022**: 87% coverage

See [`security/compliance/COMPLIANCE_MAPPING.md`](security/compliance/COMPLIANCE_MAPPING.md)

## Configuration

Runtime paths resolve to the invoking user's home (even under `sudo`/`setuid`) and can be relocated without editing scripts:

| Variable | Default | Used for |
|----------|---------|----------|
| `SPECTRE_HOME` | home of `$SUDO_USER` (or `$USER`) | `.secrets/`, `.ssh/`, `projects/` |
| `SPECTRE_REPO` | detected via `git rev-parse --show-toplevel` | repository-root references in cron entries, setup scripts |
| `SPECTRE_BASELINE` | `security/test-data/current-infrastructure.json` | drift-detection / update-baseline input |
| `LOG_DIR`, `SPECTRE_HOME`-based vars | see per-script defaults | logs and reports |

Example:

```bash
SPECTRE_HOME=/srv/secure SPECTRE_REPO=/opt/spectre-security ./run-security-hardening.sh
```

### Alerting configuration

Set environment variables to enable notifications:

```bash
# Slack
export SECURITY_SLACK_WEBHOOK="https://hooks.slack.com/services/XXX/YYY/ZZZ"

# Generic webhook
export SECURITY_WEBHOOK_URL="https://your-webhook.example.com"

# Email (requires sendmail)
export SECURITY_EMAIL_TO="security@example.com"
```

## Usage

### Drift detection

```bash
# Check for drift
./security/drift-detection.sh

# View latest report
cat security/logs/drift-report-latest.json | jq '.'

# Update baseline to current state
./security/update-baseline.sh

# Generate remediation commands
./security/generate-remediation-commands.sh
sudo bash security/logs/remediation-commands-*.sh
```

### SBOM generation

```bash
# Source code SBOM
./security/generate-sbom.sh

# Docker image SBOM
IMAGE_NAME=myapp:latest ./security/generate-sbom.sh

# Output: security/logs/sbom-*/sbom-source.cdx.json (CycloneDX)
#         security/logs/sbom-*/sbom-source.spdx.json (SPDX)
```

## Generated artifacts

Scan reports, drift reports, SBOMs, cost reports, compliance reports, and AIDE databases are produced on the host running the tooling and are gitignored (`security/logs/`, `security/reports/`, `performance/reports/`, `maintenance/reports/`, `security/aide/*.db.gz`, `security/aide/aide.conf`).

The real infrastructure baseline (`security/test-data/current-infrastructure.json`) is also gitignored, since it describes your host. Ship a sanitized example instead (`current-infrastructure.example.json`) and generate the real one with `./security/update-baseline.sh`. Drift detection honors `$SPECTRE_BASELINE`.

## Testing

```bash
# OPA policy unit tests (27 tests)
./security/test-opa-policies.sh

# Or directly with OPA
opa test -v security/opa/policies/
```

## Requirements

- Docker
- Trivy (`pip install trivy` or binary)
- Gitleaks (`go install github.com/gitleaks/gitleaks/v8@latest`)
- OPA (`curl -L -o opa https://github.com/open-policy-agent/opa/releases/download/v0.67.0/opa_linux_amd64_static`)
- AIDE (`dnf install aide` / `apt install aide`)
- jq, curl, systemd

## Project structure

```text
.
├── .github/workflows/
├── backups/
├── logging/
├── maintenance/
├── monitoring/
├── network/
├── performance/
├── scripts/
└── security/
    ├── baseline-runner.sh
    ├── drift-detection.sh
    ├── compliance/
    ├── logs/
    ├── opa/policies/
    └── test-data/
```

Key files:

- `security/baseline-runner.sh`: main orchestrator (10 phases)
- `security/drift-detection.sh`: live-vs-baseline comparison
- `security/remediate-drift.sh`: auto-fix where possible
- `security/generate-remediation-commands.sh`: prioritized fix commands
- `security/alerting.sh`: webhook/Slack/email notifications
- `security/generate-sbom.sh`: CycloneDX + SPDX SBOM
- `security/test-opa-policies.sh`: OPA policy unit tests

## Contributing

1. Fork the repository
2. Create a feature branch
3. Make focused changes
4. Run `./security/test-opa-policies.sh` (and relevant checks) before opening a PR
5. Open a pull request

## License

Proprietary. Copyright (c) 2026 bigwalkdoe. All rights reserved.
No use, copy, modify, distribute, or sublicense rights are granted except
under a commercial license agreement. Commercial licenses:
https://arcvanti-devtools.fly.dev/catalog/

## Commercial License

Evaluate locally. For supported/production use, get a commercial license at [Arcvanti Devtools](https://arcvanti-devtools.fly.dev/catalog/) — or get the [Bundle](https://arcvanti-devtools.fly.dev/catalog/) for all tools.

### Activate a license

```bash
export DEVTOOLS_LICENSE_KEY="your-license-key"
export DEVTOOLS_ENFORCE=1
./run-security-hardening.sh
```

License validation is opt-in. When `DEVTOOLS_ENFORCE=1`, the main scripts validate the key once at startup against the Arcvanti license server (`LICENSE_SERVER` overrides the default). When unset, no license check runs.

