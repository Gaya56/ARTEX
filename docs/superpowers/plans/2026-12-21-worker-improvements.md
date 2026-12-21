# Worker Improvements Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Improve worker readability, resource configuration, loop detection, and fact deduplication without weakening task scope or changing the live deployment before explicit rebuild approval.

**Architecture:** Keep host-independent fixes in the worker image and existing worker loop/fact tool code. Add CPU count as a validated Docker runner setting. Keep GPU and cross-domain downloads opt-in and host/scope checked because the sandbox and HTB target gate must remain unchanged.

**Tech Stack:** Docker Compose, Go, Linux Landlock, Hashcat/OpenCL, existing worker loop guards and record_fact graph code.

**Spec:** User-approved improvements in the `2026-12-21` conversation and [TASK/Checklists/pre-task-checklist.md](/workspaces/ARTEX/TASK/Checklists/pre-task-checklist.md).

## Global Constraints

- Do not rebuild or restart the live stack as part of this planning or implementation phase.
- Preserve `ARTEX_SANDBOX=required` and `ARTEX_LANDLOCK=enforce`.
- Do not expand task scope for `msdl.microsoft.com` or `volatilityfoundation.org` unless the operator explicitly approves a task scope entry.
- Do not enable GPU/device passthrough by default.
- Do not change existing worker memory or sandbox network isolation defaults.
- The dedicated bind-file-transfer helper requires a confirmed target protocol and file direction; do not invent it in this plan.

## Review Focus

- Invalid CPU values must fail safely to the existing 2-core default.
- Rockyou and other wordlists must remain readable and non-writable by the worker user.
- Repeated loop protection must not block legitimate retries after an intervening success or different command.
- Fact deduplication must not reject a new conclusion with identical wording but different asset anchors or evidence.
- GPU pass-through must require an opt-in setting and must verify the host device exists.
- A new transfer helper must never bypass the task egress proxy or add a host network route.

---

### Task 1: Make worker wordlists readable

**Files:**
- Modify: `Dockerfile.worker`
- Test: `sandbox/dockerfile_arch_test.go` or the nearest Dockerfile test file

**Interfaces:**
- Consumes: extracted rockyou archive and existing `/opt/wordlists` directory
- Produces: `/opt/wordlists/rockyou.txt` readable by uid 10001

- [ ] **Step 1: Add a Dockerfile test assertion that extracted worker wordlists are mode 0644 or more restrictive.**

Run: `rg -n "rockyou|wordlists|chmod" sandbox Dockerfile.worker`
Expected: one test location can assert the archive extraction and permission command.

- [ ] **Step 2: Add `chmod 0644 /opt/wordlists/rockyou.txt` immediately after extraction in `Dockerfile.worker`.**

Run: `go test ./sandbox -run 'Wordlist|Dockerfile' -count=1`
Expected: the Dockerfile test passes.

- [ ] **Step 3: Add an image smoke check for `test -r /opt/wordlists/rockyou.txt && test ! -w /opt/wordlists/rockyou.txt` under uid 10001.**

Run: `docker run --rm --user 10001:10001 artex-worker:local sh -lc 'test -r /opt/wordlists/rockyou.txt && test ! -w /opt/wordlists/rockyou.txt'`
Expected: command exits 0.

### Task 2: Add configurable Docker worker CPU quota

**Files:**
- Modify: `sandbox/types.go`
- Modify: `sandbox/docker.go`
- Modify: `cmd/artex-runner/main.go`
- Modify: `cmd/artex-runner/main_test.go`
- Modify: `docker-compose.yml`
- Modify: `docker-compose.sandbox.yml`
- Modify: `docker-compose.ghcr.yml`
- Modify: `.env.example`
- Test: `sandbox/docker_worker_cpu_test.go`
- Test: `sandbox/docker_worker_memory_test.go`

**Interfaces:**
- Consumes: `ARTEX_WORKER_CPUS`
- Produces: Docker `NanoCpus` for each worker

- [ ] **Step 1: Add a failing test that `parseWorkerCPUs("4")` returns 4 and that `"0"`, `"nope"`, and `"65"` fall back to 2.**

Run: `go test ./cmd/artex-runner -run TestParseWorkerCPUs -count=1`
Expected: test fails before implementation.

- [ ] **Step 2: Add `EnvWorkerCPUs`, `DefaultWorkerCPUs=2`, and `MinWorkerCPUs=1` / `MaxWorkerCPUs=64` in `sandbox/types.go`.**

- [ ] **Step 3: Add `workerCPUNanoCpus()` to `sandbox/docker.go` and use it at the worker HostConfig instead of hardcoded `2_000_000_000`.**

The formula is `workerCPUs * 1_000_000_000`; retain 2 when `ARTEX_WORKER_CPUS` is unset or invalid.

- [ ] **Step 4: Pass `ARTEX_WORKER_CPUS` through all Docker Compose runner environments and add a documented `.env.example` entry.**

Run: `go test ./cmd/artex-runner ./sandbox -run 'Test(ParseWorkerCPUs|WorkerCPU|Compose)' -count=1`
Expected: parser and Compose tests pass.

### Task 3: Preserve `/opt/ad` tools on worker PATH

**Files:**
- Modify: `Dockerfile.worker` only if tests prove the path is missing
- Test: `sandbox/dockerfile_arch_test.go`

- [ ] **Step 1: Add a Dockerfile/workspace smoke assertion for `nxc`, `secretsdump.py`, `bloodhound-python`, `smbclient`, `ldapsearch`, and `pch`.**

Run: `rg -n 'ENV PATH|/opt/ad/bin' Dockerfile.worker`
Expected: `/opt/ad/bin` is present in the worker `ENV PATH`.

- [ ] **Step 2: If an image build proves a tool is absent from PATH despite being installed, add only the missing symlink or PATH entry; do not copy tools outside `/opt/ad`.**

Run: `docker run --rm artex-worker:local sh -lc 'command -v nxc; command -v secretsdump.py; command -v bloodhound-python; command -v smbclient; command -v ldapsearch; command -v pch'`
Expected: each command exits 0 and prints a path.

### Task 4: Add configurable GPU/OpenCL support without changing the default

**Files:**
- Modify: `sandbox/types.go`
- Modify: `sandbox/docker.go`
- Modify: `cmd/artex-runner/main.go`
- Modify: `docker-compose.yml`
- Modify: `.env.example`
- Test: `sandbox/docker_worker_gpu_test.go`

- [ ] **Step 1: Add a failing test that GPU passthrough is off by default and that `ARTEX_WORKER_GPU=off` never adds `/dev/dri`.**

Run: `go test ./sandbox -run TestDockerWorkerGPU -count=1`
Expected: test fails before implementation.

- [ ] **Step 2: Implement `ARTEX_WORKER_GPU=on|off` only for `/dev/dri`-based AMD/Intel access.**

If `/dev/dri` is absent on the host, fail worker startup with a clear error instead of silently adding a broken device.

Do not assume NVIDIA pass-through or vendor ICD packages.

- [ ] **Step 3: Add one opt-in OpenCL runtime package only if hashcat smoke testing proves it is required.**

Run: `docker run --rm artex-worker:local hashcat -I`
Expected: OpenCL devices are listed only in a GPU-enabled test environment.

### Task 5: Define but do not silently open external download domains

**Files:**
- Modify: `docs/LANDLOCK.md` or `docs/SANDBOX.md`
- Modify: `TASK/Checklists/pre-task-checklist.md`
- No egress allowlist change

- [ ] **Step 1: Document `msdl.microsoft.com` and `volatilityfoundation.org` as operator-approved optional scope entries, not automatic target scope.**

Expected: the checklist tells the operator to approve exact domains only for a run that needs symbol or memory-analysis downloads.

- [ ] **Step 2: Keep the task egress deny-by-default behavior unchanged.**

Run: `go test ./egress ./sandbox -run 'Scope|Never|Domain' -count=1`
Expected: scope and never-list tests pass.

### Task 6: Strengthen identical-command loop protection

**Files:**
- Modify: `agent/failloop.go`
- Modify: `agent/capture.go`
- Modify: `agent/worker.go`
- Test: `agent/failloop_test.go`

- [ ] **Step 1: Add failing tests for an identical Bash call that succeeds repeatedly and is stopped after the configured threshold.**

Run: `go test ./agent -run 'TestFailLoop|Test.*Loop' -count=1`
Expected: test fails before implementation.

- [ ] **Step 2: Extend the existing fail-loop detector to track exact successful Bash signatures only, using `ARTEX_FAILLOOP_REPEAT` as the threshold.**

Reset a signature on a different command or a successful different tool call.

Do not stop interleaved different commands merely because the overall worker has run many turns.

- [ ] **Step 3: Preserve existing behavior for identical failures and unrelated tool calls.**

Run: `go test ./agent -run 'TestFailLoop|TestAntipoll|Test.*Loop' -count=1`
Expected: existing and new loop tests pass.

### Task 7: Deduplicate identical facts within a task

**Files:**
- Modify: `agent/tools.go`
- Modify: `agent/scan_ingest_tool.go`
- Test: `agent/fact_*_test.go`
- Test: `agent/scan_ingest_test.go`

- [ ] **Step 1: Add failing tests that `record_fact` rejects or returns existing for an exact duplicate of summary, detail, evidence, and asset anchors inside the same task.**

Run: `go test ./agent -run 'Test.*Fact.*Dedup|Test.*RecordFact' -count=1`
Expected: test fails before implementation.

- [ ] **Step 2: Implement a canonical fact fingerprint in `agent/tools.go` and check it against existing `KindFact` nodes before `recordOneFactWithAudit` writes a new node.**

The fingerprint is the normalized summary, detail, evidence, source, outcome, and sorted asset IDs.
New evidence or different asset anchors must remain writable.

- [ ] **Step 3: In a batch, count exact duplicates as existing and continue writing distinct items.**

Run: `go test ./agent -run 'Test.*Fact|Test.*Scan' -count=1`
Expected: existing facts remain unchanged and distinct facts are written.

### Task 8: Leave transfer helper undefined until the protocol is confirmed

**Files:**
- No source changes
- Record follow-up: `TASK/How-To/Worker-AD-tools.md`

- [ ] **Step 1: Record that a bind-file-transfer helper is deferred until the exact listener, upload/download direction, target service, and file size are known.**

- [ ] **Step 2: Do not add a generic TcpListener helper that could open an unintended host listener or bypass SOCKS/egress routing.**

Expected: no unvalidated transfer code is introduced in this phase.
